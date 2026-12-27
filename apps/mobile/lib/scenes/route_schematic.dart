// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'dart:math' as math;
import 'route_view.dart';
import 'scene_engine.dart';

class RouteSchematic extends StatelessWidget {
  const RouteSchematic({super.key, required this.route, this.onSelect,
    this.latest, this.selectedSceneId, this.showRings = true});
  final RouteView route;
  final SceneFix? latest;
  final String? selectedSceneId;
  final ValueChanged<String>? onSelect;
  final bool showRings;

  @override
  Widget build(BuildContext context) {
    final projection = SchematicProjection.fromRoute(route);
    if (projection == null) {
      return const Card(child: Padding(padding: EdgeInsets.all(16),
        child: Text('Route diagram unavailable. Choose a stop from the list.')));
    }
    final directorPoint = latest == null ? null : projection.project(latest!);
    final scheme = Theme.of(context).colorScheme;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      ClipRRect(borderRadius: BorderRadius.circular(16),
        child: ColoredBox(color: scheme.surfaceContainer,
          child: SizedBox(height: 260, width: double.infinity,
            child: LayoutBuilder(builder: (context, constraints) {
              final size = Size(constraints.maxWidth, constraints.maxHeight);
              final geometry = _Geometry(projection, size);
              return Stack(children: [
                Positioned.fill(child: CustomPaint(painter: _RoutePainter(
                  route: route, geometry: geometry, scheme: scheme,
                  director: directorPoint, accuracy: latest?.accuracyMeters, showRings: showRings,
                ))),
                for (var i = 0; i < route.stops.length; i++)
                  Positioned(
                    left: geometry.point(projection.points[i]).dx - 22,
                    top: geometry.point(projection.points[i]).dy - 22,
                    width: 44, height: 44,
                    child: Semantics(button: onSelect != null, label: route.stops[i].title,
                      child: Material(
                        color: selectedSceneId == route.stops[i].scene.id
                            ? scheme.primary : scheme.surface,
                        shape: CircleBorder(side: BorderSide(color: scheme.primary, width: 2)),
                        child: InkWell(key: ValueKey('route-pin-${route.stops[i].scene.id}'),
                          customBorder: const CircleBorder(),
                          onTap: onSelect == null ? null : () => onSelect!(route.stops[i].scene.id),
                          child: Center(child: Text('${i + 1}', style: TextStyle(
                            fontWeight: FontWeight.bold,
                            color: selectedSceneId == route.stops[i].scene.id
                                ? scheme.onPrimary : scheme.primary,
                          ))),
                        ),
                      ),
                    ),
                  ),
                const Positioned(top: 8, right: 10,
                  child: Icon(Icons.navigation_outlined, size: 19)),
              ]);
            }),
          ),
        ),
      ),
      const SizedBox(height: 8),
      const Text('Offline route diagram · Straight lines, not walking directions.'),
      if (latest != null && directorPoint == null)
        const Text('Current position is outside this route view.'),
    ]);
  }
}

class _Geometry {
  _Geometry(this.projection, this.size);
  final SchematicProjection projection;
  final Size size;
  double get scale => math.min(
    math.max(1.0, size.width - 64) / (projection.maxX - projection.minX),
    math.max(1.0, size.height - 64) / (projection.maxY - projection.minY),
  );
  Offset point(math.Point<double> p) => Offset(
    size.width / 2 + (p.x - (projection.minX + projection.maxX) / 2) * scale,
    size.height / 2 - (p.y - (projection.minY + projection.maxY) / 2) * scale,
  );
}

class _RoutePainter extends CustomPainter {
  const _RoutePainter({required this.route, required this.geometry,
    required this.scheme, required this.director, required this.accuracy, required this.showRings});
  final RouteView route;
  final _Geometry geometry;
  final ColorScheme scheme;
  final math.Point<double>? director;
  final double? accuracy;
  final bool showRings;

  @override
  void paint(Canvas canvas, Size size) {
    final grid = Paint()..color = scheme.outlineVariant.withAlpha(85);
    for (double x = 0; x < size.width; x += 32) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), grid);
    }
    for (double y = 0; y < size.height; y += 32) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }
    final points = geometry.projection.points;
    final line = Paint()..color = scheme.primary.withAlpha(170)
      ..strokeWidth = 3..strokeCap = StrokeCap.round;
    for (var i = 1; i < points.length; i++) {
      canvas.drawLine(geometry.point(points[i - 1]), geometry.point(points[i]), line);
    }
    if (showRings) for (var i = 0; i < points.length; i++) {
      final scene = route.stops[i].scene;
      final center = geometry.point(points[i]);
      canvas.drawCircle(center, scene.enterRadiusMeters * geometry.scale,
        Paint()..color = scheme.primary.withAlpha(28));
      canvas.drawCircle(center, scene.exitRadiusMeters * geometry.scale,
        Paint()..color = scheme.primary.withAlpha(100)..style = PaintingStyle.stroke);
    }
    final current = director;
    if (current != null) {
      final center = geometry.point(current);
      canvas.drawCircle(center, (accuracy ?? 0) * geometry.scale,
        Paint()..color = scheme.tertiary.withAlpha(60));
      canvas.drawCircle(center, 6, Paint()..color = scheme.tertiary);
      canvas.drawCircle(center, 8, Paint()..color = scheme.onTertiary
        ..style = PaintingStyle.stroke..strokeWidth = 2);
    }
  }

  @override
  bool shouldRepaint(_RoutePainter oldDelegate) => true;
}
