import 'package:flutter_test/flutter_test.dart';
import 'package:tour_experience_studio/domain.dart';
import 'package:tour_experience_studio/session/room_authority.dart';

void main() {
  test('guest invitation grants only guest role, not director or contributor', () {
    final room = RoomAuthority();
    for (final role in ['director', 'contributor']) {
      expect(() => room.join(room.invitation, role: role),
          throwsA(isA<RoomFault>().having((fault) => fault.status, 'status', 403)));
    }
    expect(() => room.join('wrong', role: 'guest'), throwsA(isA<RoomFault>()));
    final first = room.join(room.invitation, role: 'guest');
    final second = room.join(room.invitation, role: 'guest');
    expect(first.memberId, isNot(second.memberId));
    expect(first.token, isNot(second.token));
    expect(() => room.heartbeat(first.memberId, second.token),
        throwsA(isA<RoomFault>().having((fault) => fault.status, 'status', 401)));
  });

  test('capacity, answer replay, leave, and fresh reconnect lease', () {
    final room = RoomAuthority(capacity: 1);
    final guest = room.join(room.invitation, role: 'guest');
    expect(() => room.join(room.invitation, role: 'guest'),
        throwsA(isA<RoomFault>().having((fault) => fault.status, 'status', 409)));
    room.beginAnswer(guest.memberId, guest.token);
    expect(() => room.beginAnswer(guest.memberId, guest.token), throwsA(isA<RoomFault>()));
    expect(room.completeAnswer(guest.memberId), isTrue);
    room.setConnection(guest.memberId, ConnectionStatus.connected);
    expect(room.heartbeat(guest.memberId, guest.token).connection, ConnectionStatus.connected);
    room.leave(guest.memberId, guest.token);
    expect(room.guests, isEmpty);
    final rejoin = room.join(room.invitation, role: 'guest');
    expect(rejoin.memberId, isNot(guest.memberId));
    expect(rejoin.token, isNot(guest.token));
  });

  test('heartbeat extends lease, expired and ended members cannot return', () {
    var now = DateTime.utc(2026, 1, 1);
    final room = RoomAuthority(lease: const Duration(seconds: 10), clock: () => now);
    final guest = room.join(room.invitation, role: 'guest');
    now = now.add(const Duration(seconds: 9));
    room.heartbeat(guest.memberId, guest.token);
    now = now.add(const Duration(seconds: 9));
    expect(room.expire(), isEmpty);
    now = now.add(const Duration(seconds: 1));
    expect(room.expire(), [guest.memberId]);
    expect(() => room.heartbeat(guest.memberId, guest.token), throwsA(isA<RoomFault>()));
    final another = room.join(room.invitation, role: 'guest');
    expect(room.end(), [another.memberId]);
    expect(room.status, SessionStatus.ended);
    expect(() => room.join(room.invitation, role: 'guest'), throwsA(isA<RoomFault>()));
  });
}
