import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:tour_experience_studio/domain.dart';
import 'package:tour_experience_studio/location/director_location_controller.dart';
import 'package:tour_experience_studio/location/location_port.dart';
import 'package:tour_experience_studio/scenes/scene_engine.dart';

class FakeClock implements SessionClock {
  int time = 1000;
  int wallOffset = 0;
  final DateTime epoch = DateTime.utc(2026);
  @override
  int get elapsedMs => time;
  @override
  DateTime get wallTime => epoch.add(Duration(milliseconds: time + wallOffset));
  void advance(int ms) { time += ms; }
}

class FakePort implements ForegroundLocationPort {
  bool service = true;
  ForegroundPermission permission = ForegroundPermission.granted;
  Completer<ForegroundPermission>? requestGate;
  int requests = 0, checks = 0, reads = 0;
  final positionEvents = StreamController<LocationReading>.broadcast(sync: true);
  final serviceEvents = StreamController<bool>.broadcast(sync: true);
  @override
  Future<bool> serviceEnabled() async => service;
  @override
  Future<ForegroundPermission> checkPermission() async { checks++; return permission; }
  @override
  Future<ForegroundPermission> requestPermission() async {
    requests++;
    final gate = requestGate;
    if (gate == null) return permission;
    return await gate.future;
  }
  @override
  Stream<LocationReading> readings() { reads++; return positionEvents.stream; }
  @override
  Stream<bool> serviceChanges() => serviceEvents.stream;
  Future<void> close() async { await positionEvents.close(); await serviceEvents.close(); }
}

SceneEngine buildEngine() => SceneEngine(routeId: 'demo', routeVersion: 1,
  scenes: [RouteScene(id: 'a', assetId: 'synthetic-a', latitude: 0,
    longitude: 0, enterRadiusMeters: 50, exitRadiusMeters: 80, dwellMs: 1000)]);

void emit(FakePort port, FakeClock clock, {int age = 0, double accuracy = 5,
  bool mocked = false}) {
  port.positionEvents.add(LocationReading(latitude: 0, longitude: 0,
    accuracyMeters: accuracy, capturedAt: clock.wallTime.subtract(Duration(milliseconds: age)),
    mocked: mocked));
}

Future<void> flush() => Future<void>.delayed(Duration.zero);

void main() {
  late FakePort port;
  late FakeClock clock;
  late DirectorLocationController controller;
  setUp(() {
    port = FakePort();
    clock = FakeClock();
    controller = DirectorLocationController(role: SessionRole.director,
      engine: buildEngine(), port: port, clock: clock);
  });
  tearDown(() async {
    controller.dispose();
    await port.close();
  });

  test('no implicit GPS; explicit opt-in; stale prompt expires and manual remains', () async {
    expect(port.checks, 0);
    expect(port.reads, 0);
    await controller.enable();
    expect(port.requests, 0);
    expect(controller.state, DirectorLocationState.waitingForFix);
    emit(port, clock);
    clock.advance(1000);
    emit(port, clock);
    final cue = controller.pending;
    expect(cue?.origin, CueOrigin.location);
    clock.advance(5001);
    controller.tick();
    expect(controller.latest, isNull);
    expect(controller.pending, isNull);
    expect(controller.approve(cue!), isNull);
    controller.disable();
    expect(controller.selectManually('a')?.origin, CueOrigin.manual);
    expect(port.positionEvents.hasListener, isFalse);
  });

  test('guest cannot read GPS, request permission or select cue', () async {
    final guest = DirectorLocationController(role: SessionRole.guest,
      engine: buildEngine(), port: port, clock: clock);
    await guest.enable();
    expect(port.checks, 0);
    expect(port.requests, 0);
    expect(port.reads, 0);
    expect(guest.selectManually('a'), isNull);
    guest.dispose();
  });

  test('denied and blocked permissions do not subscribe or repeatedly prompt', () async {
    port.permission = ForegroundPermission.denied;
    await controller.enable();
    expect(port.requests, 1);
    expect(port.reads, 0);
    expect(controller.state, DirectorLocationState.permissionDenied);
    port.permission = ForegroundPermission.blocked;
    await controller.enable();
    expect(port.requests, 1);
    expect(port.reads, 0);
    expect(controller.state, DirectorLocationState.permissionBlocked);
    expect(controller.selectManually('a'), isNotNull);
  });

  test('disable while permission pending cannot restart capture', () async {
    port.permission = ForegroundPermission.denied;
    port.requestGate = Completer<ForegroundPermission>();
    final starting = controller.enable();
    await flush();
    expect(port.requests, 1);
    controller.disable();
    await controller.enable(); // no second permission dialog while first is pending
    expect(port.requests, 1);
    port.requestGate!.complete(ForegroundPermission.granted);
    await starting;
    expect(port.reads, 0);
    expect(controller.state, DirectorLocationState.off);
  });

  test('permission result while inactive does not start location', () async {
    port.permission = ForegroundPermission.denied;
    port.requestGate = Completer<ForegroundPermission>();
    final starting = controller.enable();
    await flush();
    controller.onInactive();
    port.requestGate!.complete(ForegroundPermission.granted);
    await starting;
    expect(port.reads, 0);
    expect(controller.state, DirectorLocationState.suspended);
    controller.setForeground(true);
    expect(controller.state, DirectorLocationState.off);
  });

  test('background stops capture; resume never restarts automatically', () async {
    await controller.enable();
    emit(port, clock);
    expect(controller.latest, isNotNull);
    controller.setForeground(false);
    expect(controller.latest, isNull);
    expect(controller.selectManually('a'), isNull);
    expect(port.positionEvents.hasListener, isFalse);
    controller.setForeground(true);
    expect(controller.enabled, isFalse);
    expect(port.reads, 1);
    await controller.enable();
    expect(port.reads, 2);
  });

  test('service loss and permission revocation each clear location', () async {
    await controller.enable();
    emit(port, clock);
    port.serviceEvents.add(false);
    expect(controller.latest, isNull);
    expect(controller.state, DirectorLocationState.serviceOff);
    await controller.enable();
    port.permission = ForegroundPermission.blocked;
    clock.advance(2001);
    controller.tick();
    await flush();
    expect(controller.state, DirectorLocationState.permissionBlocked);
    expect(port.positionEvents.hasListener, isFalse);
  });

  test('bad, cached, future, mocked and reordered samples cannot qualify', () async {
    await controller.enable();
    emit(port, clock, age: 20);
    expect(controller.state, DirectorLocationState.poorQuality);
    emit(port, clock, age: -10);
    expect(controller.latest, isNull);
    emit(port, clock);
    clock.advance(1000);
    emit(port, clock, mocked: true);
    expect(controller.pending, isNull);
    emit(port, clock);
    clock.advance(1000);
    emit(port, clock, accuracy: 80);
    expect(controller.pending, isNull);
    expect(controller.latest, isNull);
    emit(port, clock);
    clock.advance(1000);
    emit(port, clock, age: 1000); // same captured timestamp
    expect(controller.pending, isNull);
    emit(port, clock);
    expect(controller.pending, isNotNull);
    clock.wallOffset = 10000;
    controller.tick();
    expect(controller.pending, isNull);
    expect(controller.latest, isNull);
    expect(controller.state, DirectorLocationState.unavailable);
  });
}
