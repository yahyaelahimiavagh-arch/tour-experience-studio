import 'dart:async';
import '../domain.dart';
import '../session/lan_room_protocol.dart' show RoomHostMedia;
import 'online_contract.dart';
import 'online_signaling.dart';

/// Testable online director controller; control-plane polling continues while
/// individual native ICE gathering is pending. No automatic LAN crossover.
class OnlineDirectorSession {
  OnlineDirectorSession(this.client, this.credentials, this.media, {
    required this.setMediaMuted, required this.onChange,
  }) : _invitation = credentials.invitation;
  final OnlineSignalingClient client;
  final OnlineDirectorCredentials credentials;
  final RoomHostMedia media;
  final void Function(bool) setMediaMuted;
  final void Function() onChange;
  final _owned = <String>{}, _working = <String>{}, _dropping = <String>{}, _retired = <String>{}, _acceptStarted = <String>{};
  Set<String> _current = {};
  List<OnlineMemberView> members = const [];
  Timer? _timer;
  bool _closed = false, _polling = false, _controlBusy = false, muted = false, locked = false;
  bool get closed => _closed;
  String _invitation;
  String get invitation => OnlineInvitation(client.origin, credentials.roomId, _invitation).shareLink();

  Future<void> start({bool autoPoll = true}) async {
    await tick();
    if (!_closed && autoPoll) {
      _timer = Timer.periodic(const Duration(seconds: 2), (_) => unawaited(tick()));
    }
  }
  Future<void> tick() async {
    if (_closed || _polling) return;
    _polling = true;
    try {
      final next = await client.directorStatus(credentials);
      if (_closed) return;
      members = next;
      _current = next.map((m) => m.id).toSet();
      _retired.removeWhere((id) => !_current.contains(id) && !_dropping.contains(id));
      _acceptStarted.removeWhere((id) => !_current.contains(id));
      for (final id in _owned.toList()) {
        if (!_current.contains(id)) {
          _owned.remove(id);
          unawaited(_removeMedia(id));
        }
      }
      for (final member in next) {
        if (_dropping.contains(member.id) || _retired.contains(member.id)) continue;
        if (member.stage == OnlineStage.requested && !_owned.contains(member.id) && _working.add(member.id)) {
          _owned.add(member.id);
          unawaited(_offer(member.id));
        } else if (member.stage == OnlineStage.answered && _owned.contains(member.id) && !_acceptStarted.contains(member.id) && _working.add(member.id)) {
          _acceptStarted.add(member.id);
          unawaited(_accept(member.id, member.answer!));
        }
      }
      onChange();
    } catch (_) { await close(); }
    finally { _polling = false; }
  }
  bool _valid(String id) => !_closed && _owned.contains(id) && _current.contains(id) && !_dropping.contains(id);
  Future<void> _offer(String id) async {
    try {
      final offer = await media.offer(id, (state) {
        if (_valid(id) && (state == ConnectionStatus.failed || state == ConnectionStatus.reconnecting ||
            state == ConnectionStatus.disconnected)) unawaited(drop(id));
      });
      if (!_valid(id)) { await _removeMedia(id); return; }
      await client.offer(credentials, id, offer);
      if (!_valid(id)) await _removeMedia(id);
    } catch (_) { if (_valid(id)) await drop(id); }
    finally { _working.remove(id); }
  }
  Future<void> _accept(String id, String answer) async {
    try {
      await media.accept(id, answer);
      if (!_valid(id)) { await _removeMedia(id); return; }
      await client.activate(credentials, id);
      if (!_valid(id)) await _removeMedia(id);
    } catch (_) { if (_valid(id)) await drop(id); }
    finally { _working.remove(id); }
  }
  Future<void> _removeMedia(String id) async { try { await media.remove(id); } catch (_) {} }
  Future<void> drop(String id) async {
    if (_closed || !_dropping.add(id)) return;
    _retired.add(id);
    _owned.remove(id);
    _current.remove(id);
    try {
      await _removeMedia(id);
      if (!_closed) await client.remove(credentials, id);
    } catch (_) { await close(); }
    finally { _dropping.remove(id); }
  }
  Future<void> changeMute(bool value) async {
    if (_closed || _controlBusy) return;
    _controlBusy = true;
    // Never enable unmuted media until the authority accepts the new state.
    if (value) setMediaMuted(true);
    try {
      await client.mute(credentials, value);
      if (!_closed) { muted = value; setMediaMuted(value); onChange(); }
    } catch (_) { await close(); } finally { _controlBusy = false; }
  }
  Future<void> lockInvitation() async {
    if (_closed || _controlBusy) return;
    _controlBusy = true;
    try { await client.lock(credentials); if (!_closed) { locked = true; onChange(); } }
    catch (_) { await close(); } finally { _controlBusy = false; }
  }
  Future<void> rotateInvitation() async {
    if (_closed || _controlBusy) return;
    _controlBusy = true;
    try { final next = await client.rotate(credentials); if (!_closed) { _invitation = next; locked = false; onChange(); } }
    catch (_) { await close(); } finally { _controlBusy = false; }
  }
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _timer?.cancel();
    _current.clear(); _owned.clear(); members = const [];
    setMediaMuted(true);
    onChange();
    try { await media.close(); } catch (_) {}
    try { await client.end(credentials).timeout(const Duration(seconds: 3)); } catch (_) {}
    client.close();
  }
}

