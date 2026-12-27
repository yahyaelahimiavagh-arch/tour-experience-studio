import 'dart:async';
import 'dart:convert';
import 'package:tour_experience_studio/visual/still_media.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tour_experience_studio/domain.dart';
import 'package:tour_experience_studio/session/room_authority.dart';
import 'package:tour_experience_studio/visual/video_sdp_policy.dart';
import 'package:tour_experience_studio/visual/visual_room.dart';

const sendVideo = 'v=0\r\nm=video 9 UDP/TLS/RTP/SAVPF 96\r\na=sendonly\r\n';
const receiveVideo = 'v=0\r\nm=video 9 UDP/TLS/RTP/SAVPF 96\r\na=recvonly\r\n';
const sendAudio = 'v=0\r\nm=audio 9 UDP/TLS/RTP/SAVPF 111\r\na=sendonly\r\n';

class FakeVisualMedia implements VisualHostMedia {
  final Set<String> previewPeers = {};
  void Function(CameraMediaSignal)? signal;
  Completer<String>? pending;
  bool closed = false;

  @override
  Future<String> answerCamera(String sourceId, String offer, void Function(CameraMediaSignal) onSignal) async {
    previewPeers.add(sourceId);
    signal = onSignal;
    return pending == null ? receiveVideo : await pending!.future;
  }

  @override
  Future<void> removeCamera(String sourceId) async { previewPeers.remove(sourceId); }
  @override
  Future<void> close() async { closed = true; previewPeers.clear(); }
}

GuestCredentials readyGuest(RoomAuthority room) {
  final guest = room.join(room.invitation, role: 'guest');
  room.beginAnswer(guest.memberId, guest.token);
  room.completeAnswer(guest.memberId);
  room.setConnection(guest.memberId, ConnectionStatus.connected);
  return guest;
}

Matcher fault(int status) => throwsA(isA<RoomFault>().having((e) => e.status, 'status', status));

