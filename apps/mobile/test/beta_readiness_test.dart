import 'dart:convert';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tour_experience_studio/beta/beta_readiness.dart';
import 'package:tour_experience_studio/beta/support_report.dart';
import 'package:tour_experience_studio/dev/beta_readiness_screen.dart';
import 'package:tour_experience_studio/pilot/pilot_evidence.dart';

void main() {
  test('field observations cannot approve release or package', () {
    final observations = PilotEvidence();
    for (final item in PilotCase.values) { observations.record(item, PilotOutcome.observedPass); }
    const readiness = BetaReadiness();
    expect(readiness.packageReady, false);
    expect(readiness.blockers, containsAll([
      BetaBlocker.nativeProgramMix, BetaBlocker.integratedTourRuntime,
      BetaBlocker.physicalMediaAndResourceTests, BetaBlocker.ownerPackageAuthorization,
    ]));
    expect(observations.releaseReady, false);
  });

  test('support summary exact allow-listed categories only', () {
    const report = SupportReport(area: SupportArea.localRoom, symptom: SupportSymptom.noAudio,
      frequency: SupportFrequency.reproducible);
    final data = jsonDecode(report.exportJson());
    expect(data, {
      'schema': 1, 'reportType': 'user_selected_source_pilot_issue',
      'area': 'localRoom', 'symptom': 'noAudio', 'frequency': 'reproducible', 'verified': false,
    });
  });

  testWidgets('support copy is opt-in and disabled before category selection', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: SupportReportScreen()));
    final copy = find.widgetWithText(FilledButton, 'Copy issue summary');
    await tester.scrollUntilVisible(copy, 150);
    expect(tester.widget<FilledButton>(copy).onPressed, isNull);
    expect(find.byType(TextField), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('beta readiness exposes current blocker and no release button', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: BetaReadinessScreen()));
    expect(find.text('Source-only · packaging blocked'), findsOneWidget);
    expect(find.text(BetaBlocker.nativeProgramMix.label), findsOneWidget);
    expect(find.byType(FilledButton), findsNothing);
  });
}
