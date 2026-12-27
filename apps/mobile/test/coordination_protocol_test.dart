import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:tour_experience_studio/domain.dart';
import 'package:tour_experience_studio/session/lan_room_protocol.dart';
import 'package:tour_experience_studio/session/room_authority.dart';
import 'lan_room_protocol_test.dart' show FakeMedia, rawPost;
import 'visual_room_test.dart' show fault;

void main() {
  test('coordination real loopback routes, private questions/location, exact consent and no guest admin', () async {
    final authority = RoomAuthority(), media = FakeMedia();
    final server = await LanRoomServer.start(address: InternetAddress.loopbackIPv4,
      authority: authority, media: media, onChange: () {}, allowLoopback: true, enableCoordination: true);
    final invite = RoomInvite.parse(server.invite.toString(), allowLoopback: true);
    final client = LanRoomClient(invite);
    try {
      final a = (await client.join()).credentials, b = (await client.join()).credentials;
      final room = server.coordination!;
      expect((await client.status(a)).coordination, isNull);
      await expectLater(client.ask(a, 'Not answered'), fault(409));
      for (final member in [a, b]) {
        await client.answer(member, 'synthetic-answer');
        authority.setConnection(member.memberId, ConnectionStatus.connected);
      }
      room.setMeeting('Synthetic stop', 'Meet here', latitude: 0, longitude: 0);
      room.announce('Synthetic notice');
      final notice = (await client.status(a)).coordination!.announcement!;
      await client.acknowledge(a, notice.id);
      expect((await client.status(a)).coordination!.announcement!.acknowledged, true);
      expect((await client.status(b)).coordination!.announcement!.acknowledged, false);
      expect(await rawPost(invite.endpoint, '/v1/coordination/${a.memberId}/announce', a.token, {'text': 'Unauthorized'}), 404);
      expect(await rawPost(invite.endpoint, '/v1/coordination/${a.memberId}/consent', b.token, {'sequence': 1, 'enabled': true}), 401);
      await client.ask(a, 'Synthetic question');
      final own = (await client.status(a)).coordination!.question!;
      expect((await client.status(b)).coordination!.question, isNull);
      room.resolveQuestion(a.memberId, own.id, reply: 'Private response');
      expect((await client.status(a)).coordination!.question!.reply, 'Private response');
      await expectLater(client.locationConsent(a, 1, true), fault(403));
      room.setLocationAllowed(true);
      await client.locationConsent(a, 2, true, policyEpoch: (await client.status(a)).coordination!.locationEpoch);
      await client.sharePosition(a, 2, 0.123456, 0.98765, 5);
      expect(room.positions.single.latitude, .1235);
      final other = (await client.status(b)).coordination!;
      expect(other.toJson().toString(), isNot(contains('0.1235')));
      await client.locationConsent(a, 3, false);
      await expectLater(client.sharePosition(a, 2, 0, 0, 5), fault(410));
      expect(room.positions, isEmpty);
      expect(media.peers.length, 2);
      await client.leave(a);
      expect(media.peers.length, 1);
    } finally { client.close(); await server.close(); }
  });
}
