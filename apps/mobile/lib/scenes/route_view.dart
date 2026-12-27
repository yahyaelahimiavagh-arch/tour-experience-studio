import 'dart:math' as math;
import 'scene_engine.dart';

/// Local route display metadata derived from prepared route revisions.
class RouteStop {
  RouteStop({required this.scene, required this.title}) {
    if (title.trim().isEmpty) throw ArgumentError('Empty stop title');
  }
  final RouteScene scene;
  final String title;
}

class RouteView {
  RouteView({required this.id, required this.version,
    required this.title, required Iterable<RouteStop> stops})
      : stops = List<RouteStop>.unmodifiable(stops) {
    if (id.trim().isEmpty || version < 1 || title.trim().isEmpty ||
        this.stops.map((s) => s.scene.id).toSet().length != this.stops.length) {
      throw ArgumentError('Invalid route view');
    }
  }
  final String id, title;
  final int version;
  final List<RouteStop> stops;

  SceneEngine createEngine() => SceneEngine(routeId: id, routeVersion: version,
      scenes: stops.map((s) => s.scene));
}

/// A north-up, local-meter projection for a short route schematic only.
/// Not a basemap, road graph, navigation instruction or map-tile cache.
/// Return null for empty/polar/large routes; list remains usable.
class SchematicProjection {
  SchematicProjection._(this._lat, this._lon, this._cosLat,
    this.points, this.minX, this.maxX, this.minY, this.maxY);
  final double _lat, _lon, _cosLat;
  final List<math.Point<double>> points;
  final double minX, maxX, minY, maxY;
  static const double _metersPerDegree = 111194.9266;

  static double _wrapDelta(double delta) => (delta + 540) % 360 - 180;

  static SchematicProjection? fromRoute(RouteView route) {
    if (route.stops.isEmpty) return null;
    final first = route.stops.first.scene;
    if (first.latitude.abs() > 80) return null;
    final cosLat = math.cos(first.latitude * math.pi / 180);
    final points = <math.Point<double>>[];
    var minX = double.infinity, maxX = double.negativeInfinity;
    var minY = double.infinity, maxY = double.negativeInfinity;
    for (final stop in route.stops) {
      final scene = stop.scene;
      if (scene.latitude.abs() > 80) return null;
      final x = _wrapDelta(scene.longitude - first.longitude) * _metersPerDegree * cosLat;
      final y = (scene.latitude - first.latitude) * _metersPerDegree;
      // A local schematic is deliberately bounded; huge routes fall back to
      // the ordered list instead of suggesting inaccurate geometry.
      if (x.abs() > 50000 || y.abs() > 50000 || scene.exitRadiusMeters > 50000) return null;
      points.add(math.Point<double>(x, y));
      final radius = math.max(40.0, scene.exitRadiusMeters);
      minX = math.min(minX, x - radius);
      maxX = math.max(maxX, x + radius);
      minY = math.min(minY, y - radius);
      maxY = math.max(maxY, y + radius);
    }
    if (maxX - minX > 100000 || maxY - minY > 100000) return null;
    return SchematicProjection._(first.latitude, first.longitude, cosLat,
      List.unmodifiable(points), minX, maxX, minY, maxY);
  }

  math.Point<double>? project(SceneFix fix) {
    if (!fix.valid) return null;
    final x = _wrapDelta(fix.longitude - _lon) * _metersPerDegree * _cosLat;
    final y = (fix.latitude - _lat) * _metersPerDegree;
    if (x < minX || x > maxX || y < minY || y > maxY) return null;
    return math.Point<double>(x, y);
  }
}
