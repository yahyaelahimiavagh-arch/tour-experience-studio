import 'dart:convert';

enum PilotCase {
  preflight, offlineVoice, muteAndRejoin, voiceAndVisual, consentAndRevoke,
  questionAndNotice, routeCue, onlineVoice, outgoingMix, backgroundStop,
  permissionDenial, pcmTwoListeners, pcmRecovery, routeSharePrivacy, selectedStill, audioRouting,
}
enum PilotOutcome { untested, observedPass, observedIssue }

enum PilotMetric {
  voiceLatencyP95Ms, visualLagP95Ms, peakMemoryMiB, batteryDrop30minPercent,
}
extension PilotMetricInfo on PilotMetric {
  String get label => switch (this) {
    PilotMetric.voiceLatencyP95Ms => 'Measured voice latency p95 (ms)',
    PilotMetric.visualLagP95Ms => 'Measured video lag p95 (ms)',
    PilotMetric.peakMemoryMiB => 'Measured peak app memory (MiB)',
    PilotMetric.batteryDrop30minPercent => 'Battery drop over 30 min (percentage points)',
  };
  double get maxValue => switch (this) {
    PilotMetric.voiceLatencyP95Ms => 60000,
    PilotMetric.visualLagP95Ms => 60000,
    PilotMetric.peakMemoryMiB => 65536,
    PilotMetric.batteryDrop30minPercent => 100,
  };
}
extension PilotCaseInfo on PilotCase {
  String get label => switch (this) {
    PilotCase.preflight => 'Two authorized test phones, trusted network, no travelers',
    PilotCase.offlineVoice => 'WAN disabled: audible guide voice across two phones',
    PilotCase.muteAndRejoin => 'Mute, interruption and fresh membership',
    PilotCase.voiceAndVisual => 'Voice remains clear during optional visual delivery',
    PilotCase.consentAndRevoke => 'Foreground guest location stops on revoke/background',
    PilotCase.questionAndNotice => 'Private questions and gathering notice acknowledgment',
    PilotCase.routeCue => 'Route suggestion, manual approval and cue preflight',
    PilotCase.onlineVoice => 'Separate HTTPS voice mode on two networks',
    PilotCase.outgoingMix => 'Actual outgoing mic + authorized soundtrack and ducking',
    PilotCase.backgroundStop => 'Background/end closes microphone, camera and sharing',
    PilotCase.permissionDenial => 'Permission denied, explicit retry and no unintended capture',
    PilotCase.pcmTwoListeners => 'Android program mode with guide + two authorized listeners (three phones)',
    PilotCase.pcmRecovery => 'Program stall, mute, disconnect and explicit fresh membership',
    PilotCase.routeSharePrivacy => 'Share and withdraw itinerary/current stop; no live positions or asset references',
    PilotCase.selectedStill => 'Approved image or assistant video; switch/revoke and voice priority',
    PilotCase.audioRouting => 'Wired/Bluetooth output where available; verify actual audible program',
  };
}

/// Explicit, operator-entered observation only. Blank means unmeasured.
/// No identity, coordinates, file names, free-text notes or media. A local
/// observation cannot mark production release ready or bypass native gates.
class PilotEvidence {
  final Map<PilotCase, PilotOutcome> _outcomes = {};
  final Map<PilotMetric, double> _metrics = {};
  PilotOutcome outcome(PilotCase test) => _outcomes[test] ?? PilotOutcome.untested;
  double? value(PilotMetric metric) => _metrics[metric];
  void record(PilotCase test, PilotOutcome outcome) {
    if (outcome == PilotOutcome.untested) { _outcomes.remove(test); } else { _outcomes[test] = outcome; }
  }
  void measure(PilotMetric metric, String raw) {
    if (raw.trim().isEmpty) { _metrics.remove(metric); return; }
    final number = double.tryParse(raw.trim());
    if (number == null || !number.isFinite || number < 0 || number > metric.maxValue) {
      throw const FormatException('Measurement outside supported bounds');
    }
    _metrics[metric] = number;
  }
  int get observed => _outcomes.length;
  int get issues => _outcomes.values.where((o) => o == PilotOutcome.observedIssue).length;
  bool get releaseReady => false;
  String exportJson() => const JsonEncoder.withIndent('  ').convert({
    'schema': 1,
    'evidenceType': 'operator_entered_unverified',
    'releaseReady': false,
    'observations': {for (final test in PilotCase.values) test.name: outcome(test).name},
    'manualMeasurements': {for (final metric in PilotMetric.values) metric.name: value(metric)},
  });
  void clear() { _outcomes.clear(); _metrics.clear(); }
}
