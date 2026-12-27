// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tour_experience_studio/dev/route_preparation_screen.dart';
import 'package:tour_experience_studio/dev/route_stop_editor.dart';
import 'package:tour_experience_studio/routes/route_manifest.dart';

void main() {
  testWidgets('edit a narration-only stop without GPS or audio selection', (tester) async {
    PreparedStop? result;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Builder(
      builder: (context) => TextButton(onPressed: () async {
        result = await showDialog<PreparedStop>(context: context,
          builder: (_) => const RouteStopEditor(assets: []));
      }, child: const Text('Edit')),
    ))));
    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();
    for (final entry in {'Title': 'Museum stop', 'Latitude': '41.0', 'Longitude': '28.0'}.entries) {
      final field = find.byKey(ValueKey('stop-field-${entry.key}'));
      await tester.ensureVisible(field);
      await tester.pumpAndSettle();
      await tester.enterText(field, entry.value);
      await tester.pumpAndSettle();
    }
    await tester.tap(find.widgetWithText(FilledButton, 'Save stop'));
    await tester.pumpAndSettle();
    expect(result?.title, 'Museum stop');
    expect(result?.latitude, 41);
    expect(result?.soundtrack, isNull);
  });

  testWidgets('guest itinerary shows ordered notes, not director asset references', (tester) async {
    final route = RouteManifest(id: 'r', version: 2, title: 'Sample route',
      stops: [PreparedStop(id: 'stop', title: 'Story', guestNote: 'Meet the guide',
        latitude: 0, longitude: 0, soundtrack: RouteSoundtrack(assetId: 'a' * 32,
          sha256Hex: 'b' * 64))]);
    await tester.pumpWidget(MaterialApp(home: GuestRoutePreview(route: route.guestContext())));
    expect(find.text('Story'), findsOneWidget);
    expect(find.text('Meet the guide'), findsOneWidget);
    expect(find.text('a' * 32), findsNothing);
    expect(find.text('b' * 64), findsNothing);
  });
}
