import 'dart:math';
import '../scenes/scene_engine.dart';
import '../scenes/route_view.dart';
import '../studio/audio_assets.dart';
import 'guest_route_context.dart';

const maxRouteStops = 100;
const maxRouteRevision = 999999;
const maxRouteBytes = 256 * 1024;
final _idPattern = RegExp(r'^[a-z0-9][a-z0-9_-]{0,63}$');
final _assetPattern = RegExp(r'^[a-f0-9]{32}$');
final _hashPattern = RegExp(r'^[a-f0-9]{64}$');

bool validRouteId(String value) => _idPattern.hasMatch(value);
String newRouteId() {
  final random = Random.secure();
  return List<String>.generate(16, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
}

String _text(String value, int max, {bool optional = false}) {
  final trimmed = value.trim();
  if ((!optional && trimmed.isEmpty) || trimmed.length > max ||
      RegExp(r'[\x00-\x1f\x7f]').hasMatch(trimmed)) {
    throw const FormatException('Invalid route text');
  }
  return trimmed;
}
String _string(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value is! String) throw FormatException('Invalid route field: $key');
  return value;
}
int _integer(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value is! int) throw FormatException('Invalid route field: $key');
  return value;
}
double _number(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value is! num || !value.isFinite) throw FormatException('Invalid route field: $key');
  return value.toDouble();
}
bool _boolean(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value is! bool) throw FormatException('Invalid route field: $key');
  return value;
}
Map<String, dynamic> _object(Object? value) {
  if (value is! Map<String, dynamic>) throw const FormatException('Invalid route object');
  return value;
}

/// Pin both identity and content. No filesystem path, URL or rights document.
class RouteSoundtrack {
  RouteSoundtrack({required this.assetId, required this.sha256Hex}) {
    if (!_assetPattern.hasMatch(assetId) || !_hashPattern.hasMatch(sha256Hex)) {
      throw const FormatException('Invalid soundtrack reference');
    }
  }
  factory RouteSoundtrack.fromAsset(AudioAsset asset) =>
      RouteSoundtrack(assetId: asset.id, sha256Hex: asset.sha256Hex);
  factory RouteSoundtrack.fromJson(Map<String, dynamic> json) =>
      RouteSoundtrack(assetId: _string(json, 'assetId'), sha256Hex: _string(json, 'sha256'));
  final String assetId, sha256Hex;
  Map<String, Object> toJson() => {'assetId': assetId, 'sha256': sha256Hex};
}

/// A route stop may be narration-only. Guest-facing notes are explicitly
/// separate from the local soundtrack reference/trigger configuration.
class PreparedStop {
  PreparedStop({required this.id, required String title, String guestNote = '',
    required this.latitude, required this.longitude, this.enterRadiusMeters = 40,
    this.exitRadiusMeters = 65, this.dwellMs = 4000, this.cooldownMs = 60000,
    this.priority = 0, this.repeatable = false, this.soundtrack})
      : title = _text(title, 120), guestNote = _text(guestNote, 500, optional: true) {
    if (!validRouteId(id) || !latitude.isFinite || latitude.abs() > 90 ||
        !longitude.isFinite || longitude.abs() > 180 ||
        !enterRadiusMeters.isFinite || enterRadiusMeters < 5 ||
        enterRadiusMeters > 5000 || !exitRadiusMeters.isFinite ||
        exitRadiusMeters <= enterRadiusMeters || exitRadiusMeters > 10000 ||
        dwellMs < 0 || dwellMs > 300000 || cooldownMs < 0 || cooldownMs > 3600000 ||
        priority < -1000 || priority > 1000) {
      throw const FormatException('Invalid route stop parameters');
    }
  }
  final String id, title, guestNote;
  final double latitude, longitude, enterRadiusMeters, exitRadiusMeters;
  final int dwellMs, cooldownMs, priority;
  final bool repeatable;
  final RouteSoundtrack? soundtrack;

