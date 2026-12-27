import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'voice_priority.dart';

RTCRtpEncoding initialVideoEncoding(VisualQuality quality) {
  if (quality == VisualQuality.voiceOnly) throw StateError('Voice-only budget');
  return RTCRtpEncoding(maxBitrate: quality.bitrate,
    maxFramerate: quality == VisualQuality.reduced ? 8 : 15);
}

/// Request a cap on the existing single video encoding; no audio sender,
/// renegotiation or remote track. Native success is not measured throughput.
/// Read fresh sender parameters; a rejected/missing encoding fails closed.
Future<void> applyVideoBudget(RTCPeerConnection peer, VisualQuality quality) async {
  if (quality == VisualQuality.voiceOnly) throw StateError('Voice-only budget');
  final senders = (await peer.getSenders()).where((sender) => sender.track?.kind == 'video').toList();
  if (senders.length != 1) throw StateError('Single video sender required');
  final sender = senders.single, parameters = sender.parameters;
  final encodings = parameters.encodings;
  if (encodings == null || encodings.length != 1) throw StateError('Single encoding required');
  final encoding = encodings.single;
  // Only lower an existing cap, never raise it in the same session.
  final target = initialVideoEncoding(quality);
  if (encoding.maxBitrate == null || encoding.maxBitrate! > target.maxBitrate!) {
    encoding.maxBitrate = target.maxBitrate;
  }
  if (encoding.maxFramerate == null || encoding.maxFramerate! > target.maxFramerate!) {
    encoding.maxFramerate = target.maxFramerate;
  }
  if (!await sender.setParameters(parameters)) throw StateError('Video budget rejected');
}
