// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tour_experience_studio/dev/scene_route_screen.dart';
import 'package:tour_experience_studio/location/location_port.dart';
import 'package:tour_experience_studio/scenes/route_view.dart';
import 'package:tour_experience_studio/scenes/scene_engine.dart';

RouteStop stop(String name, double lat, double lon) => RouteStop(title: name,
  scene: RouteScene(id: name, assetId: 'asset-$name', latitude: lat, longitude: lon,
    enterRadiusMeters: 30, exitRadiusMeters: 60));
RouteView route(List<RouteStop> stops) =>
    RouteView(id: 'test', version: 2, title: 'Test route', stops: stops);

class NoLocationPort implements ForegroundLocationPort {
  int calls = 0;
  @override
  Future<bool> serviceEnabled() async { calls++; return false; }
  @override
  Future<ForegroundPermission> checkPermission() async {
    calls++; return ForegroundPermission.denied;
  }
  @override
  Future<ForegroundPermission> requestPermission() async {
    calls++; return ForegroundPermission.denied;
  }
  @override
  Stream<LocationReading> readings() { calls++; return const Stream<LocationReading>.empty(); }
  @override
  Stream<bool> serviceChanges() { calls++; return const Stream<bool>.empty(); }
}

void main() {
  test('local projection is north-up and handles dateline; outside fix omitted', () {
    final model = route([stop('a', 0, 179.9999), stop('b', .001, -179.9999)]);
    final projection = SchematicProjection.fromRoute(model)!;
    expect(projection.points[1].x, closeTo(22.24, .1));
    expect(projection.points[1].y, closeTo(111.19, .1));
    expect(projection.project(const SceneFix(latitude: 1, longitude: 0,
      accuracyMeters: 1, elapsedMs: 0)), isNull);
    expect(model.createEngine().routeVersion, 2);
    expect(projection.project(const SceneFix(latitude: 0, longitude: 179.9999,
      accuracyMeters: 1, elapsedMs: 0)), isNotNull);
  });

  test('empty, polar and long routes use list fallback', () {
    expect(SchematicProjection.fromRoute(route([])), isNull);
    expect(SchematicProjection.fromRoute(route([stop('a', 89, 0)])), isNull);
    expect(SchematicProjection.fromRoute(route([stop('a', 0, 0), stop('b', 1, 0)])), isNull);
    expect(() => route([stop('a', 0, 0), stop('a', 0, 0)]), throwsArgumentError);
  });

  testWidgets('route preview selects and approves manually without starting GPS', (tester) async {
    final port = NoLocationPort();
    await tester.pumpWidget(MaterialApp(home: SceneRouteScreen(
      port: port, route: route([stop('One', 0, 0), stop('Two', .001, 0)]))));
    expect(find.text('Location off'), findsOneWidget);
    expect(find.text('Offline route diagram · Straight lines, not walking directions.'), findsOneWidget);
    final pin = find.byKey(const ValueKey('route-pin-One'));
    expect(pin, findsOneWidget);
    await tester.ensureVisible(pin);
    await tester.pumpAndSettle();
    await tester.tap(pin);
    await tester.pumpAndSettle();
    expect(find.text('Manual selection'), findsOneWidget);
    final approve = find.widgetWithText(FilledButton, 'Approve cue');
    await tester.ensureVisible(approve);
    await tester.pumpAndSettle();
    await tester.tap(approve);
    await tester.pumpAndSettle();
    expect(find.text('Cue approved · playback unavailable.'), findsOneWidget);
    expect(port.calls, 0);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
