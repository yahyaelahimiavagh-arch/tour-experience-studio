import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tour_experience_studio/domain.dart';
import 'package:tour_experience_studio/session/lan_room_protocol.dart';
import 'package:tour_experience_studio/session/room_authority.dart';

class FakeMedia implements RoomHostMedia {
  final Set<String> peers = {};
  final Set<String> accepted = {};
  bool closed = false;

  @override
  Future<String> offer(String memberId, void Function(ConnectionStatus) onConnection) async {
    peers.add(memberId);
    onConnection(ConnectionStatus.connecting);
    return 'synthetic-offer-for-$memberId';
  }

  @override
  Future<void> accept(String memberId, String answer) async {
    if (!peers.contains(memberId)) throw StateError('missing peer');
    accepted.add(memberId);
  }

  @override
  Future<void> remove(String memberId) async {
    peers.remove(memberId);
    accepted.remove(memberId);
  }

  @override
  Future<void> close() async {
    peers.clear();
    accepted.clear();
    closed = true;
  }
}

Future<int> rawPost(Uri endpoint, String path, String token, Map<String, dynamic> data) async {
  final http = HttpClient();
  try {
    final request = await http.postUrl(endpoint.replace(path: path));
    request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
    request.headers.contentType = ContentType.json;
    request.write(jsonEncode(data));
    final response = await request.close();
    await response.drain<void>();
    return response.statusCode;
  } finally {
    http.close(force: true);
  }
}

void main() {
  test('room invitation is private IPv4 and token is in QR fragment', () {
    const token = '0123456789abcdef0123456789abcdef';
    expect(() => RoomInvite.parse('http://8.8.8.8:8080/room#$token'), throwsFormatException);
    expect(() => RoomInvite.parse('http://192.168.1.4:8080/room?token=$token'), throwsFormatException);
    final invite = RoomInvite.parse('http://192.168.1.4:8080/room#$token');
    expect(invite.endpoint.fragment, isEmpty);
    expect(invite.toString(), 'http://192.168.1.4:8080/room#$token');
  });

  test('multi-guest independent authorization, duplicate answer, leave and rejoin', () async {
    final media = FakeMedia();
    final authority = RoomAuthority(capacity: 2);
    final server = await LanRoomServer.start(address: InternetAddress.loopbackIPv4,
      authority: authority, media: media, onChange: () {}, allowLoopback: true);
    final invite = RoomInvite.parse(server.invite.toString(), allowLoopback: true);
    final one = LanRoomClient(invite);
    final two = LanRoomClient(invite);
    try {
      final first = await one.join();
      final second = await two.join();
      expect(media.peers.length, 2);
      expect(first.credentials.token, isNot(second.credentials.token));
      await expectLater(one.join(), throwsA(isA<RoomFault>().having((e) => e.status, 'status', 409)));
      await one.answer(first.credentials, 'synthetic-answer');
      await expectLater(one.answer(first.credentials, 'duplicate'),
          throwsA(isA<RoomFault>().having((e) => e.status, 'status', 409)));
      final forged = GuestCredentials(sessionId: first.credentials.sessionId,
        memberId: first.credentials.memberId, token: second.credentials.token);
      await expectLater(two.status(forged),
          throwsA(isA<RoomFault>().having((e) => e.status, 'status', 401)));
      authority.setMuted(true);
      final status = await one.status(first.credentials);
      expect(status.answered, isTrue);
      expect(status.hostMuted, isTrue);
      expect(status.guestCount, 2);
      await one.leave(first.credentials);
      expect(media.peers.length, 1);
      final rejoin = await one.join();
      expect(rejoin.credentials.memberId, isNot(first.credentials.memberId));
      expect(media.peers.length, 2);
      expect(await rawPost(invite.endpoint, '/v1/join', invite.token,
          {'version': 1, 'role': 'director'}), HttpStatus.forbidden);
      expect(await rawPost(invite.endpoint, '/v1/join', '00000000000000000000000000000000',
          {'version': 1, 'role': 'guest'}), HttpStatus.unauthorized);
    } finally {
      one.close();
      two.close();
      await server.close();
    }
    expect(media.closed, isTrue);
    expect(authority.guests, isEmpty);
  });
}
