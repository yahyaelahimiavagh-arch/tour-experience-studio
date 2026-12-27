import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'audio_diagnostics.dart';

Future<AudioRtpSnapshot?> readInboundAudioStats(RTCPeerConnection? peer) async {
  if (peer == null) return null;
  try {
    final stats = await peer.getStats().timeout(const Duration(seconds: 2));
    return AudioRtpSnapshot.extract(stats.map((s) => RtcNumericReport(s.id, s.type, s.values)));
  } catch (_) { return null; }
}
