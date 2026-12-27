// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tour_experience_studio/dev/pilot_workspace_screen.dart';

void main() {
  testWidgets('workspace does not auto-start a session and evidence defaults to untested', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: PilotWorkspaceScreen()));
    expect(find.text('Controlled field trial'), findsOneWidget);
    expect(find.text('Local voice, visual & group room'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Field evidence'), 200);
    await tester.tap(find.text('Field evidence'));
    await tester.pumpAndSettle();
    expect(find.text('Untested'), findsWidgets);
    expect(tester.takeException(), isNull);
  });
}
