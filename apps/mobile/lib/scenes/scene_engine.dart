import 'dart:math' as math;

/// GPS readings are supplied by an opt-in location adapter. Time is a
/// monotonic session clock (not wall clock). No reading is saved to disk.
class SceneFix {
  const SceneFix({required this.latitude, required this.longitude,
    required this.accuracyMeters, required this.elapsedMs});
  final double latitude, longitude, accuracyMeters;
  final int elapsedMs;
  bool get valid => latitude.isFinite && longitude.isFinite &&
      latitude.abs() <= 90 && longitude.abs() <= 180 &&
      accuracyMeters.isFinite && accuracyMeters >= 0 && elapsedMs >= 0;
}

class RouteScene {
  RouteScene({required this.id, required this.assetId, required this.latitude,
    required this.longitude, required this.enterRadiusMeters,
    required this.exitRadiusMeters, this.priority = 0,
    this.dwellMs = 4000, this.cooldownMs = 60000, this.repeatable = false}) {
    if (id.trim().isEmpty || (assetId?.trim().isEmpty ?? false) ||
        !latitude.isFinite || latitude.abs() > 90 ||
        !longitude.isFinite || longitude.abs() > 180 ||
        !enterRadiusMeters.isFinite || enterRadiusMeters <= 0 ||
        !exitRadiusMeters.isFinite || exitRadiusMeters <= enterRadiusMeters ||
        dwellMs < 0 || cooldownMs < 0) {
      throw ArgumentError('Invalid route scene');
    }
  }
  final String id;
  final String? assetId;
  final double latitude, longitude, enterRadiusMeters, exitRadiusMeters;
  final int priority, dwellMs, cooldownMs;
  final bool repeatable;
}

enum CueOrigin { location, manual }

/// A suggestion is NOT an audio command. Only the local director may approve
/// the current exact suggestion, after which an integration can verify rights
/// and stage the asset on the real program source.
class SceneSuggestion {
  const SceneSuggestion._(this.sequence, this.routeId, this.routeVersion,
      this.scene, this.origin);
  final int sequence, routeVersion;
  final String routeId;
  final RouteScene scene;
  final CueOrigin origin;
}

class _Visit {
  int? insideSince;
  int? lastInside;
  int? handledAt;
  bool requiresExit = false;
  bool completed = false;
  void clearDwell() { insideSince = null; lastInside = null; }
}

/// One instance per director/route version. Calls are serialized on the local
/// controller isolate. GPS results only suggest; they never activate music.
class SceneEngine {
  SceneEngine({required this.routeId, required this.routeVersion,
    required Iterable<RouteScene> scenes, this.maxAccuracyMeters = 35,
    this.maxFixAgeMs = 5000, this.maxFixGapMs = 5000})
      : scenes = List.unmodifiable(scenes) {
    if (routeId.trim().isEmpty || routeVersion < 1 ||
        !maxAccuracyMeters.isFinite || maxAccuracyMeters <= 0 ||
        maxFixAgeMs <= 0 || maxFixGapMs <= 0 ||
        this.scenes.map((s) => s.id).toSet().length != this.scenes.length) {
      throw ArgumentError('Invalid scene route or quality policy');
    }
    for (final scene in this.scenes) { _visits[scene.id] = _Visit(); }
  }
  final String routeId;
  final int routeVersion;
  final List<RouteScene> scenes;
  final double maxAccuracyMeters;
  final int maxFixAgeMs, maxFixGapMs;
  final Map<String, _Visit> _visits = {};
  SceneSuggestion? _pending;
  int _clock = -1, _lastFixTime = -1, _sequence = 0;
  bool _locationEnabled = false;
  SceneSuggestion? get pending => _pending;
  bool get locationEnabled => _locationEnabled;

  bool _advance(int nowMs) {
    if (nowMs < 0 || nowMs < _clock) return false;
    _clock = nowMs;
    if (_pending?.origin == CueOrigin.location &&
        nowMs - _lastFixTime > maxFixAgeMs) _pending = null;
    if (_lastFixTime >= 0 && nowMs - _lastFixTime > maxFixGapMs) {
      for (final v in _visits.values) { v.clearDwell(); }
    }
    return true;
  }

  /// Location permission is separate from automatic playback (never enabled).
  void enableLocation(bool enabled, int nowMs) {
    if (!_advance(nowMs)) return;
    _locationEnabled = enabled;
    if (!enabled) _invalidateLocation();
  }

  /// Call from a director-session timer even if the OS stops providing fixes.
  void tick(int nowMs) { _advance(nowMs); }

