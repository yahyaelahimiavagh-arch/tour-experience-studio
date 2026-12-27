import 'dart:async';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import '../domain.dart';
import '../media/local_rtc_peer.dart';
import '../session/lan_room_protocol.dart';
import 'visual_room.dart';
import 'video_sdp_policy.dart';
import 'voice_priority.dart';
import 'video_budget.dart';

class _CameraGuestPeer {
  RTCPeerConnection? peer;
  bool offerSent = false, applying = false, answered = false;
  VisualQuality? quality;
}

/// Separate assistant session. No microphone permission/track, no recording,
/// no capture from request/status, no automatic resume after camera loss.
class CameraContributor {
  CameraContributor._(this._client, this.credentials, this._onChange);
  final CameraClient _client;
  final CameraCredentials credentials;
  final void Function() _onChange;
  CameraView? status;
  MediaStream? preview;
  RTCPeerConnection? _peer;
  final Map<String, _CameraGuestPeer> _guestPeers = {};
  Timer? _timer;
  bool _closed = false, _polling = false, _busy = false, _foreground = true;
  bool published = false;
  VisualQuality? _previewQuality;
  VisualQuality get _quality => status?.quality ?? VisualQuality.reduced;
  Future<void> _updateBudget(RTCPeerConnection peer, VisualQuality quality) =>
      applyVideoBudget(peer, quality).timeout(const Duration(seconds: 3));
  bool get closed => _closed;
  bool get busy => _busy;
  bool get canPreview => !_closed && _foreground && !_busy &&
      preview == null && status?.state == CameraState.approved;
  bool get canPublish => !_closed && _foreground && !_busy &&
      preview != null && !published && status?.state == CameraState.approved;

  static Future<CameraContributor> request(String raw, {required void Function() onChange}) async {
    final client = CameraClient(CameraInvite.parse(raw));
    try {
      final credentials = await client.request();
      final session = CameraContributor._(client, credentials, onChange);
      await session.refresh();
      if (session.closed) throw StateError('Camera request unavailable');
      session._timer = Timer.periodic(const Duration(seconds: 2), (_) => unawaited(session.refresh()));
      return session;
    } catch (_) { client.close(); rethrow; }
  }

  Future<void> refresh() async {
    if (_closed || _polling) return;
    _polling = true;
    try {
      final next = await _client.status(credentials);
      if (!_closed) {
        status = next;
        if (next.quality == VisualQuality.voiceOnly) { await close(); return; }
        final peer = _peer;
        if (published && peer != null && next.quality == VisualQuality.reduced &&
            _previewQuality != VisualQuality.reduced) {
          await _updateBudget(peer, next.quality);
          _previewQuality = next.quality;
        }
        for (final id in _guestPeers.keys.toList()) {
          final entry = _guestPeers[id];
          final guestPeer = entry?.peer;
          if (entry != null && guestPeer != null && entry.answered &&
              entry.quality != VisualQuality.reduced && next.quality == VisualQuality.reduced) {
            try {
              await _updateBudget(guestPeer, next.quality);
              entry.quality = next.quality;
            } catch (_) { await _closeGuest(id, notifyHost: true); }
          }
        }
        if (_closed) return;
        _reconcile(next.jobs);
        _onChange();
      }
    } catch (_) { await close(); }
    finally { _polling = false; }
  }

  /// Every job was issued by the director authority to an authenticated
  /// guest. Send the same locally captured video track on a separate direct
  /// peer per job; no remote track relay or additional capture.
  void _reconcile(List<CameraVideoJob> jobs) {
    final allowed = jobs.map((job) => job.id).toSet();
    for (final id in _guestPeers.keys.toList()) {
      if (!allowed.contains(id) || !published || preview == null) {
        unawaited(_closeGuest(id, notifyHost: false));
      }
    }
    if (_closed || !published || !_foreground || preview == null) return;
    for (final job in jobs) {
      final entry = _guestPeers[job.id];
      if (entry == null && job.offerRequired) {
        final next = _CameraGuestPeer();
        _guestPeers[job.id] = next;
        unawaited(_serveGuest(job.id, next, preview!));
      } else if (entry != null && entry.offerSent && !entry.answered &&
          !entry.applying && job.answer != null) {
        unawaited(_applyGuestAnswer(job.id, entry, job.answer!));
      }
    }
  }

  Future<void> _serveGuest(String id, _CameraGuestPeer entry, MediaStream stream) async {
    bool current() => !_closed && _foreground && _guestPeers[id] == entry;
    try {
      final peer = await createLocalPeer();
      if (!current()) { await disposePeer(peer); return; }
      entry.peer = peer;
      peer.onConnectionState = (state) {
        final connection = rtcStatus(state);
        if (current() && (connection == ConnectionStatus.failed ||
            connection == ConnectionStatus.reconnecting || connection == ConnectionStatus.disconnected)) {
          unawaited(_closeGuest(id, notifyHost: true));
        }
      };
      peer.onTrack = (event) {
        event.track.enabled = false;
        if (current()) unawaited(_closeGuest(id, notifyHost: true));
      };
      await peer.addTransceiver(track: stream.getVideoTracks().single,
        init: RTCRtpTransceiverInit(direction: TransceiverDirection.SendOnly,
          streams: <MediaStream>[stream], sendEncodings: [initialVideoEncoding(_quality)]));
      if (!current()) return;
      final offer = await localSdp(peer, await peer.createOffer(<String, dynamic>{}));
      requireBoundedVideoSdp(offer, sendOnly: true);
      if (!current()) return;
      await _client.offerGuest(credentials, id, offer);
      if (current()) entry.offerSent = true;
    } catch (_) {
      if (current()) await _closeGuest(id, notifyHost: true);
    }
  }

