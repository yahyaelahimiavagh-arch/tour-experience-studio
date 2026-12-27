import 'dart:async';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import '../domain.dart';
import '../media/local_rtc_peer.dart';
import '../session/lan_room_protocol.dart';
import '../session/room_authority.dart';
import 'visual_room.dart';
import 'video_sdp_policy.dart';

bool _lost(RTCPeerConnectionState state) {
  final status = rtcStatus(state);
  return status == ConnectionStatus.failed || status == ConnectionStatus.reconnecting ||
      status == ConnectionStatus.disconnected;
}

class _Upstream {
  RTCPeerConnection? peer;
  MediaStreamTrack? track;
  MediaStream? stream;
  bool connected = false, signaled = false;
}
/// Source-level trusted-LAN director preview candidate. Local camera
/// distribution uses direct assistant-to-guest peers, not remote track relay.
class WebRtcVisualHostMedia implements VisualHostMedia {
  final Map<String, _Upstream> _sources = {};
  bool _closed = false;

  MediaStream? preview(String sourceId) => _sources[sourceId]?.stream;

  @override
  Future<String> answerCamera(String sourceId, String offer, void Function(CameraMediaSignal) onSignal) async {
    requireVideoSdp(offer, sendOnly: true);
    if (_closed || _sources.isNotEmpty) throw StateError('Camera slot unavailable');
    final entry = _Upstream();
    _sources[sourceId] = entry;
    bool current() => !_closed && _sources[sourceId] == entry;
    void maybeReady() {
      if (current() && entry.connected && entry.track != null && !entry.signaled) {
        entry.signaled = true;
        onSignal(CameraMediaSignal.ready);
      }
    }
    try {
      final peer = await createLocalPeer();
      if (!current()) { await disposePeer(peer); throw StateError('Camera revoked'); }
      entry.peer = peer;
      peer.onConnectionState = (state) {
        if (!current()) return;
        if (_lost(state)) { onSignal(CameraMediaSignal.lost); return; }
        entry.connected = rtcStatus(state) == ConnectionStatus.connected;
        maybeReady();
      };
      peer.onTrack = (event) {
        if (!current()) { event.track.enabled = false; return; }
        if (event.track.kind != 'video' || entry.track != null || event.streams.length != 1 ||
            event.streams.first.getAudioTracks().isNotEmpty) {
          event.track.enabled = false;
          onSignal(CameraMediaSignal.lost);
          return;
        }
        entry.track = event.track;
        entry.stream = event.streams.first;
        maybeReady();
      };
      await peer.setRemoteDescription(RTCSessionDescription(offer, 'offer'));
      if (!current()) throw StateError('Camera revoked');
      final answer = await localSdp(peer, await peer.createAnswer(<String, dynamic>{}));
      requireVideoSdp(answer, sendOnly: false);
      if (!current()) throw StateError('Camera revoked');
      return answer;
    } catch (_) {
      if (current()) await removeCamera(sourceId);
      rethrow;
    }
  }

  @override
  Future<void> removeCamera(String sourceId) async {
    final entry = _sources.remove(sourceId);
    // Immediately disable the local preview receiver.
    if (entry?.track != null) entry!.track!.enabled = false;
    if (entry?.peer != null) await disposePeer(entry!.peer!);
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    for (final id in _sources.keys.toList()) {
      try { await removeCamera(id); } catch (_) { /* Dispose remaining peers. */ }
    }
  }
}

/// Guest video receiver owns only its optional video peer. Closing it has no
/// effect on the guest audio peer or room membership.
class GuestVideoReceiver {
  GuestVideoReceiver(this.client, this.credentials, this.onChange);
  final LanRoomClient client;
  final GuestCredentials credentials;
  final void Function() onChange;
  RTCPeerConnection? _peer;
  String? _subscription;
  int? epoch;
  MediaStream? stream;
  MediaStream? _receivedStream;
  MediaStreamTrack? _track;
  bool _closed = false;
  bool get closed => _closed;
  bool negotiated = false;
  Timer? _grantTimer;
  bool _polling = false;

  Future<void> open() async {
    try {
      final ticket = await client.videoOffer(credentials);
      _subscription = ticket.id;
      epoch = ticket.epoch;
      if (_closed) { await _leave(ticket.id); return; }
      String? offerSdp;
      final deadline = Stopwatch()..start();
      while (!_closed && deadline.elapsed < const Duration(seconds: 25)) {
        final status = await client.videoStatus(credentials, ticket.id);
        if (status.epoch != ticket.epoch) throw StateError('Video epoch changed');
        offerSdp = status.sdp;
        if (offerSdp != null) break;
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
      if (_closed) return;
      if (offerSdp == null) throw StateError('Assistant video offer unavailable');
      requireBoundedVideoSdp(offerSdp, sendOnly: true);
      final peer = await createLocalPeer();
      if (_closed) { await disposePeer(peer); return; }
      _peer = peer;
      peer.onConnectionState = (state) { if (!_closed && _lost(state)) unawaited(close()); };
      peer.onTrack = (event) {
        if (_closed) { event.track.enabled = false; return; }
        if (event.track.kind != 'video' || _track != null || event.streams.length != 1 ||
            event.streams.first.getAudioTracks().isNotEmpty) {
          event.track.enabled = false;
          unawaited(close());
          return;
        }
        _track = event.track;
        _receivedStream = event.streams.first;
        event.track.enabled = negotiated;
        if (negotiated) { stream = _receivedStream; onChange(); }
      };
      await peer.setRemoteDescription(RTCSessionDescription(offerSdp, 'offer'));
      if (_closed) return;
      final answer = await localSdp(peer, await peer.createAnswer(<String, dynamic>{}));
      requireVideoSdp(answer, sendOnly: false);
      if (_closed) return;
      await client.videoAnswer(credentials, ticket.id, answer);
      if (!_closed) {
        negotiated = true;
        _track?.enabled = true;
        stream = _receivedStream;
        _grantTimer = Timer.periodic(const Duration(seconds: 2), (_) => unawaited(_checkGrant()));
        onChange();
      }
    } catch (_) {
      await close();
      rethrow;
    }
  }

  Future<void> _checkGrant() async {
    final id = _subscription;
    if (_closed || _polling || id == null) return;
    _polling = true;
    try {
      final status = await client.videoStatus(credentials, id);
      if (!_closed && status.epoch != epoch) await close();
    } catch (_) { await close(); }
    finally { _polling = false; }
  }

  Future<void> _leave(String id) async {
    try { await client.videoLeave(credentials, id); } catch (_) { /* Server lease/revoke fallback. */ }
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _grantTimer?.cancel();
    _track?.enabled = false;
    _track = null;
    stream = null;
    _receivedStream = null;
    final peer = _peer;
    _peer = null;
    final id = _subscription;
    _subscription = null;
    onChange();
    try {
      if (peer != null) { try { await disposePeer(peer); } catch (_) { /* Video only. */ } }
    } finally {
      if (id != null) await _leave(id);
    }
  }
}
