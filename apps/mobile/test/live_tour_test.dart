import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:tour_experience_studio/domain.dart';
import 'package:tour_experience_studio/location/location_port.dart';
import 'package:tour_experience_studio/routes/route_manifest.dart';
import 'package:tour_experience_studio/studio/audio_assets.dart';
import 'package:tour_experience_studio/studio/studio_controller.dart';
import 'package:tour_experience_studio/tour/live_route.dart';
import 'package:tour_experience_studio/tour/live_tour_controller.dart';
import 'package:tour_experience_studio/tour/tour_program_port.dart';
import 'package:tour_experience_studio/session/lan_room_protocol.dart';
import 'package:tour_experience_studio/session/room_authority.dart';
import 'audio_assets_test.dart' show wavFixture;
import 'lan_room_protocol_test.dart' show FakeMedia, rawPost;

class NoGps implements ForegroundLocationPort {
  int calls = 0;
  @override
  Future<bool> serviceEnabled() async { calls++; return false; }
  @override
  Future<ForegroundPermission> checkPermission() async { calls++; return ForegroundPermission.denied; }
  @override
  Future<ForegroundPermission> requestPermission() async { calls++; return ForegroundPermission.denied; }
  @override
  Stream<bool> serviceChanges() { calls++; return const Stream<bool>.empty(); }
  @override
  Stream<LocationReading> readings() { calls++; return const Stream<LocationReading>.empty(); }
}

class FakeProgram implements TourProgramPort {
  @override
  bool sourceReady = true;
  int generation = 0, prepared = 0, commits = 0, cancels = 0;
  Completer<void>? gate;
  final entered = Completer<void>();
  VerifiedAudioAsset? asset;
  StudioControls? controls;
  bool failCancel = false;
  @override
  Future<void> prepare(VerifiedAudioAsset asset, int generation) async {
    this.generation = generation;
    this.asset = asset;
    prepared++;
    if (!entered.isCompleted) entered.complete();
    await gate?.future;
  }
  @override
  Future<void> commit(StudioControls controls, int generation) async {
    if (generation != this.generation) throw StateError('Stale');
    this.controls = controls;
    commits++;
  }
  @override
  Future<void> cancel(int generation) async {
    this.generation = generation;
    cancels++;
    if (failCancel) throw StateError('Native stop failed');
  }
}

