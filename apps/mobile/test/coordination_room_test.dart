import 'package:flutter_test/flutter_test.dart';
import 'package:tour_experience_studio/coordination/coordination_room.dart';
import 'package:tour_experience_studio/domain.dart';
import 'package:tour_experience_studio/session/room_authority.dart';
import 'visual_room_test.dart' show readyGuest, fault;

void main() {
  late RoomAuthority authority;
  late CoordinationRoom room;
  late DateTime now;
  late GuestCredentials a, b;
  setUp(() {
    now = DateTime.utc(2026);
    authority = RoomAuthority(clock: () => now, lease: const Duration(hours: 5));
    room = CoordinationRoom(authority, onChange: () {}, clock: () => now);
    a = readyGuest(authority); b = readyGuest(authority);
  });
  tearDown(() => room.close());

  test('meeting and notice bounded, exact acknowledgment scoped to guest, replace and expire', () {
    expect(() => room.setMeeting('Stop', '', latitude: 91, longitude: 0), throwsFormatException);
    expect(() => room.setMeeting('Stop', '', latitude: 0), throwsFormatException);
    room.setMeeting('Synthetic stop', 'Meet at the entrance', latitude: 0, longitude: 0);
    expect(room.snapshot(a.memberId, a.token).meeting?.name, 'Synthetic stop');
    expect(() => room.announce('x' * 321), throwsFormatException);
    room.announce('Synthetic announcement');
    final id = room.announcement!.id;
    expect(() => room.acknowledge(a.memberId, b.token, id), fault(401));
    room.acknowledge(a.memberId, a.token, id);
    room.acknowledge(a.memberId, a.token, id);
    expect(room.acknowledgments, 1);
    expect(room.snapshot(a.memberId, a.token).announcement!.acknowledged, true);
    expect(room.snapshot(b.memberId, b.token).announcement!.acknowledged, false);
    room.announce('New message');
    expect(room.acknowledgments, 0);
    expect(() => room.acknowledge(a.memberId, a.token, id), fault(409));
    now = now.add(const Duration(minutes: 31));
    room.expire();
    expect(room.announcement, isNull);
    expect(room.meeting, isNotNull);
    now = now.add(const Duration(hours: 3));
    room.expire();
    expect(room.meeting, isNull);
  });

  test('one private question per guest, moderate exact item, cooldown, withdraw', () {
    room.ask(a.memberId, a.token, 'Synthetic question');
    final id = room.questions.single.question.id;
    expect(room.snapshot(b.memberId, b.token).question, isNull);
    expect(() => room.ask(a.memberId, a.token, 'Duplicate'), fault(409));
    expect(() => room.withdraw(b.memberId, b.token, id), fault(409));
    expect(() => room.resolveQuestion(a.memberId, id + 1, reply: 'Wrong'), fault(409));
    room.resolveQuestion(a.memberId, id, reply: 'Private reply');
    expect(room.questions, isEmpty);
    expect(room.snapshot(a.memberId, a.token).question?.reply, 'Private reply');
    expect(room.snapshot(b.memberId, b.token).question, isNull);
    expect(() => room.ask(a.memberId, a.token, 'Too soon'), fault(429));
    now = now.add(const Duration(seconds: 15));
    room.ask(a.memberId, a.token, 'Next');
    room.withdraw(a.memberId, a.token, room.questions.single.question.id);
    expect(room.snapshot(a.memberId, a.token).question, isNull);
    expect(authority.guests.length, 2);
  });

  test('opt-in location, approximate latest only, sequence revoke and rate/expiry', () {
    expect(() => room.setConsent(a.memberId, a.token, 1, true, policyEpoch: room.locationEpoch), fault(403));
    room.setLocationAllowed(true);
    room.setConsent(a.memberId, a.token, 2, false);
    expect(() => room.setConsent(a.memberId, a.token, 1, true, policyEpoch: room.locationEpoch), fault(409));
    room.setConsent(a.memberId, a.token, 3, true, policyEpoch: room.locationEpoch);
    expect(() => room.updatePosition(a.memberId, a.token, 3, 0, 0, 101), throwsFormatException);
    room.updatePosition(a.memberId, a.token, 3, 0.123456, 0.987654, 8);
    expect(room.positions.single.latitude, 0.1235);
    expect(room.positions.single.accuracyMeters, 20);
    expect(room.snapshot(b.memberId, b.token).toJson().toString(), isNot(contains('0.1235')));
    expect(() => room.updatePosition(a.memberId, a.token, 3, 0, 0, 5), fault(429));
    now = now.add(const Duration(seconds: 5));
    room.updatePosition(a.memberId, a.token, 3, 1, 1, 5);
    expect(room.positions.single.latitude, 1);
    room.setConsent(a.memberId, a.token, 4, false);
    expect(room.positions, isEmpty);
    expect(() => room.updatePosition(a.memberId, a.token, 3, 1, 1, 5), fault(410));
    room.setConsent(a.memberId, a.token, 5, true, policyEpoch: room.locationEpoch);
    room.updatePosition(a.memberId, a.token, 5, 1, 2, 5);
    now = now.add(const Duration(seconds: 20));
    room.expire();
    expect(room.positions, isEmpty);
    expect(room.snapshot(a.memberId, a.token).sharing, false);
    expect(() => room.setConsent(a.memberId, a.token, 5, true, policyEpoch: room.locationEpoch), fault(409));
  });

  test('disconnect, director disable and leave remove current positions and consent', () {
    room.setLocationAllowed(true);
    room.setConsent(a.memberId, a.token, 1, true, policyEpoch: room.locationEpoch);
    room.updatePosition(a.memberId, a.token, 1, 0, 0, 5);
    room.disconnect(a.memberId);
    expect(room.positions, isEmpty);
    room.setConsent(a.memberId, a.token, 2, true, policyEpoch: room.locationEpoch);
    room.updatePosition(a.memberId, a.token, 2, 0, 0, 5);
    final oldEpoch = room.locationEpoch;
    room.setLocationAllowed(false);
    room.setLocationAllowed(true);
    expect(() => room.setConsent(a.memberId, a.token, 3, true, policyEpoch: oldEpoch), fault(409));
    expect(room.snapshot(a.memberId, a.token).sharing, false);
    room.setConsent(a.memberId, a.token, 3, true, policyEpoch: room.locationEpoch);
    room.ask(a.memberId, a.token, 'Synthetic');
    authority.remove(a.memberId);
    room.removeGuest(a.memberId);
    expect(room.positions, isEmpty);
    expect(room.questions, isEmpty);
    expect(() => room.snapshot(a.memberId, a.token), fault(401));
  });
}
