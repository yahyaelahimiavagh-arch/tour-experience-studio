import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:tour_experience_studio/coordination/guest_location_share.dart';
import 'package:tour_experience_studio/coordination/coordination_models.dart';
import 'package:tour_experience_studio/location/location_port.dart';
import 'director_location_test.dart' show FakePort, FakeClock, flush;

void main() {
  late FakePort port;
  late FakeClock clock;
  late GuestLocationShare share;
  late List<(int, bool)> consents;
  late List<(int, double, double, double)> positions;
  setUp(() {
    port = FakePort(); clock = FakeClock();
    consents = []; positions = [];
    share = GuestLocationShare(port: port, clock: clock, onChange: () {},
      consent: (seq, enabled, policyEpoch) async { consents.add((seq, enabled)); },
      sendPosition: (seq, lat, lon, accuracy) async { positions.add((seq, lat, lon, accuracy)); });
  });
  tearDown(() async { await share.close(); await port.close(); });
  void emit({bool mocked = false, int age = 0}) => port.positionEvents.add(LocationReading(
    latitude: .123456, longitude: .987654, accuracyMeters: 5,
    capturedAt: clock.wallTime.subtract(Duration(milliseconds: age)), mocked: mocked));

  test('no implicit capture, explicit sharing filters sample and rounds before send, stop revokes', () async {
    expect(port.reads, 0); expect(consents, isEmpty);
    await share.start(policyEpoch: 1);
    expect(consents, [(1, true)]);
    expect(share.state, GuestShareState.waiting);
    emit(mocked: true); await share.tick(); expect(positions, isEmpty);
    emit(age: 13000); await share.tick(); expect(positions, isEmpty);
    emit(); await share.tick();
    expect(positions.single, (1, .1235, .9877, 5.0));
    expect(share.state, GuestShareState.sharing);
    await share.tick(); expect(positions.length, 1);
    await share.stop();
    expect(consents.last, (2, false));
    expect(port.positionEvents.hasListener, false);
    expect(share.active, false);
  });

  test('permission result after background cannot start grant or read location', () async {
    port.permission = ForegroundPermission.denied;
    port.requestGate = Completer<ForegroundPermission>();
    final starting = share.start(policyEpoch: 1);
    await flush();
    expect(port.requests, 1);
    share.setForeground(false);
    port.requestGate!.complete(ForegroundPermission.granted);
    await starting;
    expect(consents, isEmpty); expect(port.reads, 0);
    share.setForeground(true);
    expect(share.active, false);
  });

  test('in-flight consent stop sends newer revoke and cannot revive local stream', () async {
    await share.close();
    final gate = Completer<void>();
    share = GuestLocationShare(port: port, clock: clock, onChange: () {},
      consent: (seq, enabled, policyEpoch) async {
        consents.add((seq, enabled)); if (enabled) await gate.future;
      }, sendPosition: (seq, lat, lon, accuracy) async {});
    final starting = share.start(policyEpoch: 1);
    await flush();
    expect(consents, [(1, true)]);
    await share.stop();
    expect(consents.last, (2, false));
    gate.complete();
    await starting;
    expect(port.reads, 0); expect(share.active, false);
  });

  test('director revocation or lost status requires explicit new consent', () async {
    await share.start(policyEpoch: 1);
    share.reconcile(const CoordinationSnapshot(locationAllowed: true, sharing: false, sequence: 0));
    expect(share.active, true); // A pre-grant response cannot cancel the newer grant.
    share.reconcile(const CoordinationSnapshot(locationAllowed: false, sharing: false, sequence: 1));
    await flush();
    expect(share.active, false);
    expect(consents.last, (2, false));
    expect(port.positionEvents.hasListener, false);
  });
}
