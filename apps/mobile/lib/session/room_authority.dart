import 'dart:math';

import '../domain.dart';

/// A local, in-memory authority for a trusted-LAN feasibility room.
/// It is not a production authentication service.
class RoomFault implements Exception {
  const RoomFault(this.status, this.code);
  final int status;
  final String code;
}

String _secret() {
  final random = Random.secure();
  return List<String>.generate(
    16,
    (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

bool _equalSecret(String expected, String? actual) {
  if (actual == null || expected.length != actual.length) return false;
  var difference = 0;
  for (var i = 0; i < expected.length; i++) {
    difference |= expected.codeUnitAt(i) ^ actual.codeUnitAt(i);
  }
  return difference == 0;
}

class GuestCredentials {
  const GuestCredentials({
    required this.sessionId,
    required this.memberId,
    required this.token,
  });
  final String sessionId;
  final String memberId;
  final String token;
}

class GuestView {
  const GuestView({
    required this.id,
    required this.number,
    required this.connection,
    required this.answered,
  });
  final String id;
  final int number;
  final ConnectionStatus connection;
  final bool answered;
}

class _Member {
  _Member(this.credentials, this.number, this.lastSeen);
  final GuestCredentials credentials;
  final int number;
  DateTime lastSeen;
  ConnectionStatus connection = ConnectionStatus.connecting;
  bool answering = false;
  bool answered = false;

  GuestView view() => GuestView(
    id: credentials.memberId,
    number: number,
    connection: connection,
    answered: answered,
  );
}

class RoomAuthority {
  RoomAuthority({
    this.capacity = 5,
    this.lease = const Duration(seconds: 60),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now {
    if (capacity < 1 || capacity > 5) {
      throw ArgumentError.value(capacity, 'capacity', 'Prototype supports 1–5 slots');
    }
    if (lease <= Duration.zero) throw ArgumentError.value(lease, 'lease');
  }

  final int capacity;
  final Duration lease;
  final DateTime Function() _clock;
  final String sessionId = _secret();
  final String invitation = _secret();
  final Map<String, _Member> _members = {};
  SessionStatus _status = SessionStatus.active;
  int _nextNumber = 1;
  bool _muted = false;

  SessionStatus get status => _status;
  bool get muted => _muted;
  List<GuestView> get guests => List<GuestView>.unmodifiable(
    _members.values.map((member) => member.view()),
  );

  void _requireActive() {
    if (_status != SessionStatus.active) throw const RoomFault(410, 'room_ended');
  }

  GuestCredentials join(String? token, {required String role}) {
    _requireActive();
    if (!_equalSecret(invitation, token)) {
      throw const RoomFault(401, 'invalid_invitation');
    }
    // The only remote role in P02 is guest. Director lives on the local host.
    if (role != SessionRole.guest.name) throw const RoomFault(403, 'guest_only');
    if (_members.length >= capacity) throw const RoomFault(409, 'room_full');
    final credentials = GuestCredentials(
      sessionId: sessionId, memberId: _secret(), token: _secret(),
    );
    _members[credentials.memberId] = _Member(credentials, _nextNumber++, _clock());
    return credentials;
  }

  _Member _member(String id, String? token) {
    _requireActive();
    final member = _members[id];
    if (member == null || !_equalSecret(member.credentials.token, token)) {
      throw const RoomFault(401, 'member_unauthorized');
    }
    if (_clock().difference(member.lastSeen) >= lease) {
      throw const RoomFault(410, 'lease_expired');
    }
    member.lastSeen = _clock();
    return member;
  }

  GuestView heartbeat(String id, String? token) => _member(id, token).view();

  void beginAnswer(String id, String? token) {
    final member = _member(id, token);
    if (member.answering || member.answered) {
      throw const RoomFault(409, 'answer_already_submitted');
    }
    member.answering = true;
  }

  /// Only local media code calls these operations; never a remote command.
  bool completeAnswer(String id) {
    final member = _members[id];
    if (member == null || !member.answering || _status != SessionStatus.active) return false;
    member.answering = false;
    member.answered = true;
    member.lastSeen = _clock();
    return true;
  }

  bool contains(String id) => _status == SessionStatus.active && _members.containsKey(id);
  bool canStream(String id) {
    final member = _members[id];
    return _status == SessionStatus.active && !_muted && member != null &&
        member.answered && member.connection == ConnectionStatus.connected;
  }

  void setConnection(String id, ConnectionStatus status) {
    if (_status == SessionStatus.active) _members[id]?.connection = status;
  }

  void setMuted(bool muted) {
    _requireActive();
    _muted = muted;
  }

  void leave(String id, String? token) {
    _member(id, token);
    remove(id);
  }

  void remove(String id) { _members.remove(id); }

  List<String> expire() {
    final now = _clock();
    final expired = _members.entries
        .where((entry) => now.difference(entry.value.lastSeen) >= lease)
        .map((entry) => entry.key).toList(growable: false);
    for (final id in expired) { remove(id); }
    return expired;
  }

  List<String> end() {
    if (_status == SessionStatus.ended) return const [];
    _status = SessionStatus.ending;
    final ids = _members.keys.toList(growable: false);
    _members.clear();
    _status = SessionStatus.ended;
    return ids;
  }
}
