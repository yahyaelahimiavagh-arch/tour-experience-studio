import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:tour_experience_studio/routes/route_manifest.dart';
import 'package:tour_experience_studio/scenes/scene_engine.dart';

PreparedStop stop(String id, {RouteSoundtrack? track}) => PreparedStop(id: id,
  title: 'Stop $id', guestNote: 'Guest-facing note', latitude: 0, longitude: 0,
  enterRadiusMeters: 30, exitRadiusMeters: 50, dwellMs: 0, soundtrack: track);
RouteSoundtrack track() => RouteSoundtrack(assetId: 'a' * 32, sha256Hex: 'b' * 64);

void main() {
  test('strict versioned manifest roundtrip with exact settings and pin', () {
    final route = RouteManifest(id: 'route-one', version: 3, title: 'Walk',
      stops: [stop('b'), stop('a', track: track())]);
    final decoded = jsonDecode(jsonEncode(route.toJson())) as Map<String, dynamic>;
    final restored = RouteManifest.fromJson(decoded);
    expect(restored.version, 3);
    expect(restored.toJson(), route.toJson());
    expect(restored.toView().stops.map((s) => s.scene.id), ['b', 'a']);
    expect(restored.toDraft().baseVersion, 3);
    expect(restored.toView().stops.first.scene.assetId, isNull);
  });

  test('invalid coordinates, IDs, checksum, duplicate, schema and stop count rejected', () {
    expect(() => PreparedStop(id: '../bad', title: 'bad', latitude: 0, longitude: 0),
      throwsFormatException);
    expect(() => PreparedStop(id: 'bad', title: 'bad', latitude: 91, longitude: 0),
      throwsFormatException);
    expect(() => RouteSoundtrack(assetId: '../bad', sha256Hex: 'b' * 64), throwsFormatException);
    expect(() => RouteManifest(id: 'r', version: 1, title: 'route', stops: []), throwsFormatException);
    expect(() => RouteManifest(id: 'r', version: 1, title: 'route',
      stops: [stop('a'), stop('a')]), throwsFormatException);
    expect(() => RouteManifest(id: 'r', version: 1, title: 'route',
      stops: List.generate(101, (i) => stop('s$i'))), throwsFormatException);
    expect(() => RouteManifest.fromJson({'schema': 2}), throwsFormatException);
  });

  test('guest context allowlist excludes soundtrack and trigger policy', () {
    final route = RouteManifest(id: 'r', version: 1, title: 'Walk',
      stops: [stop('a', track: track())]);
    final dto = route.guestContext().toJson();
    final encoded = jsonEncode(dto);
    expect(encoded, contains('Guest-facing note'));
    expect(encoded, isNot(contains('soundtrack')));
    expect(encoded, isNot(contains('sha256')));
    expect(encoded, isNot(contains('dwellMs')));
    expect(encoded, isNot(contains('rights')));
    expect(encoded, isNot(contains('a' * 32)));
  });

  test('narration-only stops display but cannot suggest a soundtrack', () {
    final route = RouteManifest(id: 'r', version: 1, title: 'Walk',
      stops: [stop('silent'), stop('cue', track: track())]);
    final engine = route.toView().createEngine();
    expect(engine.selectManually('silent', 0), isNull);
    engine.enableLocation(true, 0);
    final cue = engine.observe(const SceneFix(latitude: 0, longitude: 0,
      accuracyMeters: 5, elapsedMs: 0), nowMs: 0);
    expect(cue?.scene.id, 'cue');
    expect(route.toView().stops.length, 2);
  });
}