void main() {
  late RoomAuthority room;
  late VisualRoom visual;
  late FakeVisualMedia media;
  late DateTime now;

  setUp(() {
    now = DateTime.utc(2026);
    room = RoomAuthority(clock: () => now);
    media = FakeVisualMedia();
    visual = VisualRoom(room: room, media: media, clock: () => now, onChange: () {});
  });
  tearDown(() async { await visual.close(); });

  Future<CameraCredentials> readyCamera() async {
    final camera = visual.request(visual.issueInvitation());
    visual.approve(camera.sourceId);
    final answer = await visual.publish(camera.sourceId, camera.token, sendVideo);
    expect(answer, receiveVideo);
    expect(visual.camera?.state, CameraState.publishing);
    media.signal!(CameraMediaSignal.ready);
    expect(visual.camera?.state, CameraState.available);
    visual.select(camera.sourceId);
    return camera;
  }

  test('strict video-only direction policy rejects audio, data, bidirectional and duplicates', () {
    requireVideoSdp(sendVideo, sendOnly: true);
    requireVideoSdp(receiveVideo, sendOnly: false);
    expect(() => requireVideoSdp(sendVideo, sendOnly: false), throwsFormatException);
    expect(() => requireVideoSdp(sendAudio, sendOnly: true), throwsFormatException);
    expect(() => requireVideoSdp('${sendVideo}m=application 9 UDP/DTLS/SCTP webrtc-datachannel\r\n', sendOnly: true),
      throwsFormatException);
    expect(() => requireVideoSdp(sendVideo.replaceAll('sendonly', 'sendrecv'), sendOnly: true), throwsFormatException);
    expect(() => requireVideoSdp('${sendVideo}a=recvonly\r\n', sendOnly: true), throwsFormatException);
    expect(() => requireBoundedVideoSdp(sendVideo + ('x' * 25000), sendOnly: true), throwsFormatException);
  });

  test('one-time distinct camera invitation and approval required', () async {
    expect(() => visual.request(room.invitation), fault(401));
    final invitation = visual.issueInvitation();
    final credentials = visual.request(invitation);
    expect(() => visual.request(invitation), fault(401));
    expect(() => visual.status(credentials.sourceId, room.invitation), fault(401));
    await expectLater(visual.publish(credentials.sourceId, credentials.token, sendVideo), fault(409));
    expect(media.previewPeers, isEmpty);
    visual.approve(credentials.sourceId);
    await expectLater(visual.publish(credentials.sourceId, credentials.token, sendAudio), throwsFormatException);
    expect(visual.camera?.state, CameraState.approved);
    expect(() => visual.select(credentials.sourceId), fault(409));
  });

  test('selected direct jobs isolate roles, require ready voice, exact ticket and directions', () async {
    final camera = await readyCamera();
    final guest = room.join(room.invitation, role: 'guest');
    expect(() => visual.requestVideo(guest.memberId, guest.token), fault(409));
    room.beginAnswer(guest.memberId, guest.token);
    room.completeAnswer(guest.memberId);
    room.setConnection(guest.memberId, ConnectionStatus.connected);
    final sub = visual.requestVideo(guest.memberId, guest.token);
    expect(visual.guestStatus(guest.memberId, guest.token, sub.id).sdp, isNull);
    expect(visual.status(camera.sourceId, camera.token).jobs.single.offerRequired, isTrue);
    expect(() => visual.cameraOffer(camera.sourceId, guest.token, sub.id, sendVideo), fault(401));
    expect(() => visual.cameraOffer(camera.sourceId, camera.token, sub.id, sendAudio), throwsFormatException);
    visual.cameraOffer(camera.sourceId, camera.token, sub.id, sendVideo);
    expect(visual.guestStatus(guest.memberId, guest.token, sub.id).sdp, sendVideo);
    expect(() => visual.guestAnswer(guest.memberId, guest.token, sub.id, sendVideo), throwsFormatException);
    visual.guestAnswer(guest.memberId, guest.token, sub.id, receiveVideo);
    expect(visual.status(camera.sourceId, camera.token).jobs.single.answer, receiveVideo);
    expect(() => visual.guestAnswer(guest.memberId, guest.token, sub.id, receiveVideo), fault(409));
    final other = readyGuest(room);
    expect(() => visual.guestStatus(other.memberId, other.token, sub.id), fault(410));
    await visual.pauseVideo();
    expect(visual.selected, isFalse);
    expect(visual.status(camera.sourceId, camera.token).jobs, isEmpty);
    expect(() => visual.guestStatus(guest.memberId, guest.token, sub.id), fault(410));
    expect(room.guests.length, 2); // Audio room unchanged.
  });

  test('video cap, fresh ticket after selection, guest leave and voice degradation', () async {
    final camera = await readyCamera();
    final a = readyGuest(room), b = readyGuest(room), c = readyGuest(room);
    final old = visual.requestVideo(a.memberId, a.token);
    visual.requestVideo(b.memberId, b.token);
    expect(() => visual.requestVideo(c.memberId, c.token), fault(409));
    await visual.removeGuest(a.memberId);
    final fresh = visual.requestVideo(c.memberId, c.token);
    expect(fresh.id, isNot(old.id));
    expect(() => visual.cameraOffer(camera.sourceId, camera.token, old.id, sendVideo), fault(410));
    await visual.guestLeave(c.memberId, c.token, fresh.id);
    expect(visual.subscribers, 1);
    expect(room.guests.length, 3);
    room.setConnection(a.memberId, ConnectionStatus.reconnecting);
    expect(() => visual.requestVideo(a.memberId, a.token), fault(409));
  });

  test('revoked in-flight camera answer cannot revive source', () async {
    final camera = visual.request(visual.issueInvitation());
    visual.approve(camera.sourceId);
    media.pending = Completer<String>();
    final publishing = visual.publish(camera.sourceId, camera.token, sendVideo);
    final rejected = expectLater(publishing, fault(410));
    await visual.revoke(camera.sourceId);
    media.signal!(CameraMediaSignal.ready);
    media.pending!.complete(receiveVideo);
    await rejected;
    expect(visual.camera, isNull);
    expect(visual.selected, isFalse);
    expect(media.previewPeers, isEmpty);
  });

  test('independent grant expiry and camera loss remove video; room remains active', () async {
    final camera = await readyCamera();
    final guest = readyGuest(room);
    final sub = visual.requestVideo(guest.memberId, guest.token);
    visual.cameraOffer(camera.sourceId, camera.token, sub.id, sendVideo);
    visual.guestAnswer(guest.memberId, guest.token, sub.id, receiveVideo);
    now = now.add(const Duration(seconds: 29));
    visual.status(camera.sourceId, camera.token);
    room.heartbeat(guest.memberId, guest.token);
    now = now.add(const Duration(seconds: 2));
    await visual.expire();
    expect(visual.subscribers, 0); // Audio heartbeat does not extend video lease.
    expect(visual.camera?.state, CameraState.available);
    media.signal!(CameraMediaSignal.lost);
    await Future<void>.delayed(Duration.zero);
    expect(visual.camera, isNull);
    expect(room.status, SessionStatus.active);
    expect(room.guests.length, 1);
  });

  test('still download room and member throttles use clock, no stale epoch or wrong role', () {
    final image = ApprovedStill.normalized(base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGNwiigEAAHrAQzZGoeBAAAAAElFTkSuQmCC'),
      rightsConfirmed: true);
    final a = readyGuest(room), b = readyGuest(room);
    visual.selectStill(image);
    final epoch = visual.epoch;
    expect(() => visual.guestStill(a.memberId, b.token, epoch), fault(401));
    expect(visual.guestStill(a.memberId, a.token, epoch).hash, image.hash);
    expect(() => visual.guestStill(b.memberId, b.token, epoch), fault(429));
    now = now.add(const Duration(seconds: 1));
    expect(visual.guestStill(b.memberId, b.token, epoch).hash, image.hash);
    expect(() => visual.guestStill(a.memberId, a.token, epoch), fault(429));
    now = now.add(const Duration(seconds: 7));
    expect(visual.guestStill(a.memberId, a.token, epoch).hash, image.hash);
    visual.selectStill(image);
    expect(() => visual.guestStill(a.memberId, a.token, epoch), fault(410));
    expect(() => visual.guestStill(b.memberId, b.token, visual.epoch), fault(429));
  });
}