  Future<void> _applyGuestAnswer(String id, _CameraGuestPeer entry, String answer) async {
    entry.applying = true;
    try {
      requireBoundedVideoSdp(answer, sendOnly: false);
      final peer = entry.peer;
      if (_closed || _guestPeers[id] != entry || peer == null) return;
      await peer.setRemoteDescription(RTCSessionDescription(answer, 'answer'));
      if (_guestPeers[id] == entry && !_closed) {
        final quality = _quality;
        await _updateBudget(peer, quality);
        if (_guestPeers[id] == entry && !_closed) {
          entry.quality = quality;
          entry.answered = true;
        }
      }
    } catch (_) {
      if (_guestPeers[id] == entry) await _closeGuest(id, notifyHost: true);
    } finally { entry.applying = false; }
  }

  Future<void> _closeGuest(String id, {required bool notifyHost}) async {
    final entry = _guestPeers.remove(id);
    if (entry == null) return;
    final peer = entry.peer;
    if (peer != null) {
      try { await disposePeer(peer); } catch (_) { /* Separate video peer. */ }
    }
    if (notifyHost && !_closed) {
      try { await _client.dropGuest(credentials, id); } catch (_) { /* Grant expiry fallback. */ }
    }
  }

  static Future<void> _stopStream(MediaStream stream) async {
    for (final track in stream.getTracks()) { track.enabled = false; }
    try {
      for (final track in stream.getTracks()) {
        try { await track.stop(); } catch (_) { /* Stop remaining tracks. */ }
      }
    } finally { await stream.dispose(); }
  }

  /// Explicit local preview only, after approval. Conservative initial video
  /// constraints (requested, not measured); no microphone even on assistant.
  Future<void> startPreview() async {
    if (!canPreview) throw StateError('Camera preview unavailable');
    _busy = true;
    _onChange();
    try {
      final stream = await navigator.mediaDevices.getUserMedia(<String, dynamic>{
        'audio': false,
        'video': <String, dynamic>{
          'facingMode': 'environment', 'width': <String, dynamic>{'ideal': 640},
          'height': <String, dynamic>{'ideal': 360},
          'frameRate': <String, dynamic>{'ideal': 15, 'max': 15},
        },
      });
      if (_closed || !_foreground || stream.getAudioTracks().isNotEmpty || stream.getVideoTracks().length != 1) {
        await _stopStream(stream);
        if (!_closed) throw StateError('Camera permission/lifecycle/profile invalid');
        return;
      }
      preview = stream;
    } finally { _busy = false; _onChange(); }
  }

  Future<void> publish() async {
    if (!canPublish) throw StateError('Camera publication unavailable');
    final stream = preview!;
    _busy = true;
    _onChange();
    try {
      final peer = await createLocalPeer();
      if (_closed || !_foreground) { await disposePeer(peer); return; }
      _peer = peer;
      peer.onConnectionState = (state) {
        final connection = rtcStatus(state);
        if (!_closed && (connection == ConnectionStatus.failed || connection == ConnectionStatus.reconnecting ||
            connection == ConnectionStatus.disconnected)) unawaited(close());
      };
      peer.onTrack = (event) { event.track.enabled = false; unawaited(close()); };
      await peer.addTransceiver(track: stream.getVideoTracks().single,
        init: RTCRtpTransceiverInit(direction: TransceiverDirection.SendOnly, streams: <MediaStream>[stream], sendEncodings: [initialVideoEncoding(_quality)]));
      if (_closed) return;
      final offer = await localSdp(peer, await peer.createOffer(<String, dynamic>{}));
      requireVideoSdp(offer, sendOnly: true);
      if (_closed) return;
      final answer = await _client.publish(credentials, offer);
      requireVideoSdp(answer, sendOnly: false);
      if (_closed) return;
      await peer.setRemoteDescription(RTCSessionDescription(answer, 'answer'));
      if (!_closed) {
        final quality = _quality;
        await _updateBudget(peer, quality);
        if (!_closed) {
          _previewQuality = quality;
          published = true;
        }
      }
    } catch (_) {
      await close();
      rethrow;
    } finally { _busy = false; _onChange(); }
  }

  /// Inactive permission dialogs may transiently interrupt a pending preview.
  /// Never keep actual preview/publishing active during inactivity/background.
  void setForeground(bool foreground, {bool permissionDialogPossible = false}) {
    _foreground = foreground;
    if (!foreground && (!permissionDialogPossible || preview != null || _peer != null)) {
      unawaited(close());
    }
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _timer?.cancel();
    final stream = preview;
    preview = null;
    if (stream != null) { for (final track in stream.getTracks()) { track.enabled = false; } }
    final peer = _peer;
    _peer = null;
    published = false;
    final guestClosures = [for (final id in _guestPeers.keys.toList()) _closeGuest(id, notifyHost: false)];
    _onChange();
    try {
      if (stream != null) { try { await _stopStream(stream); } catch (_) { /* Capture disabled above. */ } }
      await Future.wait<void>(guestClosures);
    } finally {
      try { if (peer != null) { try { await disposePeer(peer); } catch (_) { /* Best effort. */ } } } finally {
        try { await _client.leave(credentials); } catch (_) { /* Host expires the grant. */ }
        _client.close();
      }
    }
  }
}
