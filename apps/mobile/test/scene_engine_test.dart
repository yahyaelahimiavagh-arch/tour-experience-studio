import 'package:flutter_test/flutter_test.dart';
import 'package:tour_experience_studio/scenes/scene_engine.dart';

RouteScene scene(String id, {int priority = 0, bool repeatable = false}) =>
    RouteScene(id: id, assetId: 'asset-$id', latitude: 0, longitude: 0,
      enterRadiusMeters: 50, exitRadiusMeters: 80, priority: priority,
      dwellMs: 2000, cooldownMs: 5000, repeatable: repeatable);
SceneFix fix(int time, {double lat = 0, double accuracy = 5}) => SceneFix(
    latitude: lat, longitude: 0, accuracyMeters: accuracy, elapsedMs: time);
SceneEngine engine(List<RouteScene> scenes) => SceneEngine(
    routeId: 'synthetic', routeVersion: 1, scenes: scenes);

void main() {
  test('GPS is off until explicitly enabled; dwell then suggestion only', () {
    final e = engine([scene('a')]);
    expect(e.observe(fix(0), nowMs: 0), isNull);
    e.enableLocation(true, 1);
    expect(e.observe(fix(1), nowMs: 1), isNull);
    expect(e.observe(fix(1000), nowMs: 1000), isNull);
    final cue = e.observe(fix(2001), nowMs: 2001)!;
    expect(cue.origin, CueOrigin.location);
    expect(cue.scene.assetId, 'asset-a');
    expect(e.approve(cue, 2002), same(cue));
    expect(e.approve(cue, 2003), isNull);
    expect(e.observe(fix(4003), nowMs: 4003), isNull);
  });
  test('overlapping scenes use deterministic ordering without replacing prompt', () {
    final e = engine([scene('z', priority: 2), scene('b', priority: 3), scene('a', priority: 3)]);
    e.enableLocation(true, 0);
    e.observe(fix(0), nowMs: 0);
    final cue = e.observe(fix(2000), nowMs: 2000)!;
    expect(cue.scene.id, 'a');
    expect(e.observe(fix(3000), nowMs: 3000), same(cue));
    expect(e.skip(cue, 3000), isTrue);
    expect(e.observe(fix(3100), nowMs: 3100)?.scene.id, 'b');
  });
  test('poor accuracy, stale and uncertain fixes invalidate GPS prompts', () {
    final e = engine([scene('a')]);
    e.enableLocation(true, 0);
    e.observe(fix(0), nowMs: 0);
    final cue = e.observe(fix(2000), nowMs: 2000)!;
    e.observe(fix(2200, accuracy: 60), nowMs: 2200);
    expect(e.approve(cue, 2200), isNull);
    e.observe(fix(2300), nowMs: 2300);
    final next = e.observe(fix(4300), nowMs: 4300)!;
    e.tick(9301);
    expect(e.approve(next, 9301), isNull);
    e.observe(fix(9302), nowMs: 9302);
    expect(e.observe(fix(11302, lat: .0004, accuracy: 20), nowMs: 11302), isNull);
  });
  test('repeat waits for confident exit, cooldown, then new dwell', () {
    final e = engine([scene('a', repeatable: true)]);
    e.enableLocation(true, 0);
    e.observe(fix(0), nowMs: 0);
    final first = e.observe(fix(2000), nowMs: 2000)!;
    expect(e.skip(first, 2000), isTrue);
    e.observe(fix(6000), nowMs: 6000);
    expect(e.observe(fix(8000), nowMs: 8000), isNull);
    e.observe(fix(8100, lat: .0012), nowMs: 8100);
    e.observe(fix(8200), nowMs: 8200);
    expect(e.observe(fix(10200), nowMs: 10200)?.scene.id, 'a');
  });
  test('manual selection independent of GPS, old prompts cannot be approved', () {
    final e = engine([scene('a'), scene('b')]);
    final first = e.selectManually('a', 0)!;
    final second = e.selectManually('b', 1)!;
    e.enableLocation(false, 2);
    expect(e.approve(first, 2), isNull);
    expect(e.approve(second, 2), same(second));
    expect(e.selectManually('a', 3), isNotNull);
  });
  test('invalid route, duplicate fixes and long gaps cannot satisfy dwell', () {
    expect(() => engine([scene('a'), scene('a')]), throwsArgumentError);
    final e = engine([scene('a')]);
    e.enableLocation(true, 0);
    e.observe(fix(0), nowMs: 0);
    expect(e.observe(fix(0), nowMs: 2000), isNull);
    expect(e.observe(fix(10000), nowMs: 10000), isNull);
    expect(e.observe(fix(9999), nowMs: 11000), isNull);
    expect(e.observe(fix(12000), nowMs: 12000), isNotNull);
    expect(SceneEngine.distanceMeters(0, 179.999, 0, -179.999), closeTo(222.4, 1));
  });
}
