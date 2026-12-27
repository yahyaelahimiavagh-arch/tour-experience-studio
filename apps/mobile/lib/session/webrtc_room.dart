import 'dart:async';
import 'dart:io';

import 'package:flutter_webrtc/flutter_webrtc.dart';

import '../domain.dart';
import '../media/lan_signaling.dart';
import 'lan_room_protocol.dart';
import 'room_authority.dart';
import 'sdp_policy.dart';

ConnectionStatus _rtcStatus(RTCPeerConnectionState state) {
  final name = state.name.toLowerCase();
  if (name.endsWith('disconnected')) return ConnectionStatus.reconnecting;
  if (name.endsWith('connected')) return ConnectionStatus.connected;
  if (name.endsWith('connecting')) return ConnectionStatus.connecting;
  if (name.endsWith('failed')) return ConnectionStatus.failed;
  if (name.endsWith('closed')) return ConnectionStatus.disconnected;
  return ConnectionStatus.connecting;
}

Future<RTCPeerConnection> _createLocalPeer() => createPeerConnection(<String, dynamic>{
  'iceServers': <Map<String, dynamic>>[],
  'sdpSemantics': 'unified-plan',
});

Future<String> _localSdp(RTCPeerConnection peer, RTCSessionDescription description) async {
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

Future<void> _disposePeer(RTCPeerConnection peer) async {
  peer.onConnectionState = null;
  peer.onTrack = null;
  try { await peer.close(); } finally { await peer.dispose(); }
}

/// One explicitly captured microphone, a separate outbound peer for each
/// guest. No music is injected and no guest publishes a microphone/camera.
class WebRtcRoomHostMedia implements RoomHostMedia {
  WebRtcRoomHostMedia._(this._microphone);
  final MediaStream _microphone;
  final Map<String, RTCPeerConnection> _peers = {};
  final Set<String> _pending = {};
  bool _closed = false;

  static Future<WebRtcRoomHostMedia> capture() async {
    final stream = await navigator.mediaDevices.getUserMedia(<String, dynamic>{
      'audio': <String, dynamic>{
        'echoCancellation': true, 'noiseSuppression': true, 'autoGainControl': true,
      },
      'video': false,
    });
    if (stream.getAudioTracks().isEmpty) {
      await stream.dispose();
      throw StateError('No microphone track');
    }
    return WebRtcRoomHostMedia._(stream);
  }

  void mute(bool muted) {
    if (_closed) return;
    for (final track in _microphone.getAudioTracks()) { track.enabled = !muted; }
  }

  @override
  Future<String> offer(String memberId, void Function(ConnectionStatus) onConnection) async {
    if (_closed || _peers.containsKey(memberId) || !_pending.add(memberId)) {
      throw StateError('Peer already exists or media closed');
    }
    RTCPeerConnection? connection;
    var registered = false;
    try {
      connection = await _createLocalPeer();
      final current = connection;
      if (_closed || !_pending.contains(memberId)) throw StateError('Invitation revoked');
      _peers[memberId] = current;
      registered = true;
      current.onConnectionState = (state) {
        if (_peers[memberId] == current && !_closed) onConnection(_rtcStatus(state));
      };
      current.onTrack = (event) {
        // Defense in depth: never enable unexpected inbound media on host.
        event.track.enabled = false;
      };
      for (final track in _microphone.getAudioTracks()) {
        await current.addTransceiver(
          track: track,
          init: RTCRtpTransceiverInit(
            direction: TransceiverDirection.SendOnly,
            streams: <MediaStream>[_microphone],
          ),
        );
      }
      final offer = await _localSdp(current, await current.createOffer(<String, dynamic>{}));
      if (_closed || _peers[memberId] != current) throw StateError('Invitation revoked');
      return offer;
    } on Object {
      final registered = _peers.remove(memberId);
      if (registered != null) {
        await _disposePeer(registered);
      } else if (connection != null && !registered) {
        // Creation finished after a concurrent revoke or close.
        await _disposePeer(connection);
      }
      rethrow;
    } finally {
      _pending.remove(memberId);
    }
  }

  @override
  Future<void> accept(String memberId, String answer) async {
    final peer = _peers[memberId];
    if (_closed || peer == null) throw StateError('Unknown peer');
    requireReceiveOnlyAudioAnswer(answer);
    await peer.setRemoteDescription(RTCSessionDescription(answer, 'answer'));
  }

  @override
  Future<void> remove(String memberId) async {
    _pending.remove(memberId);
    final peer = _peers.remove(memberId);
    if (peer != null) await _disposePeer(peer);
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    mute(true);
    _closed = true;
    _pending.clear();
    final peers = _peers.values.toList(growable: false);
    _peers.clear();
    for (final peer in peers) {
      try { await _disposePeer(peer); } on Object { /* Continue disposing. */ }
    }
    try {
      for (final track in _microphone.getTracks()) { await track.stop(); }
    } finally {
      await _microphone.dispose();
    }
  }
}

class LanRoomHost {
  LanRoomHost._(this.server, this.media);
  final LanRoomServer server;
  final WebRtcRoomHostMedia media;

  static Future<LanRoomHost> start(
    InternetAddress address, {
    required void Function() onChange,
    int capacity = 5,
  }) async {
    if (!isLanIpv4(address)) throw const FormatException('Private IPv4 required');
    final authority = RoomAuthority(capacity: capacity);
    final media = await WebRtcRoomHostMedia.capture();
    try {
      final server = await LanRoomServer.start(
        address: address, authority: authority, media: media, onChange: onChange,
      );
      return LanRoomHost._(server, media);
    } on Object {
      await media.close();
      rethrow;
    }
  }

  String get invitation => server.invite.toString();
  List<GuestView> get guests => server.authority.guests;
  bool get muted => server.authority.muted;

  void setMuted(bool muted) {
    server.authority.setMuted(muted);
    media.mute(muted);
  }

  Future<void> close() async {
    // Disable the microphone before waiting for HTTP/peer disposal.
    media.mute(true);
    await server.close();
  }
}

class LanRoomGuest {
  LanRoomGuest._(this._client, this.credentials, this._peer, this._onChange);

  final LanRoomClient _client;
  final GuestCredentials credentials;
  final RTCPeerConnection _peer;
  final void Function() _onChange;
  final List<MediaStreamTrack> _remoteTracks = [];
  Timer? _heartbeat;
  bool _closed = false;
  bool _polling = false;
  bool _muted = false;
  bool _statusUnavailable = false;
  ConnectionStatus _connection = ConnectionStatus.connecting;
  RoomRemoteStatus? _remote;

  ConnectionStatus get connection => _connection;
  RoomRemoteStatus? get remote => _remote;
  bool get statusUnavailable => _statusUnavailable;
  bool get muted => _muted;
  bool get receivedTrack => _remoteTracks.isNotEmpty;

  static Future<LanRoomGuest> join(String rawInvitation, {required void Function() onChange}) async {
    final invite = RoomInvite.parse(rawInvitation);
    final client = LanRoomClient(invite);
    GuestCredentials? credentials;
    RTCPeerConnection? peer;
    try {
      final result = await client.join();
      credentials = result.credentials;
      peer = await _createLocalPeer();
      final guest = LanRoomGuest._(client, credentials, peer, onChange);
      peer.onConnectionState = (state) {
        if (guest._closed) return;
        guest._connection = _rtcStatus(state);
        onChange();
      };
      peer.onTrack = (event) {
        if (guest._closed || event.track.kind != 'audio') return;
        if (!guest._remoteTracks.contains(event.track)) guest._remoteTracks.add(event.track);
        event.track.enabled = !guest._muted;
        onChange();
      };
      await peer.setRemoteDescription(RTCSessionDescription(result.offer, 'offer'));
      final answer = await _localSdp(peer, await peer.createAnswer(<String, dynamic>{}));
      await client.answer(credentials, answer);
      guest._heartbeat = Timer.periodic(const Duration(seconds: 8), (_) {
        unawaited(guest.refresh());
      });
      unawaited(guest.refresh());
      return guest;
    } on Object {
      try {
        if (credentials != null) await client.leave(credentials).timeout(const Duration(seconds: 3));
      } on Object { /* A dead host cannot revoke remotely; lease expires. */ }
      client.close();
      if (peer != null) await _disposePeer(peer);
      rethrow;
    }
  }

  Future<void> refresh() async {
    if (_closed || _polling) return;
    _polling = true;
    try {
      final status = await _client.status(credentials);
      if (!_closed) {
        _remote = status;
        _statusUnavailable = false;
      }
    } on Object {
      if (!_closed) {
        _statusUnavailable = true;
        _remote = null;
      }
    } finally {
      _polling = false;
      if (!_closed) _onChange();
    }
  }

  void setMuted(bool muted) {
    if (_closed) return;
    _muted = muted;
    for (final track in _remoteTracks) { track.enabled = !muted; }
    _onChange();
  }

  /// Rejoin is explicit: stop this peer and request a fresh membership,
  /// not an unverified promise of seamless or automatic continuation.
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _heartbeat?.cancel();
    for (final track in _remoteTracks) { track.enabled = false; }
    try {
      await _disposePeer(_peer);
    } finally {
      try {
        await _client.leave(credentials).timeout(const Duration(seconds: 3));
      } on Object { /* The short membership lease is the fallback. */ }
      _client.close();
    }
  }
}
