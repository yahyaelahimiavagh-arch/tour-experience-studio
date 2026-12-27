import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:tour_experience_studio/routes/demo_route.dart';
import 'package:tour_experience_studio/routes/local_route_store.dart';
import 'package:tour_experience_studio/routes/route_cue_preflight.dart';
import 'package:tour_experience_studio/routes/route_manifest.dart';
import 'package:tour_experience_studio/routes/route_workspace.dart';
import 'package:tour_experience_studio/studio/audio_assets.dart';
import 'audio_assets_test.dart' show wavFixture;

void main() {
  late Directory temp;
  late RouteWorkspace workspace;
  setUp(() async {
    temp = await Directory.systemTemp.createTemp('tes-route-');
    workspace = RouteWorkspace(temp);
  });
  tearDown(() async { await temp.delete(recursive: true); });

  Future<AudioAsset> fixture() async {
    final bytes = wavFixture();
    return workspace.audio.importWavStream(source: () => Stream.value(bytes),
      declaredLength: bytes.length, title: 'Synthetic silence', rights: AssetRights.original,
      rightsReference: 'Test-only silence generated in code', rightsConfirmed: true);
  }

  PreparedStop stop(AudioAsset asset) => PreparedStop(id: 'stop', title: 'Test stop',
    latitude: 0, longitude: 0, soundtrack: RouteSoundtrack.fromAsset(asset));

  test('offline revisions survive reopening and preserve old version and order', () async {
    final draft = syntheticDemoDraft();
    final first = await workspace.routes.save(draft);
    final second = await workspace.routes.save(RouteDraft(id: first.id, baseVersion: first.version,
      title: 'Edited tour', stops: first.stops.reversed));
    final reopened = RouteWorkspace(temp);
    expect((await reopened.routes.catalog()).single.manifest?.title, 'Edited tour');
    expect(await reopened.routes.versions(first.id), [2, 1]);
    expect((await reopened.routes.load(first.id, 1)).toJson(), first.toJson());
    expect(second.stops.first.id, 'finish');
    await expectLater(reopened.routes.save(draft), throwsA(isA<RouteRevisionConflict>()));
    expect(await reopened.routes.versions(first.id), [2, 1]);
  });

  test('same writer rejects overlapping writes and stale base', () async {
    final draft = syntheticDemoDraft();
    final first = workspace.routes.save(draft);
    await expectLater(workspace.routes.save(draft), throwsA(isA<RouteRevisionConflict>()));
    expect((await first).version, 1);
    await expectLater(workspace.routes.save(draft), throwsA(isA<RouteRevisionConflict>()));
  });

  test('damaged latest version reported explicitly, no fallback or overwrite', () async {
    final first = await workspace.routes.save(syntheticDemoDraft());
    final latest = await workspace.routes.save(first.toDraft());
    final file = File('${workspace.routesRoot.path}/${first.id}.v000002.json');
    await file.writeAsString('{"schema":99}');
    final catalog = await workspace.routes.catalog();
    expect(catalog.single.damaged, isTrue);
    expect(catalog.single.version, 2);
    await expectLater(workspace.routes.save(latest.toDraft()), throwsFormatException);
    expect((await workspace.routes.load(first.id, 1)).title, first.title);
    await expectLater(workspace.routes.load('../escape', 1), throwsFormatException);
  });

  test('soundtrack pinned and reverified, tampered or missing files block save and cue', () async {
    final asset = await fixture();
    final draft = RouteDraft(id: 'route-one', baseVersion: 0, title: 'Test walk', stops: [stop(asset)]);
    final route = await workspace.routes.save(draft);
    final cue = route.toView().createEngine().selectManually('stop', 1)!;
    final verified = await verifyCandidateCue(route: route, suggestion: cue, audio: workspace.audio);
    expect(verified.metadata.sha256Hex, asset.sha256Hex);
    final second = await workspace.routes.save(route.toDraft());
    await expectLater(verifyCandidateCue(route: second, suggestion: cue, audio: workspace.audio), throwsFormatException);
    final data = await verified.file.readAsBytes();
    data[44] = 1;
    await verified.file.writeAsBytes(data);
    await expectLater(workspace.routes.save(second.toDraft()), throwsA(isA<RouteAssetUnavailable>()));
    await expectLater(verifyCandidateCue(route: route, suggestion: cue, audio: workspace.audio), throwsFormatException);
    expect(await workspace.routes.versions(route.id), [2, 1]);
    await workspace.audio.remove(asset.id);
    await expectLater(workspace.routes.verifyAssets(route), throwsA(isA<RouteAssetUnavailable>()));
  });

  test('stream import does not read without confirmation and rejects changed length', () async {
    var calls = 0;
    final bytes = wavFixture();
    Future<AudioAsset> run(bool confirm, int length) => workspace.audio.importWavStream(
      source: () { calls++; return Stream.value(bytes); }, declaredLength: length,
      title: 'Test', rights: AssetRights.original, rightsReference: 'Fixture', rightsConfirmed: confirm);
    await expectLater(run(false, bytes.length), throwsStateError);
    expect(calls, 0);
    await expectLater(run(true, bytes.length + 1), throwsFormatException);
    expect(await workspace.audio.list(), isEmpty);
    final asset = await run(true, bytes.length);
    expect(asset.byteLength, bytes.length);
  });

  test('manifest identity mismatch and oversized cache rejected', () async {
    final route = await workspace.routes.save(syntheticDemoDraft());
    final file = File('${workspace.routesRoot.path}/${route.id}.v000001.json');
    await file.writeAsString(jsonEncode({...route.toJson(), 'version': 9}));
    await expectLater(workspace.routes.load(route.id, 1), throwsFormatException);
    await file.writeAsBytes(List<int>.filled(maxRouteBytes + 1, 0));
    await expectLater(workspace.routes.load(route.id, 1), throwsFormatException);
  });
}
