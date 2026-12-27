import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:tour_experience_studio/media/lan_signaling.dart';

void main() {
  test('only explicitly supported private IPs may be used', () {
    expect(isLanIpv4(InternetAddress('192.168.1.8')), isTrue);
    expect(isLanIpv4(InternetAddress('172.31.0.1')), isTrue);
    expect(isLanIpv4(InternetAddress('8.8.8.8')), isFalse);
    expect(isLanIpv4(InternetAddress('0.0.0.0')), isFalse);
    expect(isLanIpv4(InternetAddress.loopbackIPv4), isFalse);
    expect(isLanIpv4(InternetAddress.loopbackIPv4, allowLoopback: true), isTrue);
  });

  test('invite rejects external hosts and malformed tokens', () {
    const token = '0123456789abcdef0123456789abcdef';
    expect(
      () => LanInvite.parse('http://8.8.8.8:1234/session#$token'),
      throwsFormatException,
    );
    expect(
      () => LanInvite.parse('http://192.168.1.3:1234/session#short'),
      throwsFormatException,
    );
    expect(
      LanInvite.parse('http://192.168.1.3:1234/session#$token').token,
      token,
    );
  });

  test('loopback exchanges one offer and answer; duplicate rejected', () async {
    String? received;
    final host = await LanSignalHost.start(
      bindAddress: InternetAddress.loopbackIPv4,
      offer: 'synthetic-offer',
      acceptAnswer: (sdp) async {
        received = sdp;
      },
      allowLoopback: true,
    );
    final guest = LanSignalGuest(
      LanInvite.parse(host.invite.toString(), allowLoopback: true),
    );
    try {
      expect(await guest.offer(), 'synthetic-offer');
      await guest.submitAnswer('synthetic-answer');
      expect(received, 'synthetic-answer');
      await expectLater(guest.submitAnswer('duplicate'), throwsA(isA<HttpException>()));
    } finally {
      guest.close();
      await host.close();
    }
  });

  test('wrong authorization cannot request an offer', () async {
    final host = await LanSignalHost.start(
      bindAddress: InternetAddress.loopbackIPv4,
      offer: 'synthetic-offer',
      acceptAnswer: (_) async {},
      allowLoopback: true,
    );
    final client = HttpClient();
    try {
      final request = await client.getUrl(host.invite.endpoint.replace(path: '/offer'));
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer wrong');
      final response = await request.close();
      expect(response.statusCode, HttpStatus.unauthorized);
      await response.drain<void>();
    } finally {
      client.close(force: true);
      await host.close();
    }
  });
}
