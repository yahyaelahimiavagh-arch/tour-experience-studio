import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Only an explicitly started Android guide service may preserve a room
/// on background. Detach, guests and guides without a ready service retain fail-closed policy.
bool preserveGuideRoom({
  required AppLifecycleState state,
  required bool serviceReady,
  required bool voiceRoomActive,
}) => serviceReady && voiceRoomActive && state != AppLifecycleState.detached;

/// Native service holds the Android microphone foreground entitlement; it
/// does not start any media itself. Stop notifications end the Dart room.
class GuideBackgroundAudio {
  GuideBackgroundAudio({this.channel = const MethodChannel('tes/guide_background')});
  final MethodChannel channel;

  Future<bool> prepare() async => await channel.invokeMethod<bool>('prepare') == true;
  Future<void> start(VoidCallback onStopped) async {
    channel.setMethodCallHandler((call) async {
      if (call.method == 'stopped') onStopped();
    });
    if (await channel.invokeMethod<bool>('start').timeout(const Duration(seconds: 7)) != true) {
      throw StateError('Guide background service unavailable');
    }
  }

  Future<void> shareInvitation(String invitation) => channel.invokeMethod<void>('share', {'invitation': invitation});

  Future<void> stop() async {
    try { await channel.invokeMethod<void>('stop').timeout(const Duration(seconds: 3)); }
    on Object { /* Guide media teardown remains independent of the service. */ }
    finally { channel.setMethodCallHandler(null); }
  }
}
