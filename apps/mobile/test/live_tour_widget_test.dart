// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tour_experience_studio/dev/live_tour_panel.dart';
import 'package:tour_experience_studio/routes/route_manifest.dart';
import 'package:tour_experience_studio/tour/live_route.dart';

void main() {
  testWidgets('guest route pin is read-only and current stop is displayed', (tester) async {
    final publisher = LiveRoutePublisher(RouteManifest(id: 'r', version: 1, title: 'Synthetic route',
      stops: [
        PreparedStop(id: 'first', title: 'First stop', latitude: 0, longitude: 0),
        PreparedStop(id: 'second', title: 'Second stop', latitude: .001, longitude: .001,
          guestNote: 'Sample meeting note'),
      ]));
    publisher.markCurrent('second');
    publisher.setShared(true);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: ListView(children: [
      GuestLiveRoutePanel(snapshot: publisher.snapshot!),
    ]))));
    expect(find.text('Synthetic route'), findsOneWidget);
    expect(find.textContaining('Current stop (guide selected)'), findsOneWidget);
    final pin = find.byKey(const ValueKey('route-pin-first'));
    expect(tester.widget<InkWell>(pin).onTap, isNull);
    expect(tester.takeException(), isNull);
  });
}
