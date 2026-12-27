import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:tour_experience_studio/pilot/pilot_evidence.dart';

void main() {
  test('evidence is initially untested, and exports no personal data or release assertion', () {
    final evidence = PilotEvidence();
    final output = jsonDecode(evidence.exportJson()) as Map<String, dynamic>;
    expect(output.keys, unorderedEquals(['schema', 'evidenceType', 'releaseReady', 'observations', 'manualMeasurements']));
    expect(output['evidenceType'], 'operator_entered_unverified');
    expect(output['releaseReady'], false);
    expect((output['observations'] as Map).values, everyElement('untested'));
    expect((output['manualMeasurements'] as Map).values, everyElement(isNull));
    for (final item in PilotCase.values) { evidence.record(item, PilotOutcome.observedPass); }
    expect(evidence.observed, PilotCase.values.length);
    expect(evidence.releaseReady, false);
    evidence.record(PilotCase.outgoingMix, PilotOutcome.observedIssue);
    expect(evidence.issues, 1);
    evidence.clear();
    expect(evidence.observed, 0);
  });

  test('only finite bounded manual measurements; blanks are missing', () {
    final evidence = PilotEvidence();
    const metric = PilotMetric.batteryDrop30minPercent;
    for (final value in ['NaN', 'Infinity', '-1', '101', 'personal data']) {
      expect(() => evidence.measure(metric, value), throwsFormatException);
    }
    evidence.measure(metric, '8.5');
    expect(evidence.value(metric), 8.5);
    evidence.measure(metric, ' ');
    expect(evidence.value(metric), isNull);
  });
}
