import 'dart:io';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tour_experience_studio/dev/integrated_tour_screen.dart';
import 'package:tour_experience_studio/dev/room_session_screen.dart';
import 'package:tour_experience_studio/domain.dart';
import 'package:tour_experience_studio/routes/route_cue_preflight.dart';
import 'package:tour_experience_studio/routes/route_manifest.dart';
import 'package:tour_experience_studio/studio/audio_assets.dart';
import 'audio_assets_test.dart' show wavFixture;

class CountingAudioStore extends AuthorizedAudioStore {
  CountingAudioStore(super.root);
  int checks = 0;
  @override
  Future<VerifiedAudioAsset> verify(String id) async {
    checks++;
    return super.verify(id);
  }
}

PreparedStop stop(String id, {RouteSoundtrack? ref}) => PreparedStop(
  id: id, title: id, latitude: 0, longitude: 0, soundtrack: ref);

void main() {
  testWidgets('integrated entry routes each role to its own passive controls', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: IntegratedTourScreen()));
    expect(find.text('Guide studio'), findsOneWidget);
    expect(find.text('Listen to tour'), findsOneWidget);
    expect(find.text('Assistant camera'), findsOneWidget);
    expect(find.byType(RoomSessionScreen), findsNothing);
    await tester.tap(find.text('Guide studio'));
    await tester.pumpAndSettle();
    expect(tester.widget<RoomSessionScreen>(find.byType(RoomSessionScreen)).role, SessionRole.director);
    expect(find.text('Choose saved route'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Start guide microphone'), 100,
      scrollable: find.byType(Scrollable).first);
    expect(find.text('Start guide microphone'), findsOneWidget);
    expect(find.text('Join as guest'), findsNothing);
    expect(find.text('Request camera access'), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Listen to tour'));
    await tester.pumpAndSettle();
    expect(tester.widget<RoomSessionScreen>(find.byType(RoomSessionScreen)).role, SessionRole.guest);
    expect(find.text('Join as guest'), findsOneWidget);
    expect(find.text('Choose saved route'), findsNothing);
    expect(find.text('Start guide microphone'), findsNothing);
    expect(find.text('Request camera access'), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Assistant camera'));
    await tester.pumpAndSettle();
    expect(tester.widget<RoomSessionScreen>(find.byType(RoomSessionScreen)).role, SessionRole.contributor);
    expect(find.text('Request camera access'), findsOneWidget);
    expect(find.text('Join as guest'), findsNothing);
    expect(find.text('Start guide microphone'), findsNothing);
    expect(find.text('Choose saved route'), findsNothing);
    expect(find.text('Experimental Android PCM program'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('guide entry does not request media or route access before action', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: RoomSessionScreen(
      role: SessionRole.director, enableTour: true, enableVisual: true, enableCoordination: true)));
    expect(find.text('No route selected · narration-only room'), findsOneWidget);
    expect(find.text('Find local Wi-Fi address'), findsOneWidget);
    expect(find.text('Invite guests'), findsNothing);
    expect(find.text('Live audio studio'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  test('preflight verifies duplicate asset once, distinguishes wrong hash and narration', () async {
    final root = await Directory.systemTemp.createTemp('tes-route-check-');
    try {
      final store = CountingAudioStore(root);
      final bytes = wavFixture();
      final asset = await store.importWavStream(source: () => Stream.value(bytes),
        declaredLength: bytes.length, title: 'Synthetic fixture',
        rights: AssetRights.original, rightsReference: 'Test fixture', rightsConfirmed: true);
      final ref = RouteSoundtrack.fromAsset(asset);
      final wrong = RouteSoundtrack(assetId: asset.id, sha256Hex: '0' * 64);
      final route = RouteManifest(id: 'test-route', version: 1, title: 'Synthetic test', stops: [
        stop('first', ref: ref), stop('second', ref: ref), stop('third', ref: wrong), stop('fourth'),
      ]);
      final report = await inspectRouteAudio(route, store);
      expect(store.checks, 1);
      expect(report.verifiedStops, 2);
      expect(report.unavailableStops, 1);
      expect(report.narrationStops, 1);
      expect(report.configuredStops, 3);
      expect(report.appliesTo(route), true);
      expect(report.appliesTo(RouteManifest(id: route.id, version: 2, title: route.title, stops: route.stops)), false);
      await store.remove(asset.id);
      final withdrawn = await inspectRouteAudio(route, store);
      expect(withdrawn.verifiedStops, 0);
      expect(withdrawn.unavailableStops, 3);
    } finally { await root.delete(recursive: true); }
  });

  test('cancelled inspection does not access local audio', () async {
    final root = await Directory.systemTemp.createTemp('tes-route-cancel-');
    try {
      final store = CountingAudioStore(root);
      final route = RouteManifest(id: 'test-route', version: 1, title: 'Synthetic test', stops: [
        stop('first', ref: RouteSoundtrack(assetId: 'a' * 32, sha256Hex: 'b' * 64)),
      ]);
      await expectLater(inspectRouteAudio(route, store, stillAllowed: () => false), throwsStateError);
      expect(store.checks, 0);
    } finally { await root.delete(recursive: true); }
  });

  testWidgets('preflight view never implies music available on RTP or device proved', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: RoutePreflightPanel(
      report: RouteAudioPreflight(routeId: 'test-route', routeVersion: 1,
        narrationStops: 1, verifiedStops: 2, unavailableStops: 1),
      programMode: false,
    ))));
    expect(find.textContaining('2 / 3 soundtrack references verified locally'), findsOneWidget);
    expect(find.textContaining('soundtrack references unavailable'), findsOneWidget);
    expect(find.text('Microphone-only mode cannot send soundtrack audio.'), findsOneWidget);
  });
}
