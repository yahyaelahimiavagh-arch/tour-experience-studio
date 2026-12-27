import 'dart:async';
import 'dart:math';
import '../domain.dart';
import '../session/room_authority.dart';
import 'video_sdp_policy.dart';
import 'voice_priority.dart';
import 'still_media.dart';

String _token() {
  final random = Random.secure();
  return List<String>.generate(16, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
}
bool _matches(String expected, String? provided) {
  if (provided == null || expected.length != provided.length) return false;
  var difference = 0;
  for (var i = 0; i < expected.length; i++) {
    difference |= expected.codeUnitAt(i) ^ provided.codeUnitAt(i);
  }
  return difference == 0;
}

enum CameraState { requested, approved, publishing, available }
enum CameraMediaSignal { ready, lost }

class CameraCredentials {
  const CameraCredentials({required this.sessionId, required this.sourceId, required this.token});
  final String sessionId, sourceId, token;
}

class CameraView {
  const CameraView(this.sourceId, this.state, this.selected, {this.jobs = const [], this.quality = VisualQuality.standard});
  final String sourceId;
  final CameraState state;
  final bool selected;
  final List<CameraVideoJob> jobs;
  final VisualQuality quality;
}

class CameraVideoJob {
  const CameraVideoJob(this.id, this.offerRequired, this.answer);
  final String id;
  final bool offerRequired;
  final String? answer;
}

class VideoSubscriptionTicket {
  const VideoSubscriptionTicket(this.id, this.epoch);
  final String id;
  final int epoch;
}

class VideoSubscriptionOffer {
  const VideoSubscriptionOffer(this.id, this.epoch, this.sdp);
  final String id;
  final String? sdp;
  final int epoch;
}

/// Director preview upstream only. Guest video is distributed directly by
/// the assistant; the director never relays remote tracks.
abstract interface class VisualHostMedia {
  Future<String> answerCamera(String sourceId, String offer, void Function(CameraMediaSignal) onSignal);
  Future<void> removeCamera(String sourceId);
  Future<void> close();
}

class _Camera {
  _Camera(this.credentials, this.lastSeen);
  final CameraCredentials credentials;
  DateTime lastSeen;
  CameraState state = CameraState.requested;
  bool ready = false, negotiated = false;
  CameraView view(bool selected, VisualQuality quality) => CameraView(credentials.sourceId, state, selected, quality: quality);
}

class _Subscription {
  _Subscription(this.id, this.epoch, this.created) : lastSeen = created;
  final DateTime created;
  DateTime lastSeen;
  final String id;
  final int epoch;
  String? offer, answer;
}

/// Trusted-LAN control plane, one camera grant and at most two video peers
/// by default. The cap is an experiment, NOT a measured device capacity.
/// Local director methods are deliberately not exposed by HTTP.
class VisualRoom {
  VisualRoom({required this.room, required this.media, this.videoCapacity = 2,
    this.lease = const Duration(seconds: 30), DateTime Function()? clock,
    required this.onChange}) : _clock = clock ?? DateTime.now {
    if (videoCapacity < 1 || videoCapacity > 2 || lease <= Duration.zero) {
      throw ArgumentError('Invalid visual room limit');
    }
  }
  final RoomAuthority room;
  final VisualHostMedia media;
  final int videoCapacity;
  final Duration lease;
  final DateTime Function() _clock;
  final void Function() onChange;
  String? _invitation;
  DateTime? _inviteUntil;
  _Camera? _camera;
  final Map<String, _Subscription> _subscribers = {};
  bool _selected = false, _closed = false;
  int _epoch = 0;
  final _priority = VoicePriority();
  ApprovedStill? _still;
  final Map<String, DateTime> _stillDownloads = {};
  DateTime? _lastStillTransfer;
  VisualQuality get quality => _priority.quality;
  ApprovedStill? get still => _still;
  bool get hasVisual => _camera != null || _still != null;
  CameraView? get camera => _camera?.view(_selected, _still == null ? quality : VisualQuality.reduced);

  /// Local audio monitor only. A suspension revokes even preview capture.
  Future<void> observeVoice(Iterable<VoiceHealth> health) async {
    if (_closed || !hasVisual || !_priority.observe(health)) return;
    if (quality == VisualQuality.voiceOnly) {
      await stopAllVisual();
    } else { onChange(); }
  }
  Future<void> stopAllVisual() async {
    final stop = pauseVideo();
    final revoke = _revoke();
    await Future.wait<void>([stop, revoke]);
  }

  void resetQuality() {
    _active();
    if (hasVisual) throw const RoomFault(409, 'stop_visual_before_reset');
    _priority.reset();
    onChange();
  }

  /// Director explicitly selects one previously rights-confirmed still.
  /// This invalidates live subscriptions; no image is automatically pushed.
  void selectStill(ApprovedStill image) {
    _active();
    if (quality == VisualQuality.voiceOnly) throw const RoomFault(409, 'voice_priority');
    _selected = false;
    _subscribers.clear();
    _still = image;
    _stillDownloads.clear();
    _epoch++;
    onChange();
  }

  ApprovedStill guestStill(String memberId, String? token, int epoch) {
    _guest(memberId, token);
    final image = _still;
    if (image == null || epoch != _epoch || quality == VisualQuality.voiceOnly) {
      throw const RoomFault(410, 'still_not_current');
    }
    final previous = _stillDownloads[memberId];
    if (previous != null && _clock().difference(previous) < const Duration(seconds: 8)) {
      throw const RoomFault(429, 'still_rate_limited');
    }
    final lastTransfer = _lastStillTransfer;
    if (lastTransfer != null && _clock().difference(lastTransfer) < const Duration(seconds: 1)) {
      throw const RoomFault(429, 'still_room_rate_limited');
    }
    _lastStillTransfer = _clock();
    _stillDownloads[memberId] = _clock();
    return image;
  }
  bool get selected => _selected && _camera?.state == CameraState.available;
  int get epoch => _epoch;
  int get subscribers => _subscribers.length;
  String? get invitation => _inviteUntil != null && _clock().isBefore(_inviteUntil!) ? _invitation : null;

  void _active() {
    if (_closed || room.status != SessionStatus.active) throw const RoomFault(410, 'visual_room_ended');
  }

  /// Local explicit invitation action. Rotating invalidates older invitations.
  String issueInvitation() {
    _active();
    if (quality == VisualQuality.voiceOnly) throw const RoomFault(409, 'voice_priority');
    if (_camera != null) throw const RoomFault(409, 'camera_slot_occupied');
    _invitation = _token();
    _inviteUntil = _clock().add(const Duration(minutes: 2));
    onChange();
    return _invitation!;
  }

  CameraCredentials request(String? token) {
    _active();
    if (quality == VisualQuality.voiceOnly) throw const RoomFault(409, 'voice_priority');
    final valid = invitation;
    if (valid == null || !_matches(valid, token)) throw const RoomFault(401, 'camera_invitation_invalid');
    if (_camera != null) throw const RoomFault(409, 'camera_slot_occupied');
    _invitation = null;
    _inviteUntil = null;
    final credentials = CameraCredentials(sessionId: room.sessionId, sourceId: _token(), token: _token());
    _camera = _Camera(credentials, _clock());
    onChange();
    return credentials;
  }

  _Camera _authenticate(String id, String? token) {
    _active();
    final current = _camera;
    if (current == null || current.credentials.sourceId != id || !_matches(current.credentials.token, token)) {
      throw const RoomFault(401, 'camera_unauthorized');
    }
    if (_clock().difference(current.lastSeen) >= lease) {
      unawaited(_revoke());
      throw const RoomFault(410, 'camera_lease_expired');
    }
    current.lastSeen = _clock();
    return current;
  }

  CameraView status(String id, String? token) {
    final current = _authenticate(id, token);
    return CameraView(current.credentials.sourceId, current.state, _selected,
      quality: _still == null ? quality : VisualQuality.reduced,
      jobs: List.unmodifiable(selected ? _subscribers.values.map((s) =>
        CameraVideoJob(s.id, s.offer == null, s.answer)) : <CameraVideoJob>[]));
  }

  /// Local-only approval of the exact request. Does not access camera.
  void approve(String sourceId) {
    _active();
    final current = _camera;
    if (current == null || current.credentials.sourceId != sourceId ||
        current.state != CameraState.requested || _clock().difference(current.lastSeen) >= lease) {
      throw const RoomFault(409, 'camera_request_not_current');
    }
    current.state = CameraState.approved;
    onChange();
  }

  Future<String> publish(String id, String? token, String offer) async {
    final current = _authenticate(id, token);
    if (current.state != CameraState.approved) throw const RoomFault(409, 'camera_not_approved');
    requireBoundedVideoSdp(offer, sendOnly: true);
    current.state = CameraState.publishing;
    onChange();
    try {
      final answer = await media.answerCamera(id, offer, (signal) {
        if (_camera != current || _closed) return;
        if (signal == CameraMediaSignal.lost) {
          unawaited(_revoke());
        } else {
          current.ready = true;
          _available(current);
        }
      }).timeout(const Duration(seconds: 24));
      if (_camera != current || _closed) throw const RoomFault(410, 'camera_revoked');
      requireBoundedVideoSdp(answer, sendOnly: false);
      current.negotiated = true;
      current.lastSeen = _clock();
      _available(current);
      return answer;
    } catch (_) {
      if (_camera == current) { await _revoke(); }
      else { await _safeRemoveCamera(id); }
      rethrow;
    }
  }

  void _available(_Camera current) {
    if (_camera == current && current.ready && current.negotiated) {
      current.state = CameraState.available;
      onChange();
    }
  }

  /// Local-only program selection. A ready track is not physical proof of
  /// rendered video. Guest must explicitly subscribe; no automatic restart.
  void select(String sourceId) {
    _active();
    final current = _camera;
    if (current == null || current.credentials.sourceId != sourceId ||
        current.state != CameraState.available || _clock().difference(current.lastSeen) >= lease) {
      throw const RoomFault(409, 'camera_unavailable');
    }
    if (quality == VisualQuality.voiceOnly) throw const RoomFault(409, 'voice_priority');
    if (!_selected) {
      _still = null;
      _stillDownloads.clear();
      _selected = true; _epoch++; onChange();
    }
  }

  Future<void> pauseVideo() async {
    if (_selected || _still != null) { _selected = false; _still = null; _epoch++; }
    _stillDownloads.clear();
    _subscribers.clear();
    onChange();
  }

  void _guest(String memberId, String? token, {bool requireConnected = true}) {
    _active();
    final view = room.heartbeat(memberId, token);
    if (!view.answered || (requireConnected && view.connection != ConnectionStatus.connected)) {
      throw const RoomFault(409, 'audio_not_ready');
    }
  }

  VideoSubscriptionTicket requestVideo(String memberId, String? token) {
    _guest(memberId, token);
    if (!selected) throw const RoomFault(409, 'video_not_selected');
    if (_subscribers.containsKey(memberId) || _subscribers.length >= videoCapacity) {
      throw const RoomFault(409, 'video_slot_unavailable');
    }
    final sub = _Subscription(_token(), _epoch, _clock());
    _subscribers[memberId] = sub;
    onChange();
    return VideoSubscriptionTicket(sub.id, sub.epoch);
  }

  _Subscription _guestSubscription(String memberId, String? token, String subscriptionId) {
    _guest(memberId, token);
    final sub = _subscribers[memberId];
    if (sub == null || sub.id != subscriptionId || sub.epoch != _epoch || !selected) {
      throw const RoomFault(410, 'video_subscription_revoked');
    }
    sub.lastSeen = _clock();
    return sub;
  }

  VideoSubscriptionOffer guestStatus(String memberId, String? token, String subscriptionId) {
    final sub = _guestSubscription(memberId, token, subscriptionId);
    return VideoSubscriptionOffer(sub.id, sub.epoch, sub.offer);
  }

  void guestAnswer(String memberId, String? token, String subscriptionId, String answer) {
    final sub = _guestSubscription(memberId, token, subscriptionId);
    if (sub.offer == null || sub.answer != null) throw const RoomFault(409, 'video_answer_not_current');
    requireBoundedVideoSdp(answer, sendOnly: false);
    sub.answer = answer;
    onChange();
  }

  _Subscription _cameraSubscription(String sourceId, String? token, String subscriptionId) {
    _authenticate(sourceId, token);
    if (!selected) throw const RoomFault(409, 'video_not_selected');
    for (final sub in _subscribers.values) {
      if (sub.id == subscriptionId && sub.epoch == _epoch) return sub;
    }
    throw const RoomFault(410, 'video_subscription_revoked');
  }

  /// Assistant offers its own local camera track directly to the guest.
  /// Only this selected, authenticated camera receives/answers jobs.
  void cameraOffer(String sourceId, String? token, String subscriptionId, String offer) {
    final sub = _cameraSubscription(sourceId, token, subscriptionId);
    if (sub.offer != null) throw const RoomFault(409, 'video_offer_already_submitted');
    requireBoundedVideoSdp(offer, sendOnly: true);
    sub.offer = offer;
    onChange();
  }

  void cameraDrop(String sourceId, String? token, String subscriptionId) {
    final sub = _cameraSubscription(sourceId, token, subscriptionId);
    _subscribers.removeWhere((_, item) => identical(item, sub));
    onChange();
  }

  Future<void> guestLeave(String memberId, String? token, String subscriptionId) async {
    _guest(memberId, token, requireConnected: false);
    final current = _subscribers[memberId];
    if (current == null) return;
    if (current.id != subscriptionId) throw const RoomFault(409, 'video_subscription_not_current');
    await removeGuest(memberId);
  }

  /// Called when voice connection degrades, member leaves/expires or room ends.
  /// Both direct video endpoints poll their grant and close when it disappears.
  Future<void> removeGuest(String memberId) async {
    _stillDownloads.remove(memberId);
    if (_subscribers.remove(memberId) != null) onChange();
  }

  Future<void> leaveCamera(String id, String? token) async {
    _authenticate(id, token);
    await _revoke();
  }

  /// Local-only revoke. Invalidates authority synchronously and removes only
  /// video peers. The contributor should stop capture on the next status check.
  Future<void> revoke(String sourceId) async {
    if (_camera?.credentials.sourceId != sourceId) throw const RoomFault(409, 'camera_request_not_current');
    await _revoke();
  }

  Future<void> _revoke() async {
    final current = _camera;
    _camera = null;
    _invitation = null;
    _inviteUntil = null;
    final pause = _selected ? pauseVideo() : Future<void>.value();
    onChange();
    final remove = current == null ? Future<void>.value() : _safeRemoveCamera(current.credentials.sourceId);
    await Future.wait<void>([pause, remove]);
  }

  Future<void> expire() async {
    final current = _camera;
    if (current != null && _clock().difference(current.lastSeen) >= lease) await _revoke();
    for (final member in _subscribers.keys.toList(growable: false)) {
      final sub = _subscribers[member];
      if (!room.contains(member) || (sub != null &&
          (_clock().difference(sub.lastSeen) >= lease ||
          (sub.answer == null && _clock().difference(sub.created) >= lease)))) await removeGuest(member);
    }
  }

  Future<void> _safeRemoveCamera(String id) async {
    try { await media.removeCamera(id); } catch (_) { /* Fail closed in authority. */ }
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    try { await pauseVideo(); await _revoke(); } finally { await media.close(); }
  }
}
