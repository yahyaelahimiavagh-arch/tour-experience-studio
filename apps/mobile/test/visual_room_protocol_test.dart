import 'dart:io';
import 'dart:convert';
import 'package:tour_experience_studio/visual/still_media.dart';
import 'package:tour_experience_studio/visual/voice_priority.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tour_experience_studio/domain.dart';
import 'package:tour_experience_studio/session/lan_room_protocol.dart';
import 'package:tour_experience_studio/session/room_authority.dart';
import 'package:tour_experience_studio/visual/visual_room.dart';
import 'lan_room_protocol_test.dart' show FakeMedia, rawPost;
import 'visual_room_test.dart' show FakeVisualMedia, fault, sendVideo, receiveVideo;

void main() {
  test('loopback assistant grant, direct guest SDP exchange, pause and voice-first removal', () async {
    final authority = RoomAuthority();
    final audio = FakeMedia();
    final media = FakeVisualMedia();
    final server = await LanRoomServer.start(address: InternetAddress.loopbackIPv4,
      authority: authority, media: audio, visualMedia: media, onChange: () {}, allowLoopback: true);
    final guest = LanRoomClient(RoomInvite.parse(server.invite.toString(), allowLoopback: true));
    final cameraInvite = CameraInvite.parse(server.issueCameraInvitation(), allowLoopback: true);
    final assistant = CameraClient(cameraInvite);
    try {
      expect(() => CameraInvite.parse(server.invite.toString(), allowLoopback: true), throwsFormatException);
      final member = (await guest.join()).credentials;
      await guest.answer(member, 'fake-audio-answer');
      authority.setConnection(member.memberId, ConnectionStatus.connected);
      final camera = await assistant.request();
      expect((await assistant.status(camera)).state, CameraState.requested);
      expect(await rawPost(cameraInvite.endpoint, '/v1/camera/${camera.sourceId}/approve',
        camera.token, {}), HttpStatus.notFound);
      await expectLater(assistant.publish(camera, sendVideo), fault(409));
      server.visual!.approve(camera.sourceId);
      expect(await assistant.publish(camera, sendVideo), receiveVideo);
      media.signal!(CameraMediaSignal.ready);
      server.visual!.select(camera.sourceId);
      expect((await guest.status(member)).videoSelected, isTrue);
      final ticket = await guest.videoOffer(member);
      final jobs = (await assistant.status(camera)).jobs;
      expect(jobs.single.id, ticket.id);
      await assistant.offerGuest(camera, ticket.id, sendVideo);
      expect((await guest.videoStatus(member, ticket.id)).sdp, sendVideo);
      await guest.videoAnswer(member, ticket.id, receiveVideo);
      expect((await assistant.status(camera)).jobs.single.answer, receiveVideo);
      authority.setConnection(member.memberId, ConnectionStatus.reconnecting);
      await server.visual!.removeGuest(member.memberId);
      await expectLater(guest.videoStatus(member, ticket.id), fault(409));
      expect(audio.peers.length, 1);
      expect((await assistant.status(camera)).jobs, isEmpty);
      authority.setConnection(member.memberId, ConnectionStatus.connected);
      final next = await guest.videoOffer(member);
      await server.visual!.pauseVideo();
      await expectLater(guest.videoStatus(member, next.id), fault(410));
      expect((await guest.status(member)).videoSelected, isFalse);
      expect((await guest.status(member)).answered, isTrue);
      await assistant.leave(camera);
      expect(server.visual!.camera, isNull);
      expect(audio.peers.length, 1);
    } finally {
      guest.close();
      assistant.close();
      await server.close();
    }
    expect(audio.closed, isTrue);
    expect(media.closed, isTrue);
  });

  test('still selection replaces camera, scoped bounded transfer, stale epoch, voice-only latch', () async {
    final authority = RoomAuthority();
    final audio = FakeMedia();
    final media = FakeVisualMedia();
    final server = await LanRoomServer.start(address: InternetAddress.loopbackIPv4,
      authority: authority, media: audio, visualMedia: media, onChange: () {}, allowLoopback: true);
    final guest = LanRoomClient(RoomInvite.parse(server.invite.toString(), allowLoopback: true));
    final assistant = CameraClient(CameraInvite.parse(server.issueCameraInvitation(), allowLoopback: true));
    try {
      final member = (await guest.join()).credentials;
      await guest.answer(member, 'fake-audio-answer');
      authority.setConnection(member.memberId, ConnectionStatus.connected);
      final camera = await assistant.request();
      final visual = server.visual!;
      visual.approve(camera.sourceId);
      await assistant.publish(camera, sendVideo);
      media.signal!(CameraMediaSignal.ready);
      visual.select(camera.sourceId);
      final ticket = await guest.videoOffer(member);
      final image = ApprovedStill.normalized(base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGNwiigEAAHrAQzZGoeBAAAAAElFTkSuQmCC'), rightsConfirmed: true);
      visual.selectStill(image);
      final status = await guest.status(member);
      expect(status.stillSelected, isTrue);
      expect(status.videoSelected, isFalse);
      expect((await assistant.status(camera)).quality, VisualQuality.reduced);
      await expectLater(guest.videoStatus(member, ticket.id), fault(410));
      await expectLater(guest.fetchStill(member, ticket.epoch), fault(410));
      expect((await guest.fetchStill(member, status.videoEpoch)).hash, image.hash);
      await expectLater(guest.fetchStill(member, status.videoEpoch), fault(429));
      visual.select(camera.sourceId);
      expect((await guest.status(member)).videoSelected, isTrue);
      expect((await guest.status(member)).stillSelected, isFalse);
      await expectLater(guest.fetchStill(member, status.videoEpoch), fault(410));
      visual.selectStill(image);
      await visual.observeVoice([VoiceHealth.degraded]);
      await visual.observeVoice([VoiceHealth.degraded]);
      expect(visual.quality, VisualQuality.reduced);
      await visual.observeVoice([VoiceHealth.severe]);
      expect(visual.quality, VisualQuality.voiceOnly);
      expect(visual.camera, isNull);
      expect(visual.still, isNull);
      expect(media.previewPeers, isEmpty);
      await expectLater(guest.fetchStill(member, status.videoEpoch), fault(410));
      expect(() => visual.selectStill(image), fault(409));
      expect(() => server.issueCameraInvitation(), fault(409));
      expect((await guest.status(member)).answered, isTrue);
      expect(audio.peers.length, 1);
      visual.resetQuality();
      visual.selectStill(image);
      expect((await guest.status(member)).stillSelected, isTrue);
    } finally {
      guest.close(); assistant.close(); await server.close();
    }
  });
}
