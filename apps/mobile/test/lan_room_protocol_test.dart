import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tour_experience_studio/domain.dart';
import 'package:tour_experience_studio/program/pcm_wire.dart';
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

class FakeBrowserPcm extends FakeMedia implements BrowserPcmSource {
  final listening = Completer<void>();
  late final frames = StreamController<Uint8List>.broadcast(
    onListen: () { if (!listening.isCompleted) listening.complete(); });
  @override
  Stream<Uint8List> get browserPcmFrames => frames.stream;
  @override
  Future<void> close() async {
    await frames.close();
    await super.close();
  }
}

Future<int> rawPost(Uri endpoint, String path, String? token, Map<String, dynamic> data) async {
  final http = HttpClient();
  try {
    final request = await http.postUrl(endpoint.replace(path: path));
    if (token != null) request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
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

  test('browser assets are local, token-free and restricted to voice rooms', () async {
    final server = await LanRoomServer.start(address: InternetAddress.loopbackIPv4,
      authority: RoomAuthority(), media: FakeMedia(), onChange: () {}, allowLoopback: true);
    final pcm = await LanRoomServer.start(address: InternetAddress.loopbackIPv4,
      authority: RoomAuthority(), media: FakeMedia(), onChange: () {}, allowLoopback: true,
      audioMode: RoomAudioMode.pcmProgram);
    final http = HttpClient();
    try {
      for (final path in ['/', '/room', '/room.css', '/room.js']) {
        final req = await http.getUrl(server.invite.endpoint.replace(path: path));
        final res = await req.close();
        expect(res.statusCode, 200);
        expect(res.headers.value('cache-control'), 'no-store');
        expect(res.headers.value('content-security-policy'), contains("connect-src 'self'"));
        expect(res.headers.value('permissions-policy'), contains('microphone=()'));
        expect(res.headers.value('referrer-policy'), 'no-referrer');
        final body = await utf8.decoder.bind(res).join();
        expect(body, isNot(contains(server.invite.token)));
        if (path == '/' || path == '/room') {
          expect(res.headers.contentType?.mimeType, 'text/html');
          expect(body, contains('/room.js'));
        }
      }
      final badHost = await http.getUrl(server.invite.endpoint.replace(path: '/room'));
      badHost.headers.set('host', 'foreign.invalid:${server.invite.endpoint.port}');
      final badHostResponse = await badHost.close();
      expect(badHostResponse.statusCode, 403);
      await badHostResponse.drain<void>();
      final badOrigin = await http.postUrl(server.invite.endpoint.replace(path: '/v1/join'));
      badOrigin.headers.set('origin', 'http://foreign.invalid');
      final badOriginResponse = await badOrigin.close();
      expect(badOriginResponse.statusCode, 403);
      await badOriginResponse.drain<void>();
      expect(server.authority.guests, isEmpty);
      final pcmRequest = await http.getUrl(pcm.invite.endpoint.replace(path: '/room'));
      final pcmResponse = await pcmRequest.close();
      expect(pcmResponse.statusCode, 409);
      await pcmResponse.drain<void>();
    } finally {
      http.close(force: true);
      await server.close();
      await pcm.close();
    }
  });

  test('browser PIN only works at join, is rate limited, and keeps full QR valid', () async {
    final authority = RoomAuthority();
    final media = FakeMedia();
    final server = await LanRoomServer.start(address: InternetAddress.loopbackIPv4,
      authority: authority, media: media, onChange: () {}, allowLoopback: true);
    final body = {'version': 1, 'role': 'guest', 'browser': true};
    final wrong = server.browserPin == '000000' ? '111111' : '000000';
    try {
      expect(server.browserPin.length, 6);
      expect(await rawPost(server.invite.endpoint, '/v1/join', server.browserPin,
          {'version': 1, 'role': 'guest'}), 401);
      expect(await rawPost(server.invite.endpoint, '/v1/join', server.browserPin, body), 200);
      expect(authority.guests.length, 1);
      for (var i = 0; i < 10; i++) {
        expect(await rawPost(server.invite.endpoint, '/v1/join', wrong, body), 401);
      }
      expect(await rawPost(server.invite.endpoint, '/v1/join', wrong, body), 429);
      expect(await rawPost(server.invite.endpoint, '/v1/join', server.invite.token, body), 200);
      expect(authority.guests.length, 2);
    } finally {
      await server.close();
    }
  });

  test('mDNS alternates retain original candidates and never rewrite public IPs', () {
    const candidate = 'a=candidate:1 1 udp 123 abcd.local 50000 typ host';
    final sdp = 'v=0\r\n$candidate\r\na=end-of-candidates\r\n';
    final changed = addLanMdnsAlternates(sdp, '192.168.43.2');
    expect(changed, contains(candidate));
    expect(changed, contains('a=candidate:1 1 udp 123 192.168.43.2 50000 typ host'));
    expect(addLanMdnsAlternates(changed, '192.168.43.2'), changed);
    expect(addLanMdnsAlternates(sdp, '8.8.8.8'), sdp);
  });

  test('PIN-free join is opt-in, direct browser-only, capacity and member tokens enforced', () async {
    final locked = await LanRoomServer.start(address: InternetAddress.loopbackIPv4,
      authority: RoomAuthority(capacity: 1), media: FakeBrowserPcm(), onChange: () {},
      allowLoopback: true, audioMode: RoomAudioMode.pcmProgram);
    final open = await LanRoomServer.start(address: InternetAddress.loopbackIPv4,
      authority: RoomAuthority(capacity: 1), media: FakeBrowserPcm(), onChange: () {},
      allowLoopback: true, audioMode: RoomAudioMode.pcmProgram, allowOpenBrowserJoin: true);
    final http = HttpClient();
    final body = {'version': 1, 'role': 'guest', 'browser': true, 'audioMode': 'pcmProgram'};
    try {
      expect(await rawPost(locked.invite.endpoint, '/v1/join', null, body), 401);
      expect(await rawPost(open.invite.endpoint, '/v1/join', null, {...body, 'browser': false}), 401);
      expect(await rawPost(open.invite.endpoint, '/v1/join', null, {...body, 'role': 'director'}), 403);
      expect(await rawPost(open.invite.endpoint, '/v1/join', 'invalid', body), 401);
      final scriptRequest = await http.getUrl(open.invite.endpoint.replace(path: '/room.js'));
      final script = await utf8.decoder.bind(await scriptRequest.close()).join();
      expect(script, contains('const openJoin=true;'));
      expect(script, isNot(contains(open.invite.token)));

      final request = await http.postUrl(open.invite.endpoint.replace(path: '/v1/join'));
      request.headers.contentType = ContentType.json;
      request.write(jsonEncode(body));
      final response = await request.close();
      expect(response.statusCode, 200);
      final joined = jsonDecode(await utf8.decoder.bind(response).join()) as Map<String, dynamic>;
      final id = joined['memberId'] as String, token = joined['memberToken'] as String;
      expect(await rawPost(open.invite.endpoint, '/v1/join', null, body), 409);
      final denied = await http.getUrl(open.invite.endpoint.replace(path: '/v1/members/$id/audio'));
      final deniedResponse = await denied.close();
      expect(deniedResponse.statusCode, 401);
      await deniedResponse.drain<void>();
      expect(await rawPost(open.invite.endpoint, '/v1/members/$id/leave', token, {}), 200);
      expect(open.authority.guests, isEmpty);
    } finally {
      http.close(force: true);
      await open.close();
      await locked.close();
    }
  });

  test('direct browser joins PCM room without creating ICE peer; HTTP audio is authenticated', () async {
    final media = FakeBrowserPcm();
    final server = await LanRoomServer.start(address: InternetAddress.loopbackIPv4,
      authority: RoomAuthority(), media: media, onChange: () {}, allowLoopback: true,
      audioMode: RoomAudioMode.pcmProgram);
    final http = HttpClient();
    try {
      final request = await http.postUrl(server.invite.endpoint.replace(path: '/v1/join'));
      request.headers.set('authorization', 'Bearer ${server.browserPin}');
      request.headers.contentType = ContentType.json;
      request.write(jsonEncode({'version': 1, 'role': 'guest', 'browser': true, 'audioMode': 'pcmProgram'}));
      final response = await request.close();
      expect(response.statusCode, 200);
      final joined = jsonDecode(await utf8.decoder.bind(response).join()) as Map<String, dynamic>;
      expect(joined['transport'], 'httpPcm');
      expect(media.peers, isEmpty);
      final id = joined['memberId'] as String, token = joined['memberToken'] as String;
      final path = '/v1/members/$id/audio';
      final rejected = await http.getUrl(server.invite.endpoint.replace(path: path));
      rejected.headers.set('authorization', 'Bearer ${server.invite.token}');
      final denied = await rejected.close();
      expect(denied.statusCode, 401);
      await denied.drain<void>();
      final open = await http.getUrl(server.invite.endpoint.replace(path: path));
      open.headers.set('authorization', 'Bearer $token');
      final stream = await open.close().timeout(const Duration(seconds: 3));
      expect(stream.statusCode, 200);
      final received = BytesBuilder();
      final enough = Completer<void>();
      final oldDone = Completer<void>();
      final sub = stream.listen((data) {
        received.add(data);
        if (received.length >= 4 + 8 * pcmPacketBytes && !enough.isCompleted) enough.complete();
      }, onDone: oldDone.complete);
      await media.listening.future.timeout(const Duration(seconds: 3));
      // A burst must retain the entire sequence, not discard blocks while
      // the previous TCP flush is outstanding.
      for (var i = 0; i < 8; i++) {
        media.frames.add(PcmPacket(92 + i, Uint8List(pcmBytes)).encode());
      }
      await enough.future.timeout(const Duration(seconds: 3));
      final bytes = received.takeBytes();
      expect(bytes.sublist(0, 4), [0x54, 0x45, 0x53, 0x50]);
      expect(bytes.length, 4 + 8 * pcmPacketBytes);
      for (var i = 0; i < 8; i++) {
        expect(PcmPacket.decode(Uint8List.sublistView(bytes,
          4 + i * pcmPacketBytes, 4 + (i + 1) * pcmPacketBytes)).sequence, 92 + i);
      }
      expect(server.authority.guests.single.connection, ConnectionStatus.connected);

      // An authenticated reconnect replaces an outstanding transport without
      // allocating a fresh member. Old cleanup must not retire the new stream.
      final reopened = await http.getUrl(server.invite.endpoint.replace(path: path));
      reopened.headers.set('authorization', 'Bearer $token');
      final replacement = await reopened.close().timeout(const Duration(seconds: 3));
      expect(replacement.statusCode, 200);
      final newBytes = BytesBuilder();
      final next = Completer<void>();
      final newSub = replacement.listen((data) {
        newBytes.add(data);
        if (newBytes.length >= 4 + pcmPacketBytes && !next.isCompleted) next.complete();
      });
      await oldDone.future.timeout(const Duration(seconds: 3));
      // Wait for the local server to finish installing the replacement.
      for (var i = 0; i < 50 && server.authority.guests.single.connection != ConnectionStatus.connected; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(server.authority.guests.single.id, id);
      expect(server.authority.guests.single.connection, ConnectionStatus.connected);
      media.frames.add(PcmPacket(100, Uint8List(pcmBytes)).encode());
      await next.future.timeout(const Duration(seconds: 3));
      final fresh = newBytes.takeBytes();
      expect(fresh.sublist(0, 4), [0x54, 0x45, 0x53, 0x50]);
      expect(PcmPacket.decode(Uint8List.sublistView(fresh, 4)).sequence, 100);
      expect(await rawPost(server.invite.endpoint, '/v1/members/$id/leave', token, {}), 200);
      await sub.cancel();
      await newSub.cancel();
      expect(server.authority.guests, isEmpty);

      final afterLeave = await http.getUrl(server.invite.endpoint.replace(path: path));
      afterLeave.headers.set('authorization', 'Bearer $token');
      final retired = await afterLeave.close();
      expect(retired.statusCode, 401);
      await retired.drain<void>();
    } finally {
      http.close(force: true);
      await server.close();
    }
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