  /// Invalidate uncertain/stale observations without discarding manual prompts.
  void clearLocationFix(int nowMs) {
    if (_advance(nowMs)) _invalidateLocation();
  }

  void _invalidateLocation() {
    if (_pending?.origin == CueOrigin.location) _pending = null;
    for (final v in _visits.values) { v.clearDwell(); }
  }

  SceneSuggestion? observe(SceneFix fix, {required int nowMs}) {
    if (!_advance(nowMs) || !_locationEnabled) return _pending;
    if (!fix.valid || fix.elapsedMs > nowMs ||
        nowMs - fix.elapsedMs > maxFixAgeMs ||
        fix.accuracyMeters > maxAccuracyMeters) {
      _invalidateLocation();
      return _pending;
    }
    // Duplicate/out-of-order observations never advance dwell.
    if (fix.elapsedMs <= _lastFixTime) return _pending;
    _lastFixTime = fix.elapsedMs;
    final candidates = <RouteScene>[];
    for (final scene in scenes) {
      final v = _visits[scene.id]!;
      final distance = distanceMeters(fix.latitude, fix.longitude,
          scene.latitude, scene.longitude);
      final definitelyOutside = distance - fix.accuracyMeters > scene.exitRadiusMeters;
      final definitelyInside = distance + fix.accuracyMeters <= scene.enterRadiusMeters;
      if (definitelyOutside) {
        v.requiresExit = false;
        v.clearDwell();
      }
      if (!definitelyInside) {
        v.clearDwell();
        // Uncertainty is not consent: invalidate a GPS prompt rather than
        // allow an approval without a currently confident entry fix.
        if (_pending?.origin == CueOrigin.location && _pending?.scene.id == scene.id) {
          _pending = null;
        }
        continue;
      }
      if (v.lastInside == null || fix.elapsedMs - v.lastInside! > maxFixGapMs) {
        v.insideSince = fix.elapsedMs;
      }
      v.lastInside = fix.elapsedMs;
      final eligible = scene.assetId != null && !v.completed && !v.requiresExit &&
          (v.handledAt == null || nowMs - v.handledAt! >= scene.cooldownMs) &&
          fix.elapsedMs - v.insideSince! >= scene.dwellMs;
      if (eligible) candidates.add(scene);
    }
    // Do not replace an existing director prompt. Overlaps resolve by priority
    // then immutable ID, independent of manifest ordering.
    if (_pending == null && candidates.isNotEmpty) {
      candidates.sort((a, b) {
        final order = b.priority.compareTo(a.priority);
        return order == 0 ? a.id.compareTo(b.id) : order;
      });
      _pending = _suggest(candidates.first, CueOrigin.location);
    }
    return _pending;
  }

  SceneSuggestion _suggest(RouteScene scene, CueOrigin origin) =>
      SceneSuggestion._(++_sequence, routeId, routeVersion, scene, origin);

  /// Manual selection works without permission, GPS or connectivity. It can
  /// intentionally replay a scene and replaces any previous prompt.
  SceneSuggestion? selectManually(String sceneId, int nowMs) {
    if (!_advance(nowMs)) return null;
    for (final scene in scenes) {
      if (scene.id == sceneId && scene.assetId != null) {
        return _pending = _suggest(scene, CueOrigin.manual);
      }
    }
    return null;
  }

  /// Approval returns a cue request, not confirmation of on-air playback.
  SceneSuggestion? approve(SceneSuggestion exact, int nowMs) =>
      _resolve(exact, nowMs, approved: true);

  bool skip(SceneSuggestion exact, int nowMs) {
    if (!_advance(nowMs) || !identical(_pending, exact)) return false;
    _resolve(exact, nowMs, approved: false);
    return true;
  }

  SceneSuggestion? _resolve(SceneSuggestion exact, int nowMs, {required bool approved}) {
    if (!_advance(nowMs) || !identical(_pending, exact)) return null;
    final v = _visits[exact.scene.id]!;
    v.handledAt = nowMs;
    v.requiresExit = true;
    v.clearDwell();
    if (!exact.scene.repeatable) v.completed = true;
    _pending = null;
    return approved ? exact : null;
  }

  static double distanceMeters(double lat1, double lon1, double lat2, double lon2) {
    const rad = math.pi / 180;
    final a = math.pow(math.sin((lat2 - lat1) * rad / 2), 2) +
        math.cos(lat1 * rad) * math.cos(lat2 * rad) *
        math.pow(math.sin((lon2 - lon1) * rad / 2), 2);
    return 6371000 * 2 * math.asin(math.sqrt(a.clamp(0.0, 1.0)));
  }
}
