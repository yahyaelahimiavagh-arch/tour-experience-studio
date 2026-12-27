import 'dart:convert';
import '../routes/guest_route_context.dart';
import '../routes/route_manifest.dart';
import '../scenes/route_view.dart';
import '../scenes/scene_engine.dart';

const maxLiveRouteBytes = 32 * 1024;

Map<String, dynamic> _object(Object? value) {
  if (value is! Map<String, dynamic>) throw const FormatException('Invalid live route object');
  return value;
}
void _keys(Map<String, dynamic> value, Set<String> expected) {
  if (value.length != expected.length || !value.keys.every(expected.contains)) {
    throw const FormatException('Unexpected live route fields');
  }
}
String _text(Object? value, int max, {bool optional = false}) {
  if (value is! String || value.length > max || (!optional && value.trim().isEmpty) ||
      RegExp(r'[\x00-\x1f\x7f]').hasMatch(value)) {
    throw const FormatException('Invalid live route text');
  }
  return value;
}
String _id(Object? value) {
  final id = _text(value, 64);
  if (!validRouteId(id)) throw const FormatException('Invalid live route ID');
  return id;
}
double _coord(Object? value, double max) {
  if (value is! num || !value.isFinite || value.abs() > max) {
    throw const FormatException('Invalid live route coordinate');
  }
  return value.toDouble();
}

/// Static operator-planned locations only. No track, asset, rights reference,
/// live location, identity, credentials or trigger policy in the wire shape.
class LiveRouteSnapshot {
  LiveRouteSnapshot({required this.context, this.currentStopId}) {
    if (currentStopId != null && !context.stops.any((stop) => stop.id == currentStopId)) {
      throw const FormatException('Unknown live route stop');
    }
    if (utf8.encode(jsonEncode(toJson())).length > maxLiveRouteBytes) {
      throw const FormatException('Live route is too large to share');
    }
  }
  final GuestRouteContext context;
  final String? currentStopId;
  Map<String, Object?> toJson() => {'route': context.toJson(), 'currentStopId': currentStopId};

  factory LiveRouteSnapshot.fromJson(Object? input) {
    final json = _object(input);
    _keys(json, {'route', 'currentStopId'});
    final raw = _object(json['route']);
    _keys(raw, {'schema', 'routeId', 'routeVersion', 'title', 'stops'});
    final version = raw['routeVersion'], stops = raw['stops'];
    if (raw['schema'] != 1 || version is! int || version < 1 || version > maxRouteRevision ||
        stops is! List<dynamic> || stops.isEmpty || stops.length > maxRouteStops) {
      throw const FormatException('Invalid live route revision');
    }
    final ids = <String>{};
    final parsed = <GuestStopContext>[];
    for (final value in stops) {
      final stop = _object(value);
      _keys(stop, {'id', 'title', 'note', 'lat', 'lon'});
      final id = _id(stop['id']);
      if (!ids.add(id)) throw const FormatException('Duplicate live route stop');
      parsed.add(GuestStopContext(id: id, title: _text(stop['title'], 120),
        note: _text(stop['note'], 500, optional: true), latitude: _coord(stop['lat'], 90),
        longitude: _coord(stop['lon'], 180)));
    }
    return LiveRouteSnapshot(context: GuestRouteContext(routeId: _id(raw['routeId']),
      routeVersion: version, title: _text(raw['title'], 120), stops: parsed),
      currentStopId: json['currentStopId'] == null ? null : _id(json['currentStopId']));
  }

  RouteView toGuestView() => RouteView(id: context.routeId, version: context.routeVersion,
    title: context.title, stops: context.stops.map((s) => RouteStop(title: s.title,
      scene: RouteScene(id: s.id, assetId: null, latitude: s.latitude, longitude: s.longitude,
        enterRadiusMeters: 40, exitRadiusMeters: 65))));
}

/// One pinned route revision per room, local director only. Sharing defaults
/// off and never changes the route stored on disk.
class LiveRoutePublisher {
  LiveRoutePublisher(this.route);
  final RouteManifest route;
  bool _shared = false, _closed = false;
  String? _current;
  LiveRouteSnapshot? _snapshot;
  bool get shared => _shared && !_closed;
  String? get currentStopId => _current;
  LiveRouteSnapshot? get snapshot => shared ? _snapshot : null;

  void setShared(bool shared) {
    if (_closed) throw StateError('Tour ended');
    if (!shared) { _shared = false; _snapshot = null; return; }
    // Do not expose an oversized or malformed optional payload to voice status.
    final context = route.guestContext();
    // Reserve enough space for any later current-stop ID before publishing.
    final longest = context.stops.reduce((a, b) => a.id.length >= b.id.length ? a : b);
    LiveRouteSnapshot(context: context, currentStopId: longest.id);
    final snapshot = LiveRouteSnapshot(context: context, currentStopId: _current);
    _snapshot = snapshot;
    _shared = true;
  }

  void markCurrent(String stopId) {
    if (_closed || !route.stops.any((s) => s.id == stopId)) throw StateError('Unknown tour stop');
    final next = _shared ? LiveRouteSnapshot(context: route.guestContext(), currentStopId: stopId) : null;
    _current = stopId;
    _snapshot = next;
  }
  void close() { _closed = true; _shared = false; _snapshot = null; _current = null; }
}
