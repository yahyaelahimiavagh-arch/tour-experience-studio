import 'dart:async';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import '../domain.dart';

ConnectionStatus rtcStatus(RTCPeerConnectionState state) {
  final name = state.name.toLowerCase();
  if (name.endsWith('disconnected')) return ConnectionStatus.reconnecting;
  if (name.endsWith('connected')) return ConnectionStatus.connected;
  if (name.endsWith('connecting')) return ConnectionStatus.connecting;
  if (name.endsWith('failed')) return ConnectionStatus.failed;
  if (name.endsWith('closed')) return ConnectionStatus.disconnected;
  return ConnectionStatus.connecting;
}

Future<RTCPeerConnection> createLocalPeer() => createPeerConnection(<String, dynamic>{
  'iceServers': <Map<String, dynamic>>[],
  'sdpSemantics': 'unified-plan',
});

Future<String> localSdp(RTCPeerConnection peer, RTCSessionDescription description) async {
  final complete = Completer<void>();
  peer.onIceGatheringState = (state) {
    if (state == RTCIceGatheringState.RTCIceGatheringStateComplete && !complete.isCompleted) {
      complete.complete();
    }
  };
  try {
    await peer.setLocalDescription(description);
    if (peer.iceGatheringState == RTCIceGatheringState.RTCIceGatheringStateComplete &&
        !complete.isCompleted) complete.complete();
    await complete.future.timeout(const Duration(seconds: 15));
    final sdp = (await peer.getLocalDescription())?.sdp;
    if (sdp == null || sdp.isEmpty) throw StateError('Missing local SDP');
    return sdp;
  } finally {
    peer.onIceGatheringState = null;
  }
}

Future<void> disposePeer(RTCPeerConnection peer) async {
  peer.onConnectionState = null;
  peer.onTrack = null;
  try { await peer.close(); } finally { await peer.dispose(); }
}