abstract interface class OnlineGuestMedia {
  Future<String> answer(String offer, void Function() onLost);
  void setListening(bool enabled);
  Future<void> close();
}

/// Guest has no publishing media. A fresh membership is required after a
/// lost control plane/peer, never automatically restarts an old grant.
class OnlineGuestSession {
  OnlineGuestSession(this.client, this.credentials, this.media, {required this.onChange});
  final OnlineSignalingClient client;
  final OnlineGuestCredentials credentials;
  final OnlineGuestMedia media;
  final void Function() onChange;
  Timer? _timer;
  bool _closed = false, _polling = false, _negotiating = false, _answered = false;
  bool get closed => _closed;
  bool locallyMuted = false;
  bool active = false, hostMuted = false;
  OnlineStage? stage;
  Future<void> start({bool autoPoll = true}) async {
    await tick();
    if (!_closed && autoPoll) _timer = Timer.periodic(const Duration(seconds: 2), (_) => unawaited(tick()));
  }
  Future<void> tick() async {
    if (_closed || _polling) return;
    _polling = true;
    try {
      final view = await client.guestStatus(credentials);
      if (_closed) return;
      stage = view.stage;
      hostMuted = view.muted;
      if (view.stage == OnlineStage.offered && !_answered && !_negotiating) {
        _negotiating = true;
        unawaited(_answer(view.offer!));
      }
      active = _answered && view.stage == OnlineStage.active;
      media.setListening(active && !locallyMuted && !hostMuted);
      onChange();
    } catch (_) { await close(); }
    finally { _polling = false; }
  }
  Future<void> _answer(String offer) async {
    try {
      final answer = await media.answer(offer, () => unawaited(close()));
      if (_closed) return;
      await client.answer(credentials, answer);
      if (!_closed) _answered = true;
    } catch (_) { await close(); }
    finally { _negotiating = false; }
  }
  void muteLocal(bool value) {
    if (_closed) return;
    locallyMuted = value;
    media.setListening(active && !value && !hostMuted);
    onChange();
  }
  Future<void> close() async {
    if (_closed) return;
    _closed = true; active = false;
    _timer?.cancel();
    media.setListening(false);
    onChange();
    try { await media.close(); } catch (_) {}
    try { await client.leave(credentials).timeout(const Duration(seconds: 3)); } catch (_) {}
    client.close();
  }
}
