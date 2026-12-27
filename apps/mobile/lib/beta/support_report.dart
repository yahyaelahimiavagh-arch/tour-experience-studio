import 'dart:convert';

enum SupportArea { localRoom, onlineRoom, visualProgram, routeCue, audioLibrary, privacyControls, other }
enum SupportSymptom { cannotStart, cannotJoin, noAudio, intermittentAudio, optionalVisualUnavailable, cueUnavailable, localStorageProblem, unexpectedStop, other }
enum SupportFrequency { once, intermittent, reproducible, unknown }

/// Strict allow-list. No free text, capture, device IDs, time/location, IP,
/// invitation, filenames, credentials, raw exception, log or stack trace.
class SupportReport {
  const SupportReport({required this.area, required this.symptom, required this.frequency});
  final SupportArea area;
  final SupportSymptom symptom;
  final SupportFrequency frequency;

  Map<String, Object> toJson() => {
    'schema': 1,
    'reportType': 'user_selected_source_pilot_issue',
    'area': area.name,
    'symptom': symptom.name,
    'frequency': frequency.name,
    'verified': false,
  };
  String exportJson() => const JsonEncoder.withIndent('  ').convert(toJson());
}
