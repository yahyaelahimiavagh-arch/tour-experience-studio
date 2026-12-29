package org.tourexperience.studio.program;

import android.Manifest;
import android.app.Activity;
import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.Service;
import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.content.pm.ServiceInfo;
import android.os.Build;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import android.os.PowerManager;
import io.flutter.plugin.common.MethodChannel;

/** A foreground lifetime holder for an already explicitly started guide.
 * The actual microphone and room stay in Flutter/WebRTC, in this process.
 * No automatic restart, camera, location, recording or extra capture. */
public final class GuideAudioService extends Service {
  private static final String CHANNEL = "tes_live_guide";
  private static final String START = "tes.guide.START", END = "tes.guide.END";
  private static final String GENERATION = "generation";
  private static final int NOTIFICATION = 7312;
  private static final Handler MAIN = new Handler(Looper.getMainLooper());
  private static long next;
  private static Ticket current;
  private Ticket owned;
  private PowerManager.WakeLock guideWakeLock;
  private static final class Ticket {
    final long id = ++next;
    final Runnable ended;
    MethodChannel.Result result;
    boolean ready, cancelled;
    Ticket(MethodChannel.Result result, Runnable ended) {
      this.result = result; this.ended = ended;
    }
    void error() {
      if (result != null) {
        result.error("guide_service_unavailable", "Could not start guide notification", null);
        result = null;
      }
    }
  }

  /** Main-thread lifecycle check; only the explicitly active notification qualifies. */
  static boolean isReady() { return current != null && current.ready && !current.cancelled; }

  static boolean prepare(Activity activity) {
    if (activity == null || !activity.hasWindowFocus()) return false;
    NotificationManager manager = activity.getSystemService(NotificationManager.class);
    if (manager == null) return false;
    if (Build.VERSION.SDK_INT >= 33 &&
        activity.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
      activity.requestPermissions(new String[]{Manifest.permission.POST_NOTIFICATIONS}, 735);
      return false; // Explicit retry; no capture starts from a permission callback.
    }
    if (Build.VERSION.SDK_INT >= 26) {
      manager.createNotificationChannel(new NotificationChannel(CHANNEL,
          "Live guide microphone", NotificationManager.IMPORTANCE_LOW));
      NotificationChannel channel = manager.getNotificationChannel(CHANNEL);
      if (channel == null || channel.getImportance() == NotificationManager.IMPORTANCE_NONE) return false;
    }
    return Build.VERSION.SDK_INT < 24 || manager.areNotificationsEnabled();
  }

  static void start(Activity activity, MethodChannel.Result result, Runnable ended) {
    if (current != null || !prepare(activity) ||
        activity.checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
      result.error("guide_service_unavailable", "Visible guide and microphone permission required", null);
      return;
    }
    final Context app = activity.getApplicationContext();
    final Ticket ticket = new Ticket(result, ended);
    current = ticket;
    try {
      // The launcher Activity is visibly foreground at this explicit call.
      // StartService then promote immediately to avoid any automatic restart.
      app.startService(new Intent(app, GuideAudioService.class).setAction(START)
          .putExtra(GENERATION, ticket.id));
      MAIN.postDelayed(() -> {
        if (current == ticket && !ticket.ready) {
          ticket.error(); current = null;
          app.stopService(new Intent(app, GuideAudioService.class));
        }
      }, 5000);
    } catch (RuntimeException failure) { current = null; ticket.error(); }
  }

  static void stop(Context context, boolean notifyDart) {
    Ticket ticket = current;
    if (ticket == null) return;
    ticket.cancelled = true;
    if (!ticket.ready) ticket.error();
    current = null;
    if (context != null) context.stopService(new Intent(context, GuideAudioService.class));
    if (notifyDart && ticket.ready) ticket.ended.run();
  }

  @Override public int onStartCommand(Intent intent, int flags, int startId) {
    if (intent == null) { stopSelf(startId); return START_NOT_STICKY; }
    final Ticket ticket = current;
    if (ticket == null || ticket.cancelled || intent.getLongExtra(GENERATION, -1) != ticket.id) {
      if (ticket == null) stopSelf(startId);
      return START_NOT_STICKY;
    }
    if (END.equals(intent.getAction())) {
      stop(this, true);
      return START_NOT_STICKY;
    }
    if (!START.equals(intent.getAction()) || ticket.ready) return START_NOT_STICKY;
    owned = ticket;
    try {
      Notification note = notification(ticket);
      if (Build.VERSION.SDK_INT >= 30) {
        startForeground(NOTIFICATION, note, ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE);
      } else {
        startForeground(NOTIFICATION, note);
      }
      // Keep the active guide's process able to deliver microphone frames
      // while the display is off. This is scoped to the explicit foreground
      // microphone service; no screen lock, auto-restart or background capture.
      PowerManager power = getSystemService(PowerManager.class);
      if (power == null) throw new IllegalStateException("Power manager unavailable");
      guideWakeLock = power.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "TES:LiveGuide");
      guideWakeLock.setReferenceCounted(false);
      guideWakeLock.acquire();
      ticket.ready = true;
      if (ticket.result != null) { ticket.result.success(true); ticket.result = null; }
    } catch (RuntimeException failure) {
      releaseGuideWakeLock();
      ticket.error(); current = null; stopSelf(startId);
    }
    return START_NOT_STICKY;
  }

  @SuppressWarnings("deprecation")
  private Notification notification(Ticket ticket) {
    final Intent end = new Intent(this, GuideAudioService.class).setAction(END)
        .putExtra(GENERATION, ticket.id);
    final PendingIntent endAction = PendingIntent.getService(this, (int) ticket.id,
        end, PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);
    final Notification.Builder builder = Build.VERSION.SDK_INT >= 26
        ? new Notification.Builder(this, CHANNEL) : new Notification.Builder(this);
    builder.setSmallIcon(android.R.drawable.ic_btn_speak_now)
        .setContentTitle("Tour guide is active")
        .setContentText("Microphone may be live while you use other apps.")
        .setCategory(Notification.CATEGORY_SERVICE).setOngoing(true)
        .addAction(new Notification.Action.Builder(android.R.drawable.ic_menu_close_clear_cancel,
            "End tour", endAction).build());
    final Intent launch = getPackageManager().getLaunchIntentForPackage(getPackageName());
    if (launch != null) {
      builder.setContentIntent(PendingIntent.getActivity(this, 0, launch,
          PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE));
    }
    return builder.build();
  }

  @Override public void onTaskRemoved(Intent rootIntent) { stop(this, true); }
  private void releaseGuideWakeLock() {
    if (guideWakeLock != null) {
      if (guideWakeLock.isHeld()) guideWakeLock.release();
      guideWakeLock = null;
    }
  }
  @Override public void onDestroy() {
    releaseGuideWakeLock();
    if (owned != null && current == owned) {
      final Ticket ended = owned;
      current = null;
      ended.error();
      if (ended.ready) ended.ended.run();
    }
    stopForeground(true);
    super.onDestroy();
  }
  @Override public IBinder onBind(Intent intent) { return null; }
}