void main() {
  late Directory temp;
  late AuthorizedAudioStore audio;
  late RouteManifest route;
  late AudioAsset asset;
  late NoGps gps;
  setUp(() async {
    temp = await Directory.systemTemp.createTemp('tes-live-tour-');
    audio = AuthorizedAudioStore(temp);
    final bytes = wavFixture();
    asset = await audio.importWavStream(source: () => Stream.value(bytes),
      declaredLength: bytes.length, title: 'Synthetic cue', rights: AssetRights.original,
      rightsReference: 'Private synthetic fixture ref', rightsConfirmed: true);
    route = RouteManifest(id: 'tour', version: 1, title: 'Sample tour', stops: [
      PreparedStop(id: 'arrival', title: 'Arrival', guestNote: 'Meet at the planned stop',
        latitude: 0, longitude: 0, soundtrack: RouteSoundtrack.fromAsset(asset)),
      PreparedStop(id: 'second', title: 'Narration', latitude: .001, longitude: .001),
    ]);
    gps = NoGps();
  });
  tearDown(() async { await temp.delete(recursive: true); });

  LiveTourController controller(TourProgramPort port, {void Function()? failClosed}) =>
    LiveTourController(publisher: LiveRoutePublisher(route), audio: audio,
      locationPort: gps, clock: MonotonicSessionClock(), program: port,
      onChange: () {}, failClosed: failClosed ?? () {});

  test('static route opt-in and exact schema exclude asset identity, hash, rights and trigger data', () {
    final publisher = LiveRoutePublisher(route);
    expect(publisher.snapshot, isNull);
    publisher.markCurrent('arrival');
    publisher.setShared(true);
    final snapshot = publisher.snapshot!;
    final text = jsonEncode(snapshot.toJson());
    expect(text, isNot(contains(asset.id)));
    expect(text, isNot(contains(asset.sha256Hex)));
    expect(text, isNot(contains(asset.rightsReference)));
    expect(text, isNot(contains('enterM')));
    expect(LiveRouteSnapshot.fromJson(jsonDecode(text)).currentStopId, 'arrival');
    expect(snapshot.toGuestView().stops.every((s) => s.scene.assetId == null), true);
    final invalid = {...snapshot.toJson(), 'currentStopId': 'unknown'};
    expect(() => LiveRouteSnapshot.fromJson(invalid), throwsFormatException);
    expect(() => LiveRouteSnapshot.fromJson({...snapshot.toJson(), 'extra': 'private'}), throwsFormatException);
    publisher.setShared(false);
    expect(publisher.snapshot, isNull);
    publisher.close();
    expect(() => publisher.setShared(true), throwsStateError);
  });

  test('oversized optional itinerary is refused without enabling sharing', () {
    final many = RouteManifest(id: 'large', version: 1, title: 'Large', stops: [
      for (var i = 0; i < 100; i++) PreparedStop(id: 's$i', title: 'Stop $i',
        guestNote: 'a' * 500, latitude: 0, longitude: 0),
    ]);
    final publisher = LiveRoutePublisher(many);
    expect(() => publisher.setShared(true), throwsFormatException);
    expect(publisher.snapshot, isNull);
  });

  test('actual loopback authorized LAN status shares itinerary only after answer and connected state', () async {
    final media = FakeMedia(), authority = RoomAuthority();
    final publisher = LiveRoutePublisher(route)..setShared(true);
    final server = await LanRoomServer.start(address: InternetAddress.loopbackIPv4,
      authority: authority, media: media, onChange: () {}, allowLoopback: true, liveRoute: publisher);
    final client = LanRoomClient(RoomInvite.parse(server.invite.toString(), allowLoopback: true));
    try {
      final guest = await client.join();
      expect((await client.status(guest.credentials)).liveRoute, isNull);
      await client.answer(guest.credentials, 'synthetic answer');
      expect((await client.status(guest.credentials)).liveRoute, isNull);
      authority.setConnection(guest.credentials.memberId, ConnectionStatus.connected);
      final initial = (await client.status(guest.credentials)).liveRoute!;
      expect(initial.context.title, route.title);
      expect(initial.currentStopId, isNull);
      publisher.markCurrent('arrival');
      expect((await client.status(guest.credentials)).liveRoute?.currentStopId, 'arrival');
      final forged = GuestCredentials(sessionId: guest.credentials.sessionId,
        memberId: guest.credentials.memberId, token: '0' * 32);
      await expectLater(client.status(forged), throwsA(isA<RoomFault>().having((f) => f.status, 'status', 401)));
      expect(await rawPost(server.invite.endpoint, '/v1/members/${guest.credentials.memberId}/route',
        guest.credentials.token, {'currentStopId': 'second'}), HttpStatus.notFound);
      publisher.setShared(false);
      final status = await client.status(guest.credentials);
      expect(status.liveRoute, isNull);
      expect(status.connection, ConnectionStatus.connected);
      publisher.setShared(true);
      authority.setConnection(guest.credentials.memberId, ConnectionStatus.reconnecting);
      expect((await client.status(guest.credentials)).liveRoute, isNull);
    } finally { client.close(); await server.close(); }
    expect(publisher.snapshot, isNull);
  });

  test('microphone-only source never consumes cue or silently starts GPS', () async {
    final tour = controller(const UnboundTourProgramPort());
    try {
      final cue = tour.location.selectManually('arrival')!;
      expect(await tour.approve(cue), TourCueResult.unavailable);
      expect(tour.location.pending, same(cue));
      expect(tour.acceptedStop, isNull);
      expect(gps.calls, 0);
      tour.markCurrent('second');
      tour.shareRoute(true);
      expect(tour.publisher.snapshot?.currentStopId, 'second');
      tour.foreground(false);
      expect(tour.publisher.snapshot, isNull);
      tour.foreground(true);
      expect(tour.publisher.shared, false);
    } finally { await tour.close(); }
  });

  test('exact verified cue commits with staged settings through injected program contract', () async {
    final port = FakeProgram();
    final integrated = controller(port);
    try {
      integrated.configure(StudioControls(duckGain: .18, crossfadeMs: 1500));
      final cue = integrated.location.selectManually('arrival')!;
      expect(await integrated.approve(cue), TourCueResult.accepted);
      expect(port.prepared, 1);
      expect(port.commits, 1);
      expect(port.asset?.metadata.sha256Hex, asset.sha256Hex);
      expect(port.controls?.duckGain, .18);
      expect(port.controls?.crossfadeMs, 1500);
      expect(integrated.publisher.currentStopId, 'arrival');
      expect(await integrated.approve(cue), TourCueResult.expired);
      await integrated.silence();
      expect(integrated.acceptedStop, isNull);
      expect(port.cancels, 1);
      final next = integrated.location.selectManually('arrival')!;
      expect(await integrated.approve(next), TourCueResult.muted);
    } finally { await integrated.close(); }
  });

  test('asset withdrawal during preparation never commits', () async {
    final port = FakeProgram()..gate = Completer<void>();
    final tour = controller(port);
    try {
      final cue = tour.location.selectManually('arrival')!;
      final operation = tour.approve(cue);
      await port.entered.future;
      await audio.remove(asset.id);
      port.gate!.complete();
      expect(await operation, TourCueResult.failed);
      expect(port.commits, 0);
      expect(port.cancels, 1);
    } finally { await tour.close(); }
  });

  test('replaced exact suggestion cannot commit a prepared asset', () async {
    final port = FakeProgram()..gate = Completer<void>();
    final tour = controller(port);
    try {
      final cue = tour.location.selectManually('arrival')!;
      final operation = tour.approve(cue);
      await port.entered.future;
      final replaced = tour.location.selectManually('arrival')!;
      expect(replaced, isNot(same(cue)));
      port.gate!.complete();
      expect(await operation, TourCueResult.expired);
      expect(port.commits, 0);
      expect(tour.location.pending, same(replaced));
      expect(port.cancels, 1);
    } finally { await tour.close(); }
  });

  test('stop during async preparation cannot revive music or mark a stop', () async {
    final port = FakeProgram()..gate = Completer<void>();
    final tour = controller(port);
    final cue = tour.location.selectManually('arrival')!;
    final operation = tour.approve(cue);
    await port.entered.future;
    await tour.close();
    port.gate!.complete();
    expect(await operation, TourCueResult.expired);
    expect(port.commits, 0);
    expect(tour.acceptedStop, isNull);
    expect(tour.publisher.snapshot, isNull);
  });

  test('failed cancellation locks optional program and calls fail-closed room action', () async {
    final port = FakeProgram()..failCancel = true;
    var stops = 0;
    final tour = controller(port, failClosed: () => stops++);
    await tour.silence();
    expect(stops, 1);
    expect(tour.sourceReady, false);
    await tour.close();
  });
}