  factory PreparedStop.fromJson(Map<String, dynamic> json) => PreparedStop(
    id: _string(json, 'id'), title: _string(json, 'title'),
    guestNote: _string(json, 'guestNote'), latitude: _number(json, 'lat'),
    longitude: _number(json, 'lon'), enterRadiusMeters: _number(json, 'enterM'),
    exitRadiusMeters: _number(json, 'exitM'), dwellMs: _integer(json, 'dwellMs'),
    cooldownMs: _integer(json, 'cooldownMs'), priority: _integer(json, 'priority'),
    repeatable: _boolean(json, 'repeatable'), soundtrack: json['soundtrack'] == null
        ? null : RouteSoundtrack.fromJson(_object(json['soundtrack'])),
  );
  Map<String, Object?> toJson() => {
    'id': id, 'title': title, 'guestNote': guestNote, 'lat': latitude, 'lon': longitude,
    'enterM': enterRadiusMeters, 'exitM': exitRadiusMeters, 'dwellMs': dwellMs,
    'cooldownMs': cooldownMs, 'priority': priority, 'repeatable': repeatable,
    'soundtrack': soundtrack?.toJson(),
  };
  RouteStop toView() => RouteStop(title: title, scene: RouteScene(
    id: id, assetId: soundtrack?.assetId, latitude: latitude, longitude: longitude,
    enterRadiusMeters: enterRadiusMeters, exitRadiusMeters: exitRadiusMeters,
    dwellMs: dwellMs, cooldownMs: cooldownMs, priority: priority, repeatable: repeatable,
  ));
}

class RouteDraft {
  RouteDraft({required this.id, required this.baseVersion, required this.title,
    required Iterable<PreparedStop> stops})
      : stops = List<PreparedStop>.unmodifiable(stops) {
    if (!validRouteId(id) || baseVersion < 0 || baseVersion >= maxRouteRevision ||
        this.stops.length > maxRouteStops ||
        this.stops.map((s) => s.id).toSet().length != this.stops.length) {
      throw const FormatException('Invalid route draft');
    }
  }
  final String id, title;
  final int baseVersion;
  final List<PreparedStop> stops;
}

class RouteManifest {
  RouteManifest({required this.id, required this.version, required String title,
    required Iterable<PreparedStop> stops}) : title = _text(title, 120),
      stops = List<PreparedStop>.unmodifiable(stops) {
    if (!validRouteId(id) || version < 1 || version > maxRouteRevision ||
        this.stops.isEmpty || this.stops.length > maxRouteStops ||
        this.stops.map((s) => s.id).toSet().length != this.stops.length) {
      throw const FormatException('Invalid route manifest');
    }
  }
  static const schemaVersion = 1;
  final String id, title;
  final int version;
  final List<PreparedStop> stops;

  factory RouteManifest.fromJson(Map<String, dynamic> json) {
    if (_integer(json, 'schema') != schemaVersion || json['stops'] is! List<dynamic>) {
      throw const FormatException('Unsupported route schema');
    }
    final raw = json['stops'] as List<dynamic>;
    if (raw.isEmpty || raw.length > maxRouteStops) throw const FormatException('Invalid stop count');
    return RouteManifest(id: _string(json, 'id'), version: _integer(json, 'version'),
      title: _string(json, 'title'), stops: raw.map((s) => PreparedStop.fromJson(_object(s))));
  }
  Map<String, Object> toJson() => {
    'schema': schemaVersion, 'id': id, 'version': version, 'title': title,
    'stops': stops.map((s) => s.toJson()).toList(growable: false),
  };
  RouteDraft toDraft() => RouteDraft(id: id, baseVersion: version, title: title, stops: stops);
  RouteView toView() => RouteView(id: id, version: version, title: title, stops: stops.map((s) => s.toView()));

  /// Deliberate allowlist: no asset IDs/hashes, rights refs, trigger policy,
  /// raw device positions, filesystem paths or session credentials.
  GuestRouteContext guestContext() => GuestRouteContext(
    routeId: id, routeVersion: version, title: title,
    stops: stops.map((s) => GuestStopContext(id: s.id, title: s.title,
      note: s.guestNote, latitude: s.latitude, longitude: s.longitude)),
  );
}
