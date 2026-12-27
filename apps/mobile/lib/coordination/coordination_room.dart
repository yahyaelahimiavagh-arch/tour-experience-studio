import '../domain.dart';
import '../session/room_authority.dart';
import 'coordination_models.dart';

DateTime Function() _steadyClock() {
  final start = DateTime.now();
  final stopwatch = Stopwatch()..start();
  return () => start.add(stopwatch.elapsed);
}

class GuestPosition {
  const GuestPosition(this.number, this.latitude, this.longitude, this.accuracyMeters, this.receivedAt);
  final int number;
  final double latitude, longitude, accuracyMeters;
  final DateTime receivedAt;
}

class DirectorQuestion {
  const DirectorQuestion(this.memberId, this.number, this.question);
  final String memberId;
  final int number;
  final TourQuestion question;
}

class _LocationGrant {
  int sequence = 0;
  bool enabled = false;
  DateTime? renewed;
  GuestPosition? position;
}

/// Session-local coordination. No persistence, cloud or microphone changes.
/// Local director methods are deliberately not exposed via HTTP.
class CoordinationRoom {
  CoordinationRoom(this.room, {required this.onChange, DateTime Function()? clock})
      : _clock = clock ?? _steadyClock();
  final RoomAuthority room;
  final void Function() onChange;
  final DateTime Function() _clock;
  int _nextId = 1, _locationEpoch = 0;
  bool _closed = false, _acceptLocation = false;
  MeetingPoint? _meeting;
  TourAnnouncement? _announcement;
  DateTime? _meetingUntil, _announcementUntil;
  final Set<String> _ack = {};
  final Map<String, TourQuestion> _questions = {};
  final Map<String, DateTime> _lastQuestion = {};
  final Map<String, _LocationGrant> _grants = {};

  void _active() {
    if (_closed || room.status != SessionStatus.active) throw const RoomFault(410, 'coordination_ended');
  }
  GuestView _guest(String member, String? token, {bool connected = false}) {
    _active();
    final view = room.heartbeat(member, token);
    if (!view.answered || (connected && view.connection != ConnectionStatus.connected)) {
      throw const RoomFault(409, 'guest_not_ready');
    }
    return view;
  }

  MeetingPoint? get meeting => _meeting;
  TourAnnouncement? get announcement => _announcement;
  int get acknowledgments => _ack.length;
  bool get locationAllowed => _acceptLocation;
  int get locationEpoch => _locationEpoch;
  List<GuestPosition> get positions {
    final now = _clock();
    return List.unmodifiable(_grants.values.map((g) => g.position)
      .whereType<GuestPosition>()
      .where((p) => now.difference(p.receivedAt) < const Duration(seconds: 20)));
  }
  List<DirectorQuestion> get questions => List.unmodifiable([
    for (final guest in room.guests)
      if (_questions[guest.id]?.state == QuestionState.pending)
        DirectorQuestion(guest.id, guest.number, _questions[guest.id]!),
  ]);

  void setMeeting(String name, String instructions, {double? latitude, double? longitude}) {
    _active();
    _meeting = MeetingPoint.fromJson({'id': _nextId, 'name': name,
      'instructions': instructions, 'latitude': latitude, 'longitude': longitude});
    _nextId++;
    _meetingUntil = _clock().add(const Duration(hours: 3));
    onChange();
  }
  void clearMeeting() { _active(); _meeting = null; _meetingUntil = null; onChange(); }
  void announce(String text) {
    _active();
    _announcement = TourAnnouncement(_nextId++, boundedText(text, 320));
    _announcementUntil = _clock().add(const Duration(minutes: 30));
    _ack.clear();
    onChange();
  }
  void clearAnnouncement() {
    _active();
    _announcement = null; _announcementUntil = null; _ack.clear(); onChange();
  }

  CoordinationSnapshot snapshot(String member, String? token) {
    _guest(member, token);
    expire();
    final notice = _announcement;
    final grant = _grants[member];
    return CoordinationSnapshot(meeting: _meeting,
      announcement: notice == null ? null : TourAnnouncement(notice.id, notice.text, acknowledged: _ack.contains(member)),
      question: _questions[member], locationAllowed: _acceptLocation,
      sharing: grant?.enabled ?? false, sequence: grant?.sequence ?? 0, locationEpoch: _locationEpoch);
  }

  void acknowledge(String member, String? token, int id) {
    _guest(member, token);
    expire();
    if (_announcement?.id != id) throw const RoomFault(409, 'announcement_not_current');
    if (_ack.add(member)) onChange();
  }

