package org.tourexperience.studio;

import com.cloudwebrtc.webrtc.audio.AudioProcessingAdapter;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;

/**
 * Read-only capture callback probe for flutter_webrtc 1.8.0. No microphone
 * request, PCM reads/writes, logs, allocation or blocking in process().
 * Registration must be scoped to an explicitly authorized director session.
 * This metadata cannot identify the encoding or prove outbound injection.
 */
public final class CaptureProfileProbe
    implements AudioProcessingAdapter.ExternalAudioFrameProcessing {
  private volatile int rateHz;
  private volatile int channels;
  private volatile boolean initialized;
  private volatile long framesSeen;
  private volatile int bands;
  private volatile int frames;
  private volatile int remainingBytes;
  private volatile boolean direct;
  private volatile boolean readOnly;
  private volatile boolean littleEndian;
  private volatile long revision;

  // WebRTC adapter serializes initialize/reset/process under its own lock.
  @Override public void initialize(int sampleRateHz, int numChannels) {
    revision++;
    rateHz = sampleRateHz;
    channels = numChannels;
    initialized = sampleRateHz > 0 && numChannels > 0;
    clearFrame();
    revision++;
  }

  @Override public void reset(int newRate) {
    revision++;
    rateHz = newRate;
    initialized = newRate > 0 && channels > 0;
    clearFrame();
    revision++;
  }

  private void clearFrame() {
    framesSeen = 0;
    bands = 0;
    frames = 0;
    remainingBytes = 0;
    direct = false;
    readOnly = false;
    littleEndian = false;
  }

  @Override public void process(int numBands, int numFrames, ByteBuffer buffer) {
    if (buffer == null) return;
    revision++;
    bands = numBands;
    frames = numFrames;
    remainingBytes = buffer.remaining();
    direct = buffer.isDirect();
    readOnly = buffer.isReadOnly();
    littleEndian = buffer.order() == ByteOrder.LITTLE_ENDIAN;
    framesSeen++;
    revision++;
  }

  /** Control-thread snapshot; null means a callback raced, retry later. */
  public Profile snapshot() {
    long before = revision;
    if ((before & 1L) != 0) return null;
    Profile profile = new Profile(initialized, rateHz, channels, bands, frames,
        remainingBytes, direct, readOnly, littleEndian, framesSeen);
    return before == revision ? profile : null;
  }

  public static final class Profile {
    public final boolean initialized, direct, readOnly, littleEndian;
    public final int rateHz, channels, bands, frames, remainingBytes;
    public final long framesSeen;
    private Profile(boolean initialized, int rateHz, int channels, int bands,
        int frames, int remainingBytes, boolean direct, boolean readOnly,
        boolean littleEndian, long framesSeen) {
      this.initialized = initialized;
      this.rateHz = rateHz;
      this.channels = channels;
      this.bands = bands;
      this.frames = frames;
      this.remainingBytes = remainingBytes;
      this.direct = direct;
      this.readOnly = readOnly;
      this.littleEndian = littleEndian;
      this.framesSeen = framesSeen;
    }
  }
}
