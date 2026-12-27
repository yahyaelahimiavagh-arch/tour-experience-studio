import 'dart:convert';

String boundedText(Object? value, int max, {bool optional = false}) {
  if (value is! String) throw const FormatException('Text required');
  final result = value.trim();
  if ((!optional && result.isEmpty) || result.runes.length > max ||
      utf8.encode(result).length > max * 4 ||
      result.runes.any((c) => (c < 32 && c != 10) || (c >= 127 && c <= 159) ||
        (c >= 0x202a && c <= 0x202e) || (c >= 0x2066 && c <= 0x2069))) {
    throw const FormatException('Text outside limits');
  }
  return result;
}

int positiveId(Object? value) {
  if (value is! int || value < 1 || value > 2147483647) {
    throw const FormatException('Invalid identifier');
  }
  return value;
}

double coordinate(Object? value, double limit) {
  if (value is! num || !value.isFinite || value.abs() > limit) {
    throw const FormatException('Invalid coordinate');
  }
  return value.toDouble();
}

Map<String, dynamic> objectMap(Object? raw) {
  if (raw is! Map<String, dynamic>) throw const FormatException('Object required');
  return raw;
}

bool requiredBool(Object? value) {
  if (value is! bool) throw const FormatException('Boolean required');
  return value;
}

class MeetingPoint {
  const MeetingPoint(this.id, this.name, this.instructions, this.latitude, this.longitude);
  final int id;
  final String name, instructions;
  final double? latitude, longitude;
  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'instructions': instructions,
    'latitude': latitude, 'longitude': longitude};
  factory MeetingPoint.fromJson(Map<String, dynamic> json) {
    final lat = json['latitude'], lon = json['longitude'];
    if ((lat == null) != (lon == null)) throw const FormatException('Coordinate pair required');
    return MeetingPoint(positiveId(json['id']), boundedText(json['name'], 80),
      boundedText(json['instructions'], 240, optional: true),
      lat == null ? null : coordinate(lat, 90), lon == null ? null : coordinate(lon, 180));
  }
}

class TourAnnouncement {
  const TourAnnouncement(this.id, this.text, {this.acknowledged = false});
  final int id;
  final String text;
  final bool acknowledged;
  Map<String, dynamic> toJson() => {'id': id, 'text': text, 'acknowledged': acknowledged};
  factory TourAnnouncement.fromJson(Map<String, dynamic> json) => TourAnnouncement(
    positiveId(json['id']), boundedText(json['text'], 320),
    acknowledged: requiredBool(json['acknowledged']));
}

enum QuestionState { pending, answered, dismissed }

class TourQuestion {
  const TourQuestion(this.id, this.text, this.state, this.reply);
  final int id;
  final String text;
  final QuestionState state;
  final String? reply;
  Map<String, dynamic> toJson() => {'id': id, 'text': text, 'state': state.name, 'reply': reply};
  factory TourQuestion.fromJson(Map<String, dynamic> json) {
    final states = QuestionState.values.where((s) => s.name == json['state']);
    if (states.isEmpty) throw const FormatException('Invalid question state');
    final state = states.first;
    if ((state == QuestionState.answered) != (json['reply'] != null)) {
      throw const FormatException('Invalid reply');
    }
    return TourQuestion(positiveId(json['id']), boundedText(json['text'], 240),
      state, json['reply'] == null ? null : boundedText(json['reply'], 320));
  }
}

/// Only a guest's own acknowledgment/question/share grant is transmitted.
class CoordinationSnapshot {
  const CoordinationSnapshot({this.meeting, this.announcement, this.question,
    required this.locationAllowed, required this.sharing, required this.sequence, this.locationEpoch = 0});
  final MeetingPoint? meeting;
  final TourAnnouncement? announcement;
  final TourQuestion? question;
  final bool locationAllowed, sharing;
  final int sequence, locationEpoch;
  Map<String, dynamic> toJson() => {'meeting': meeting?.toJson(),
    'announcement': announcement?.toJson(), 'question': question?.toJson(),
    'locationAllowed': locationAllowed, 'sharing': sharing, 'sequence': sequence, 'locationEpoch': locationEpoch};
  factory CoordinationSnapshot.fromJson(Map<String, dynamic> json) {
    final sequence = json['sequence'], locationEpoch = json['locationEpoch'];
    if (sequence is! int || sequence < 0 || sequence > 2147483647 || locationEpoch is! int || locationEpoch < 0 || locationEpoch > 2147483647) {
      throw const FormatException('Invalid location sequence');
    }
    final allowed = requiredBool(json['locationAllowed']), sharing = requiredBool(json['sharing']);
    if (sharing && (!allowed || sequence == 0)) throw const FormatException('Invalid location state');
    return CoordinationSnapshot(
      meeting: json['meeting'] == null ? null : MeetingPoint.fromJson(objectMap(json['meeting'])),
      announcement: json['announcement'] == null ? null : TourAnnouncement.fromJson(objectMap(json['announcement'])),
      question: json['question'] == null ? null : TourQuestion.fromJson(objectMap(json['question'])),
      locationAllowed: allowed, sharing: sharing, sequence: sequence, locationEpoch: locationEpoch);
  }
}
