package org.tourexperience.studio.program;

import android.Manifest;
import android.app.Activity;
import android.app.Application;
import android.content.Context;
import android.content.Intent;
import android.net.Uri;
import android.content.pm.PackageManager;
import android.media.AudioAttributes;
import android.media.AudioFormat;
import android.media.AudioRecord;
import android.media.AudioTrack;
import android.media.MediaRecorder;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.os.Process;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.util.HashMap;
import java.util.Map;
import java.util.concurrent.ArrayBlockingQueue;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicBoolean;
import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.embedding.engine.plugins.activity.ActivityAware;
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding;
import io.flutter.plugin.common.EventChannel;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;

/** Explicit Android-only experiment. No WebRTC microphone track or unknown
 * buffer interpretation; native AudioRecord/AudioTrack supply typed PCM16.
 * Nothing is captured/played by plugin registration or on app resume. */
public final class TesProgramAudioPlugin implements FlutterPlugin, ActivityAware,
    MethodChannel.MethodCallHandler, EventChannel.StreamHandler, Application.ActivityLifecycleCallbacks {
  private static final int RATE = 48000, SAMPLES = 480, PCM_BYTES = 960, PACKET_BYTES = 968;
  private static final int MAX_HARDWARE_FRAMES = RATE / 4;
  private final Handler main = new Handler(Looper.getMainLooper());
  private MethodChannel methods, guideMethods;
  private EventChannel events;
  private EventChannel.EventSink sink;
  private Activity activity;
  private Context context;
  private Application application;
  private Capture capture;
  private Capture backgroundCapture;
  private Playback playback;

  @Override public void onAttachedToEngine(FlutterPluginBinding binding) {
    context = binding.getApplicationContext();
    methods = new MethodChannel(binding.getBinaryMessenger(), "tes/program_audio");
    guideMethods = new MethodChannel(binding.getBinaryMessenger(), "tes/guide_background");
    guideMethods.setMethodCallHandler((call, result) -> {
      try {
        switch (call.method) {
          case "prepare": result.success(GuideAudioService.prepare(activity)); return;
          case "start":
            // Bind this explicitly started service to the exact active capture.
            backgroundCapture = capture != null && capture.running ? capture : null;
            GuideAudioService.start(activity, result, () -> {
              if (backgroundCapture != null) backgroundCapture.stop();
              backgroundCapture = null;
              if (guideMethods != null) guideMethods.invokeMethod("stopped", null);
            });
            return;
          case "stop":
            if (backgroundCapture != null) backgroundCapture.stop();
            backgroundCapture = null;
            GuideAudioService.stop(context, false); result.success(null); return;
          case "share":
            if (activity == null) throw new IllegalStateException("Visible guide required");
            final String invitation = call.argument("invitation");
            if (invitation == null || invitation.length() > 256) throw new IllegalArgumentException("Invalid invitation");
            final Uri uri = Uri.parse(invitation);
            if (!"http".equals(uri.getScheme()) || uri.getHost() == null ||
                !"/room".equals(uri.getPath()) || uri.getPort() < 1 || uri.getPort() > 65535 ||
                uri.getQuery() != null || uri.getUserInfo() != null || uri.getFragment() == null ||
                !uri.getFragment().matches("[a-f0-9]{32}")) {
              throw new IllegalArgumentException("Invalid invitation");
            }
            // Explicit user action; the OS chooser decides the destination.
            Intent share = new Intent(Intent.ACTION_SEND).setType("text/plain")
                .putExtra(Intent.EXTRA_TEXT, invitation);
            activity.startActivity(Intent.createChooser(share, "Share tour invitation"));
            result.success(null); return;
          default: result.notImplemented();
        }
      } catch (RuntimeException failure) {
        result.error("guide_service_unavailable", "Guide notification unavailable", null);
      }
    });
    events = new EventChannel(binding.getBinaryMessenger(), "tes/program_frames");
    methods.setMethodCallHandler(this);
    events.setStreamHandler(this);
  }
  @Override public void onDetachedFromEngine(FlutterPluginBinding binding) {
    stopAll();
    sink = null;
    GuideAudioService.stop(context, false);
    guideMethods.setMethodCallHandler(null);
    guideMethods = null;
    methods.setMethodCallHandler(null);
    events.setStreamHandler(null);
    detachActivity();
    context = null;
  }
  @Override public void onAttachedToActivity(ActivityPluginBinding binding) {
    detachActivity();
    activity = binding.getActivity();
    application = activity.getApplication();
    application.registerActivityLifecycleCallbacks(this);
  }
  private void detachActivity() {
    GuideAudioService.stop(context, true);
    stopAll();
    if (application != null) application.unregisterActivityLifecycleCallbacks(this);
    application = null;
    activity = null;
  }
  @Override public void onDetachedFromActivityForConfigChanges() { detachActivity(); }
  @Override public void onReattachedToActivityForConfigChanges(ActivityPluginBinding binding) { onAttachedToActivity(binding); }
  @Override public void onDetachedFromActivity() { detachActivity(); }
  private void stopForegroundOnlyAudio() {
    stopPlayback();
    // Never preserve native capture based on activity state alone. The
    // matching guide notification must have started successfully.
    if (capture != backgroundCapture || !GuideAudioService.isReady()) stopCapture();
  }
  @Override public void onActivityPaused(Activity a) { if (a == activity) stopForegroundOnlyAudio(); }
  @Override public void onActivityStopped(Activity a) { if (a == activity) stopForegroundOnlyAudio(); }
  @Override public void onActivityDestroyed(Activity a) { if (a == activity) { GuideAudioService.stop(context, true); stopAll(); } }
  @Override public void onActivityCreated(Activity a, Bundle state) {}
  @Override public void onActivityStarted(Activity a) {}
  @Override public void onActivityResumed(Activity a) {}
  @Override public void onActivitySaveInstanceState(Activity a, Bundle state) {}

  @Override public void onListen(Object arguments, EventChannel.EventSink events) { sink = events; }
  @Override public void onCancel(Object arguments) { sink = null; stopCapture(); }
  private void stopCapture() { if (capture != null) capture.stop(); backgroundCapture = null; }
  private void stopPlayback() { if (playback != null) playback.stop(); }
  private void stopAll() { stopCapture(); stopPlayback(); }

  private void foreground() {
    if (activity == null || context == null || !activity.hasWindowFocus()) {
      throw new IllegalStateException("Foreground activity required");
    }
  }
  private void idle() {
    if ((capture != null && !capture.done) || (playback != null && !playback.done)) {
      throw new IllegalStateException("Previous audio session has not ended");
    }
  }
  private Capture activeCapture() {
    if (capture == null || !capture.running) throw new IllegalStateException("Capture unavailable");
    return capture;
  }
  private Playback activePlayback() {
    if (playback == null || !playback.running) throw new IllegalStateException("Playback unavailable");
    return playback;
  }
  private static long generation(MethodCall call) {
    Object value = call.argument("generation");
    if (!(value instanceof Integer) && !(value instanceof Long)) throw new IllegalArgumentException("Invalid generation");
    long generation = ((Number)value).longValue();
    if (generation <= 0) throw new IllegalArgumentException("Invalid generation");
    return generation;
  }
  private static byte[] bytes(MethodCall call, int max) {
    Object value = call.argument("pcm");
    if (!(value instanceof byte[])) throw new IllegalArgumentException("Invalid PCM");
    byte[] bytes = (byte[])value;
    if (bytes.length == 0 || bytes.length > max || bytes.length % PCM_BYTES != 0) {
      throw new IllegalArgumentException("Invalid PCM length");
    }
    return bytes;
  }
  private static boolean bool(MethodCall call, String key) {
    Object value = call.argument(key);
    if (!(value instanceof Boolean)) throw new IllegalArgumentException("Invalid control");
    return (Boolean)value;
  }
  private static float gain(MethodCall call, String key, float max) {
    Object value = call.argument(key);
    if (!(value instanceof Number)) throw new IllegalArgumentException("Invalid gain");
    float gain = ((Number)value).floatValue();
    if (Float.isNaN(gain) || Float.isInfinite(gain) || gain < 0 || gain > max) throw new IllegalArgumentException("Invalid gain");
    return gain;
  }
  private static Map<String, Object> profile() {
    Map<String, Object> result = new HashMap<>();
    result.put("rate", RATE); result.put("channels", 1); result.put("bits", 16);
    return result;
  }

  @Override public void onMethodCall(MethodCall call, MethodChannel.Result result) {
    try {
      switch (call.method) {
        case "startCapture":
          foreground(); idle();
          final boolean microphoneOnly = Boolean.TRUE.equals(call.argument("microphoneOnly"));
          if (!microphoneOnly && !NativeProgram.AVAILABLE) throw new IllegalStateException("Native mixer not loaded");
          if (context.checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
            activity.requestPermissions(new String[]{Manifest.permission.RECORD_AUDIO}, 734);
            result.error("permission_requested", "Grant microphone permission then start again", null);
            return; // No capture is started from permission callbacks.
          }
          capture = new Capture(microphoneOnly);
          capture.start();
          result.success(profile());
          return;
        case "stopCapture": stopCapture(); result.success(null); return;
        case "prepare":
          activeCapture().prepare(generation(call)); result.success(null); return;
        case "push":
          result.success(activeCapture().push(generation(call), bytes(call, 5 * PCM_BYTES))); return;
        case "commit":
          Capture current = activeCapture();
          float[] gains = {gain(call, "micGain", 2), gain(call, "soundtrackGain", 1),
            gain(call, "deckAGain", 1), gain(call, "deckBGain", 1), gain(call, "duckGain", 1)};
          Object fade = call.argument("crossfadeMs");
          if (!(fade instanceof Integer) || (Integer)fade < 0 || (Integer)fade > 60000) throw new IllegalArgumentException("Invalid fade");
          current.commit(generation(call), gains, bool(call, "ducking"), bool(call, "micMuted"),
            bool(call, "soundtrackMuted"), (Integer)fade);
          result.success(null); return;
        case "cancel":
          long epoch = generation(call);
          if (capture != null && capture.running) capture.cancel(epoch);
          result.success(null); return;
        case "startPlayback":
          foreground(); idle();
          playback = new Playback();
          playback.start();
          result.success(profile()); return;
        case "enablePlayback":
          activePlayback().enable(generation(call), bool(call, "enabled")); result.success(null); return;
        case "play":
          result.success(activePlayback().enqueue(generation(call), bytes(call, PCM_BYTES))); return;
        case "stopPlayback": stopPlayback(); result.success(null); return;
        default: result.notImplemented();
      }
    } catch (RuntimeException | LinkageError failure) {
      // Fixed message only, no raw exceptions, path, user audio or identifiers.
      if ("startCapture".equals(call.method)) stopCapture();
      if ("startPlayback".equals(call.method)) stopPlayback();
      result.error("program_unavailable", "Native audio action unavailable", null);
    }
  }

  private final class Capture implements Runnable {
    final AudioRecord record;
    final boolean microphoneOnly;
    final Object lock = new Object();
    final AtomicBoolean posting = new AtomicBoolean(false);
    final ArrayBlockingQueue<byte[]> pendingFrames = new ArrayBlockingQueue<>(12);
    final short[] mic = new short[SAMPLES], output = new short[SAMPLES];
    long handle;
    int sequence;
    volatile boolean running = true, done = false;

    Capture(boolean microphoneOnly) {
      this.microphoneOnly = microphoneOnly;
      int min = AudioRecord.getMinBufferSize(RATE, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT);
      if (min <= 0 || min > MAX_HARDWARE_FRAMES * 2) throw new IllegalStateException("Unsupported capture buffer");
      AudioRecord candidate = new AudioRecord(microphoneOnly ? MediaRecorder.AudioSource.MIC :
          MediaRecorder.AudioSource.VOICE_COMMUNICATION, RATE,
          AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT, Math.max(min, 4 * PCM_BYTES));
      if (candidate.getState() != AudioRecord.STATE_INITIALIZED || candidate.getSampleRate() != RATE ||
          candidate.getChannelCount() != 1 || candidate.getAudioFormat() != AudioFormat.ENCODING_PCM_16BIT ||
          candidate.getBufferSizeInFrames() > MAX_HARDWARE_FRAMES) {
        candidate.release(); throw new IllegalStateException("Typed capture profile unavailable");
      }
      if (!microphoneOnly) {
        handle = NativeProgram.create();
        if (handle == 0) { candidate.release(); throw new IllegalStateException("Program mixer unavailable"); }
      }
      record = candidate;
    }
    void start() {
      try {
        record.startRecording();
        if (record.getRecordingState() != AudioRecord.RECORDSTATE_RECORDING) throw new IllegalStateException("Capture unavailable");
        new Thread(this, "TES-pcm-capture").start();
      } catch (RuntimeException | LinkageError failure) {
        running = false;
        try { record.release(); } finally { synchronized (lock) { if (handle != 0) NativeProgram.destroy(handle); handle = 0; } done = true; }
        throw failure;
      }
    }
    private void require() { if (!running || handle == 0) throw new IllegalStateException("Capture ended"); }
    void prepare(long generation) {
      synchronized (lock) { require(); if (!NativeProgram.prepare(handle, generation)) throw new IllegalStateException("Cannot prepare"); }
    }
    int push(long generation, byte[] data) {
      synchronized (lock) {
        require();
        int free = NativeProgram.freeBlocks(handle, generation);
        if (free < 0) return -1;
        int count = Math.min(free, data.length / PCM_BYTES);
        ByteBuffer buffer = ByteBuffer.wrap(data).order(ByteOrder.LITTLE_ENDIAN);
        short[] block = new short[SAMPLES];
        int accepted = 0;
        for (int i = 0; i < count; i++) {
          for (int j = 0; j < SAMPLES; j++) block[j] = buffer.getShort();
          if (!NativeProgram.push(handle, generation, block)) break;
          accepted++;
        }
        return accepted;
      }
    }
    void commit(long generation, float[] gains, boolean duck, boolean micMuted, boolean soundtrackMuted, int fade) {
      synchronized (lock) {
        require();
        if (!NativeProgram.commit(handle, generation, gains, duck, micMuted, soundtrackMuted, fade)) {
          throw new IllegalStateException("Cannot commit");
        }
      }
    }
    void cancel(long generation) {
      synchronized (lock) { if (running && handle != 0) NativeProgram.cancel(handle, generation); }
    }
    void stop() {
      running = false;
      try { record.stop(); } catch (RuntimeException ignored) {}
    }
    private void emit(int number) {
      if (!running) return;
      byte[] packet = new byte[PACKET_BYTES];
      ByteBuffer bytes = ByteBuffer.wrap(packet);
      bytes.putInt(0x54455331); bytes.putInt(number);
      bytes.order(ByteOrder.LITTLE_ENDIAN);
      for (short sample : output) bytes.putShort(sample);
      // Preserve short scheduling delays instead of dropping every block while
      // the Flutter main thread is busy. Never block the audio capture thread.
      if (!pendingFrames.offer(packet)) {
        pendingFrames.poll();
        pendingFrames.offer(packet);
      }
      postFrames();
    }
    private void postFrames() {
      if (!running || !posting.compareAndSet(false, true)) return;
      main.post(() -> {
        try {
          if (!running || capture != this || sink == null) {
            pendingFrames.clear(); return;
          }
          // Bound one callback so UI work can still run between deliveries.
          for (int i = 0; i < 4 && running; i++) {
            byte[] packet = pendingFrames.poll();
            if (packet == null) break;
            sink.success(packet);
          }
        } finally {
          posting.set(false);
          if (running && !pendingFrames.isEmpty()) postFrames();
        }
      });
    }
    @Override public void run() {
      boolean failed = false;
      try {
        Process.setThreadPriority(Process.THREAD_PRIORITY_AUDIO);
        while (running) {
          int count = 0;
          while (running && count < SAMPLES) {
            int n = record.read(mic, count, SAMPLES - count, AudioRecord.READ_BLOCKING);
            if (n <= 0) throw new IllegalStateException("Capture read failed");
            count += n;
          }
          if (!running) break;
          synchronized (lock) {
            if (!running) break;
            if (microphoneOnly) System.arraycopy(mic, 0, output, 0, SAMPLES);
            else if (!NativeProgram.render(handle, mic, output)) throw new IllegalStateException("Render failed");
          }
          emit(sequence++);
        }
      } catch (RuntimeException | LinkageError failure) { failed = running; }
      finally {
        running = false;
        try { record.stop(); } catch (RuntimeException ignored) {}
        try { record.release(); }
        finally { synchronized (lock) { if (handle != 0) NativeProgram.destroy(handle); handle = 0; } done = true; }
        if (failed) main.post(() -> { if (capture == this && sink != null) sink.error("capture_ended", "Native capture ended", null); });
      }
    }
  }

  private static final class Playback implements Runnable {
    final AudioTrack track;
    final Object lock = new Object();
    final ArrayBlockingQueue<byte[]> queue = new ArrayBlockingQueue<>(4);
    volatile boolean running = true, done = false;
    boolean enabled = false;
    long generation = 0;

    Playback() {
      int min = AudioTrack.getMinBufferSize(RATE, AudioFormat.CHANNEL_OUT_MONO, AudioFormat.ENCODING_PCM_16BIT);
      if (min <= 0 || min > MAX_HARDWARE_FRAMES * 2) throw new IllegalStateException("Unsupported playback buffer");
      track = new AudioTrack.Builder()
          .setAudioAttributes(new AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA)
              .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH).build())
          .setAudioFormat(new AudioFormat.Builder().setEncoding(AudioFormat.ENCODING_PCM_16BIT)
              .setSampleRate(RATE).setChannelMask(AudioFormat.CHANNEL_OUT_MONO).build())
          .setBufferSizeInBytes(Math.max(min, 4 * PCM_BYTES)).setTransferMode(AudioTrack.MODE_STREAM).build();
      if (track.getState() != AudioTrack.STATE_INITIALIZED || track.getSampleRate() != RATE ||
          track.getChannelCount() != 1 || track.getAudioFormat() != AudioFormat.ENCODING_PCM_16BIT ||
          track.getBufferSizeInFrames() > MAX_HARDWARE_FRAMES) {
        track.release(); throw new IllegalStateException("Typed playback profile unavailable");
      }
    }
    void start() {
      try { new Thread(this, "TES-pcm-playback").start(); }
      catch (RuntimeException failure) { running = false; track.release(); done = true; throw failure; }
    }
    void enable(long requested, boolean value) {
      synchronized (lock) {
        if (!running) throw new IllegalStateException("Playback ended");
        if (requested <= generation) return;
        generation = requested;
        enabled = false;
        queue.clear();
        if (track.getPlayState() == AudioTrack.PLAYSTATE_PLAYING) track.pause();
        track.flush();
        if (value) { track.play(); enabled = true; }
      }
    }
    boolean enqueue(long epoch, byte[] pcm) {
      synchronized (lock) {
        return running && enabled && generation == epoch && queue.offer(pcm);
      }
    }
    void stop() {
      synchronized (lock) {
        if (!running) return;
        running = false; enabled = false; queue.clear();
        try { if (track.getPlayState() == AudioTrack.PLAYSTATE_PLAYING) track.pause(); track.flush(); }
        catch (RuntimeException ignored) {}
      }
    }
    @Override public void run() {
      try {
        Process.setThreadPriority(Process.THREAD_PRIORITY_AUDIO);
        short[] samples = new short[SAMPLES];
        while (running) {
          // Poll outside the lock. A generation change must not play a prior frame.
          byte[] pcm;
          long epoch;
          synchronized (lock) { epoch = generation; }
          pcm = queue.poll(20, TimeUnit.MILLISECONDS);
          if (pcm == null) continue;
          synchronized (lock) {
            if (!running || !enabled || epoch != generation) continue;
            // Explicit PCM16 short samples: avoid byte-alignment ambiguity.
            // Nonblocking; any unwritten tail is discarded, never replayed.
            ByteBuffer bytes = ByteBuffer.wrap(pcm).order(ByteOrder.LITTLE_ENDIAN);
            for (int i = 0; i < SAMPLES; i++) samples[i] = bytes.getShort();
            int written = track.write(samples, 0, samples.length, AudioTrack.WRITE_NON_BLOCKING);
            if (written < 0) throw new IllegalStateException("Playback failed");
          }
        }
      } catch (InterruptedException interrupted) { Thread.currentThread().interrupt(); }
      catch (RuntimeException ignored) { /* Next channel call rejects an ended sink. */ }
      finally {
        stop();
        synchronized (lock) { track.release(); done = true; }
      }
    }
  }
}
