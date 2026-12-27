import 'dart:async';
import 'dart:io';

import 'package:flutter_webrtc/flutter_webrtc.dart';

import 'lan_signaling.dart';

typedef SpikeStatus = void Function(String status);

/// SINGLE-listener feasibility spike. No TURN or external STUN. No camera.
/// This exercises mic-only audio, not the native mixer or production roles.
Future<RTCPeerConnection> _newPeer(SpikeStatus onStatus) async {
  final peer = await createPeerConnection(<String, dynamic>{
    'iceServers': <Map<String, dynamic>>[],
    'sdpSemantics': 'unified-plan',
  });
  peer.onConnectionState = (state) => onStatus('Peer: ${state.name}');
  return peer;
}

Future<String> _gatherSdp(
  RTCPeerConnection peer,
  RTCSessionDescription description,
) async {
  final complete = Completer<void>();
  peer.onIceGatheringState = (state) {
    if (state == RTCIceGatheringState.RTCIceGatheringStateComplete &&
        !complete.isCompleted) {
      complete.complete();
    }
  };
  try {
    await peer.setLocalDescription(description);
    if (peer.iceGatheringState == RTCIceGatheringState.RTCIceGatheringStateComplete &&
        !complete.isCompleted) {
      complete.complete();
    }
    await complete.future.timeout(const Duration(seconds: 15));
    final result = await peer.getLocalDescription();
    final sdp = result?.sdp;
    if (sdp == null || sdp.isEmpty) {
      throw StateError('No local media description');
    }
    return sdp;
  } finally {
    peer.onIceGatheringState = null;
  }
}

class LanAudioHost {
  LanAudioHost._(this._peer, this._mic, this._signal);

  final RTCPeerConnection _peer;
  final MediaStream _mic;
  final LanSignalHost _signal;
  bool _closed = false;

  String get invite => _signal.invite.toString();

  static Future<LanAudioHost> start(
    InternetAddress address, {
    required SpikeStatus onStatus,
  }) async {
    // Reject invalid addresses before asking for a microphone.
    if (!isLanIpv4(address)) throw const FormatException('Private IPv4 required');
    RTCPeerConnection? peer;
    MediaStream? mic;
    LanSignalHost? signal;
    try {
      onStatus('Requesting microphone access');
      final captured = await navigator.mediaDevices.getUserMedia(
        <String, dynamic>{
          'audio': <String, dynamic>{
            'echoCancellation': true,
            'noiseSuppression': true,
            'autoGainControl': true,
          },
          'video': false,
        },
      );
      mic = captured;
      final tracks = captured.getAudioTracks();
      if (tracks.isEmpty) throw StateError('No microphone track');
      final connection = await _newPeer(onStatus);
      peer = connection;
      for (final track in tracks) {
        await connection.addTrack(track, captured);
      }
      final offer = await _gatherSdp(
        connection,
        await connection.createOffer(<String, dynamic>{}),
      );
      signal = await LanSignalHost.start(
        bindAddress: address,
        offer: offer,
        acceptAnswer: (answer) async {
          await connection.setRemoteDescription(
            RTCSessionDescription(answer, 'answer'),
          );
        },
      );
      onStatus('Waiting for a single listener');
      return LanAudioHost._(connection, captured, signal);
    } on Object {
      await signal?.close();
      if (peer != null) await peer.close();
      if (mic != null) {
        for (final track in mic.getTracks()) {
          await track.stop();
        }
        await mic.dispose();
      }
      rethrow;
    }
  }

  void setMuted(bool mute) {
    if (_closed) return;
    for (final track in _mic.getAudioTracks()) {
      track.enabled = !mute;
    }
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    // Disable publishing immediately, even if signaling disposal takes time.
    setAllTracksDisabled();
    try {
      await _signal.close();
    } finally {
      try {
        await _peer.close();
        await _peer.dispose();
      } finally {
        for (final track in _mic.getTracks()) {
          await track.stop();
        }
        await _mic.dispose();
      }
    }
  }

  void setAllTracksDisabled() {
    for (final track in _mic.getTracks()) {
      track.enabled = false;
    }
  }
}

class LanAudioGuest {
  LanAudioGuest._(this._peer);

  final RTCPeerConnection _peer;
  bool _closed = false;

  static Future<LanAudioGuest> join(
    String rawInvite, {
    required SpikeStatus onStatus,
  }) async {
    final invite = LanInvite.parse(rawInvite);
    final signal = LanSignalGuest(invite);
    RTCPeerConnection? peer;
    try {
      final offer = await signal.offer();
      final connection = await _newPeer(onStatus);
      peer = connection;
      connection.onTrack = (RTCTrackEvent event) {
        if (event.track.kind == 'audio') {
          onStatus('Remote audio track received; audible output not yet verified');
        }
      };
      await connection.setRemoteDescription(RTCSessionDescription(offer, 'offer'));
      final answer = await _gatherSdp(
        connection,
        await connection.createAnswer(<String, dynamic>{}),
      );
      await signal.submitAnswer(answer);
      onStatus('Answer accepted; waiting for peer connection');
      return LanAudioGuest._(connection);
    } on Object {
      if (peer != null) {
        await peer.close();
        await peer.dispose();
      }
      rethrow;
    } finally {
      signal.close();
    }
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    try {
      await _peer.close();
    } finally {
      await _peer.dispose();
    }
  }
}
