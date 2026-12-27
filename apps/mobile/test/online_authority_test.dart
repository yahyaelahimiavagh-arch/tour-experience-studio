import 'package:flutter_test/flutter_test.dart';
import 'package:tour_experience_studio/online/online_authority.dart';
import 'package:tour_experience_studio/online/online_contract.dart';

String fixtureSdp(bool sendOnly) => 'v=0\r\nm=audio 9 UDP/TLS/RTP/SAVPF 111\r\na=fingerprint:sha-256 ${'AB:' * 31}AB\r\na=${sendOnly ? 'sendonly' : 'recvonly'}\r\n';
Matcher onlineFault(int code) => throwsA(isA<OnlineFault>().having((f) => f.status, 'status', code));

void main() {
  test('HTTPS-only online invitations, separate loopback tests and explicit ICE config', () {
    final token = onlineSecret(), id = onlineSecret();
    final origin = onlineOrigin('https://example.invalid:8443');
    final invite = OnlineInvitation(origin, id, token);
    expect(OnlineInvitation.parse(invite.shareLink()).roomId, id);
    expect(() => OnlineInvitation.parse('http://example.invalid/join/$id#$token'), throwsFormatException);
    expect(() => onlineOrigin('https://user:pw@example.invalid'), throwsFormatException);
    expect(() => onlineOrigin('https://example.invalid?token=x'), throwsFormatException);
    expect(() => onlineOrigin('http://127.0.0.1:8000'), throwsFormatException);
    expect(onlineOrigin('http://127.0.0.1:8000', allowLoopbackTest: true).scheme, 'http');
    expect(() => onlineOrigin('http://192.168.1.1:8000', allowLoopbackTest: true), throwsFormatException);
    expect(OnlineIceConfig().rtcConfiguration()['iceServers'], isEmpty);
    expect(() => OnlineIceConfig(turn: 'turn:example.invalid'), throwsFormatException);
    expect(() => OnlineIceConfig(stun: 'https://example.invalid'), throwsFormatException);
    expect(() => OnlineIceConfig(stun: 'stun:example.invalid:99999'), throwsFormatException);
    expect(OnlineIceConfig(stun: 'stun:example.invalid:3478',
      turn: 'turns:example.invalid:5349?transport=tcp', username: 'synthetic', credential: 'fixture')
      .rtcConfiguration()['iceServers'], hasLength(2));
  });

  test('single explicit secure audio; rejects video, duplicate, unsafe direction, DTLS downgrade', () {
    final offer = fixtureSdp(true), answer = fixtureSdp(false);
    expect(requireOnlineAudioSdp(offer, sendOnly: true), offer);
    expect(requireOnlineAudioSdp(answer, sendOnly: false), answer);
    expect(() => requireOnlineAudioSdp(offer, sendOnly: false), throwsFormatException);
    expect(() => requireOnlineAudioSdp(offer + 'm=video 0 UDP/TLS/RTP/SAVPF 96\r\n', sendOnly: true), throwsFormatException);
    expect(() => requireOnlineAudioSdp(offer.replaceAll('UDP/TLS/RTP/SAVPF', 'RTP/AVP'), sendOnly: true), throwsFormatException);
    expect(() => requireOnlineAudioSdp(offer.replaceAll('sha-256', 'sha-1'), sendOnly: true), throwsFormatException);
    expect(() => requireOnlineAudioSdp(offer + 'a=recvonly\r\n', sendOnly: true), throwsFormatException);
    expect(() => requireOnlineAudioSdp(offer + ('x' * 8000), sendOnly: true), throwsFormatException);
  });

  test('bounded 4-room/20-member synthetic load and role/membership isolation', () {
    final provision = onlineSecret(), directory = OnlineAuthority(provisioningToken: provision);
    expect(() => directory.create(onlineSecret()), onlineFault(401));
    final rooms = List.generate(4, (_) => directory.create(provision));
    expect(() => directory.create(provision), onlineFault(409));
    for (final room in rooms) {
      final guests = List.generate(5, (_) => directory.join(room.roomId, room.invitation));
      expect(() => directory.join(room.roomId, room.invitation), onlineFault(409));
      for (final guest in guests) {
        expect(() => directory.directorStatus(room.roomId, guest.token), onlineFault(401));
        expect(() => directory.answer(room.roomId, guest.memberId, guest.token, fixtureSdp(false)), onlineFault(409));
        directory.offer(room.roomId, room.token, guest.memberId, fixtureSdp(true));
        expect(directory.guestStatus(room.roomId, guest.memberId, guest.token).offer, fixtureSdp(true));
        directory.answer(room.roomId, guest.memberId, guest.token, fixtureSdp(false));
        expect(() => directory.answer(room.roomId, guest.memberId, guest.token, fixtureSdp(false)), onlineFault(409));
        directory.activate(room.roomId, room.token, guest.memberId);
        expect(directory.guestStatus(room.roomId, guest.memberId, guest.token).stage, OnlineStage.active);
      }
      expect(directory.directorStatus(room.roomId, room.token).length, 5);
      expect(() => directory.guestStatus(room.roomId, guests.first.memberId, guests.last.token), onlineFault(401));
      directory.remove(room.roomId, room.token, guests.first.memberId);
      final replacement = directory.join(room.roomId, room.invitation);
      expect(replacement.memberId, isNot(guests.first.memberId));
      expect(() => directory.guestStatus(room.roomId, guests.first.memberId, guests.first.token), onlineFault(401));
    }
    expect(directory.rooms, 4);
    expect(() => directory.directorStatus(rooms.first.roomId, rooms.last.token), onlineFault(401));
    directory.close(); expect(directory.rooms, 0);
  });

  test('invite lock/rotation, director and guest leases and negotiation expiry', () {
    var now = DateTime.utc(2026);
    final provision = onlineSecret(), directory = OnlineAuthority(provisioningToken: provision, clock: () => now);
    final room = directory.create(provision);
    final guest = directory.join(room.roomId, room.invitation);
    directory.lockInvitation(room.roomId, room.token);
    expect(() => directory.join(room.roomId, room.invitation), onlineFault(401));
    final invite = directory.rotateInvitation(room.roomId, room.token);
    expect(() => directory.join(room.roomId, room.invitation), onlineFault(401));
    final second = directory.join(room.roomId, invite);
    for (var i = 0; i < 2; i++) {
      now = now.add(const Duration(seconds: 40));
      directory.directorStatus(room.roomId, room.token);
      directory.guestStatus(room.roomId, guest.memberId, guest.token);
    }
    expect(() => directory.guestStatus(room.roomId, second.memberId, second.token), onlineFault(401));
    now = now.add(const Duration(seconds: 11));
    expect(() => directory.guestStatus(room.roomId, guest.memberId, guest.token), onlineFault(401));
    now = now.add(const Duration(seconds: 35));
    expect(() => directory.directorStatus(room.roomId, room.token), onlineFault(410));
  });
}