  void ask(String member, String? token, String text) {
    _guest(member, token);
    if (_questions[member]?.state == QuestionState.pending) {
      throw const RoomFault(409, 'question_pending');
    }
    final last = _lastQuestion[member], now = _clock();
    if (last != null && now.difference(last) < const Duration(seconds: 15)) {
      throw const RoomFault(429, 'question_rate_limited');
    }
    _questions[member] = TourQuestion(_nextId++, boundedText(text, 240), QuestionState.pending, null);
    _lastQuestion[member] = now;
    onChange();
  }
  void withdraw(String member, String? token, int id) {
    _guest(member, token);
    final current = _questions[member];
    if (current?.id != id || current?.state != QuestionState.pending) {
      throw const RoomFault(409, 'question_not_current');
    }
    _questions.remove(member); onChange();
  }

  void resolveQuestion(String member, int id, {String? reply}) {
    _active();
    final current = _questions[member];
    if (!room.contains(member) || current == null || current.id != id || current.state != QuestionState.pending) {
      throw const RoomFault(409, 'question_not_current');
    }
    _questions[member] = TourQuestion(id, current.text,
      reply == null ? QuestionState.dismissed : QuestionState.answered,
      reply == null ? null : boundedText(reply, 320));
    onChange();
  }

  void setLocationAllowed(bool allowed) {
    _active();
    if (_acceptLocation != allowed) _locationEpoch++;
    _acceptLocation = allowed;
    if (!allowed) {
      for (final grant in _grants.values) { _disable(grant); }
    }
    onChange();
  }

  void _disable(_LocationGrant grant) {
    grant.enabled = false; grant.position = null; grant.renewed = null;
  }

  /// Sequence is client-generated, monotonic within membership. Revoke
  /// invalidates a delayed start or update, even if HTTP arrives out of order.
  void setConsent(String member, String? token, int sequence, bool enabled, {int? policyEpoch}) {
    _guest(member, token, connected: enabled);
    positiveId(sequence);
    final grant = _grants.putIfAbsent(member, _LocationGrant.new);
    if (sequence <= grant.sequence) throw const RoomFault(409, 'location_sequence_stale');
    if (enabled && !_acceptLocation) throw const RoomFault(403, 'location_disabled');
    if (enabled && policyEpoch != _locationEpoch) throw const RoomFault(409, 'location_policy_changed');
    grant.sequence = sequence;
    _disable(grant);
    if (enabled) { grant.enabled = true; grant.renewed = _clock(); }
    onChange();
  }

  void updatePosition(String member, String? token, int sequence,
      double latitude, double longitude, double accuracyMeters) {
    final guest = _guest(member, token, connected: true);
    expire();
    final grant = _grants[member];
    if (!_acceptLocation || grant == null || !grant.enabled || grant.sequence != sequence) {
      throw const RoomFault(410, 'location_grant_inactive');
    }
    coordinate(latitude, 90); coordinate(longitude, 180);
    if (!accuracyMeters.isFinite || accuracyMeters < 0 || accuracyMeters > 100) {
      throw const FormatException('Insufficient accuracy');
    }
    final now = _clock();
    final last = grant.position;
    if (last != null && now.difference(last.receivedAt) < const Duration(seconds: 4)) {
      throw const RoomFault(429, 'location_rate_limited');
    }
    // Approximately 11 m latitude granularity. Never publish a travel history.
    double coarse(double n) => (n * 10000).round() / 10000;
    grant.position = GuestPosition(guest.number, coarse(latitude), coarse(longitude),
      (accuracyMeters / 5).ceil() * 5.0 + 10, now);
    grant.renewed = now;
    onChange();
  }

  /// Lost audio connection revokes sharing; new explicit consent is needed.
  void disconnect(String member) {
    final grant = _grants[member];
    if (grant != null && grant.enabled) { _disable(grant); onChange(); }
  }

  void removeGuest(String member) {
    _ack.remove(member); _questions.remove(member); _lastQuestion.remove(member); _grants.remove(member);
    onChange();
  }

  void expire() {
    if (_closed) return;
    final now = _clock();
    var changed = false;
    if (_meetingUntil != null && !now.isBefore(_meetingUntil!)) {
      _meeting = null; _meetingUntil = null; changed = true;
    }
    if (_announcementUntil != null && !now.isBefore(_announcementUntil!)) {
      _announcement = null; _announcementUntil = null; _ack.clear(); changed = true;
    }
    for (final entry in _grants.entries) {
      final grant = entry.value;
      if (grant.enabled && (!room.contains(entry.key) ||
          grant.renewed == null || now.difference(grant.renewed!) >= const Duration(seconds: 20))) {
        _disable(grant); changed = true;
      }
    }
    if (changed) onChange();
  }

  void close() {
    _closed = true;
    _acceptLocation = false;
    _meeting = null; _announcement = null; _meetingUntil = null; _announcementUntil = null;
    _ack.clear(); _questions.clear(); _lastQuestion.clear(); _grants.clear();
    onChange();
  }
}
