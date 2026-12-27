import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:tour_experience_studio/domain.dart';
import 'package:tour_experience_studio/online/online_authority.dart';
import 'package:tour_experience_studio/online/online_contract.dart';
import 'package:tour_experience_studio/online/online_session.dart';
import 'package:tour_experience_studio/online/online_signaling.dart';
import 'package:tour_experience_studio/session/lan_room_protocol.dart' show RoomHostMedia;
import 'online_authority_test.dart' show fixtureSdp, onlineFault;

class FakeOnlineHost implements RoomHostMedia {
  final Set<String> peers = {};
  bool closed = false, muted = false;
  @override
  Future<String> offer(String memberId, void Function(ConnectionStatus) onConnection) async {
    peers.add(memberId);
    onConnection(ConnectionStatus.connecting);
    return fixtureSdp(true);
  }
  @override
  Future<void> accept(String memberId, String answer) async {
    if (!peers.contains(memberId)) throw StateError('Unknown peer');
  }
  @override
  Future<void> remove(String memberId) async { peers.remove(memberId); }
  @override
  Future<void> close() async { closed = true; peers.clear(); }
}
class FakeOnlineGuest implements OnlineGuestMedia {
  bool listening = false, closed = false;
  @override
  Future<String> answer(String offer, void Function() onLost) async => fixtureSdp(false);
  @override
  void setListening(bool enabled) { listening = enabled; }
  @override
  Future<void> close() async { closed = true; listening = false; }
}

Future<void> waitUntil(bool Function() condition) async {
  for (var i = 0; i < 200; i++) {
    if (condition()) return;
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  throw StateError('Timed out waiting for signaling state');
}

void main() {
  test('real loopback messaging drives fake audio adapters, mute, revoke and new membership', () async {
    final provision = onlineSecret(), authority = OnlineAuthority(provisioningToken: provision);
    final server = await OnlineSignalingServer.start(address: InternetAddress.loopbackIPv4, port: 0,
      authority: authority, allowLoopbackTest: true);
    final origin = Uri.parse('http://127.0.0.1:${server.port}');
    final directorClient = OnlineSignalingClient(origin, allowLoopbackTest: true);
    final guestClient = OnlineSignalingClient(origin, allowLoopbackTest: true);
    final hostMedia = FakeOnlineHost(), guestMedia = FakeOnlineGuest();
    OnlineDirectorSession? director;
    OnlineGuestSession? guest;
    try {
      final directorCred = await directorClient.create(provision);
      final invite = OnlineInvitation.parse(OnlineInvitation(origin, directorCred.roomId, directorCred.invitation).shareLink(),
        allowLoopbackTest: true);
      final guestCred = await guestClient.join(invite);
      final d = director = OnlineDirectorSession(directorClient, directorCred, hostMedia,
        onChange: () {}, setMediaMuted: (value) => hostMedia.muted = value);
      final g = guest = OnlineGuestSession(guestClient, guestCred, guestMedia, onChange: () {});
      await expectLater(directorClient.directorStatus(OnlineDirectorCredentials(directorCred.roomId, guestCred.token, invite.token)), onlineFault(401));
      await d.start(autoPoll: false);
      await waitUntil(() => authority.guestStatus(guestCred.roomId, guestCred.memberId, guestCred.token).stage == OnlineStage.offered);
      await g.start(autoPoll: false);
      await waitUntil(() => authority.guestStatus(guestCred.roomId, guestCred.memberId, guestCred.token).stage == OnlineStage.answered);
      await d.tick();
      await waitUntil(() => authority.guestStatus(guestCred.roomId, guestCred.memberId, guestCred.token).stage == OnlineStage.active);
      await g.tick();
      expect(g.active, true);
      expect(guestMedia.listening, true);
      await d.changeMute(true);
      await g.tick();
      expect(hostMedia.muted, true);
      expect(guestMedia.listening, false);
      await d.changeMute(false);
      await g.tick();
      expect(guestMedia.listening, true);
      await d.drop(guestCred.memberId);
      await g.tick();
      expect(g.closed, true);
      expect(guestMedia.closed, true);
      final secondClient = OnlineSignalingClient(origin, allowLoopbackTest: true);
      try {
        final second = await secondClient.join(invite);
        expect(second.memberId, isNot(guestCred.memberId));
        await secondClient.leave(second);
      } finally { secondClient.close(); }
      expect(hostMedia.peers, isEmpty);
    } finally {
      await director?.close(); await guest?.close();
      directorClient.close(); guestClient.close(); await server.close();
    }
  });

  test('TLS mandatory by default, explicit test loopback only, and redirect is not followed', () async {
    final authority = OnlineAuthority(provisioningToken: onlineSecret());
    await expectLater(OnlineSignalingServer.start(address: InternetAddress.loopbackIPv4, port: 0,
      authority: authority), throwsArgumentError);
    await expectLater(OnlineSignalingServer.start(address: InternetAddress.anyIPv4, port: 0,
      authority: authority, allowLoopbackTest: true), throwsArgumentError);
    final target = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    var followed = false;
    target.listen((request) async { followed = true; await request.response.close(); });
    final source = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    source.listen((request) async {
      await request.drain<void>();
      request.response.statusCode = 302;
      request.response.headers.set(HttpHeaders.locationHeader, 'http://127.0.0.1:${target.port}/');
      await request.response.close();
    });
    final client = OnlineSignalingClient(Uri.parse('http://127.0.0.1:${source.port}'), allowLoopbackTest: true);
    try {
      await expectLater(client.create(onlineSecret()), onlineFault(302));
      expect(followed, false);
    } finally { client.close(); await source.close(force: true); await target.close(force: true); }
  });

  test('ephemeral loopback HTTPS accepts trusted fixture and default client rejects untrusted certificate', () async {
    final dir = await Directory.systemTemp.createTemp('tes-tls-test-');
    OnlineSignalingServer? server;
    OnlineSignalingClient? client;
    HttpClient? trusted;
    try {
      final cert = '${dir.path}/cert.pem', key = '${dir.path}/key.pem';
      final generated = await Process.run('openssl', ['req', '-x509', '-newkey', 'rsa:2048', '-nodes',
        '-days', '1', '-subj', '/CN=localhost', '-addext', 'subjectAltName=IP:127.0.0.1', '-keyout', key, '-out', cert]);
      expect(generated.exitCode, 0);
      final tls = SecurityContext()..useCertificateChain(cert)..usePrivateKey(key);
      final provision = onlineSecret();
      server = await OnlineSignalingServer.start(address: InternetAddress.loopbackIPv4, port: 0,
        authority: OnlineAuthority(provisioningToken: provision), tls: tls);
      final origin = Uri.parse('https://127.0.0.1:${server.port}');
      client = OnlineSignalingClient(origin);
      await expectLater(client.create(provision), throwsA(isA<HandshakeException>()));
      final context = SecurityContext(withTrustedRoots: false)..setTrustedCertificates(cert);
      trusted = HttpClient(context: context);
      final request = await trusted.postUrl(origin.replace(path: '/v1/online/rooms'));
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $provision');
      request.headers.contentType = ContentType.json;
      request.write(jsonEncode({'version': onlineProtocol}));
      final response = await request.close();
      expect(response.statusCode, 200);
      final body = onlineObject(jsonDecode(await utf8.decoder.bind(response).join()));
      expect(isOnlineSecret(body['roomId'] as String), true);
    } finally {
      client?.close(); trusted?.close(force: true); await server?.close(); await dir.delete(recursive: true);
    }
  });
}
