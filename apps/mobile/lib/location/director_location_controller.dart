import 'dart:async';
import 'package:flutter/foundation.dart';
import '../domain.dart';
import '../scenes/scene_engine.dart';
import 'location_port.dart';

enum DirectorLocationState {
  off, requesting, waitingForFix, tracking, poorQuality,
  permissionDenied, permissionBlocked, serviceOff, unavailable, suspended,
}

/// Own one instance per local director/route. Permission and subscriptions
/// are off initially. Position history is never stored or transmitted.
class DirectorLocationController extends ChangeNotifier {
  DirectorLocationController({required this.role, required this.engine,
    required this.port, required this.clock});
  final SessionRole role;
  final SceneEngine engine;
  final ForegroundLocationPort port;
  final SessionClock clock;

  DirectorLocationState _state = DirectorLocationState.off;
  DirectorLocationState get state => _state;
  SceneFix? _latest;
  SceneFix? get latest => _latest;
  SceneSuggestion? get pending => engine.pending;
  bool _foreground = true, _inactive = false, _closed = false, _checking = false;
  bool _cleanupFailed = false, _enableInFlight = false;
  int _generation = 0, _anchorMono = 0, _anchorWall = 0, _lastAccepted = -1;
  int _lastPermissionCheck = 0;
  StreamSubscription<LocationReading>? _positions;
  StreamSubscription<bool>? _services;
  Timer? _timer;
  Future<void> _cleanup = Future<void>.value();

  bool get enabled => _state == DirectorLocationState.requesting ||
      _state == DirectorLocationState.waitingForFix ||
      _state == DirectorLocationState.tracking ||
      _state == DirectorLocationState.poorQuality;

  bool _current(int generation) =>
      !_closed && _foreground && generation == _generation;

  void _notify() { if (!_closed) notifyListeners(); }

  /// Explicit director action; never call from widget construction/resume.
  Future<void> enable() async {
    if (_closed || role != SessionRole.director || !_foreground || _inactive || enabled || _enableInFlight) return;
    _enableInFlight = true;
    final generation = ++_generation;
    _state = DirectorLocationState.requesting;
    _notify();
    try {
      await _cleanup;
      if (!_current(generation)) return;
      if (_cleanupFailed) { _stop(DirectorLocationState.unavailable); return; }
      final service = await port.serviceEnabled();
      if (!_current(generation)) return;
      if (!service) { _stop(DirectorLocationState.serviceOff); return; }
      if (_inactive) { _stop(DirectorLocationState.suspended); return; }
      var permission = await port.checkPermission();
      if (!_current(generation)) return;
      if (_inactive) { _stop(DirectorLocationState.suspended); return; }
      if (permission == ForegroundPermission.denied) {
        permission = await port.requestPermission();
        if (!_current(generation)) return;
      }
      if (permission != ForegroundPermission.granted) {
        _stop(_permissionState(permission));
        return;
      }
      if (_inactive) { _stop(DirectorLocationState.suspended); return; }
      _anchorMono = clock.elapsedMs;
      _anchorWall = clock.wallTime.millisecondsSinceEpoch;
      _lastAccepted = -1;
      _lastPermissionCheck = _anchorMono;
      engine.enableLocation(true, _anchorMono);
      _state = DirectorLocationState.waitingForFix;
      _services = port.serviceChanges().listen(
        (enabled) {
          if (_current(generation) && !enabled) _stop(DirectorLocationState.serviceOff);
        },
        onError: (Object error) {
          if (_current(generation)) _stop(DirectorLocationState.unavailable);
        },
        onDone: () {
          if (_current(generation)) _stop(DirectorLocationState.unavailable);
        },
      );
      _positions = port.readings().listen(
        (reading) { if (_current(generation)) _observe(reading); },
        onError: (Object error) {
          if (_current(generation)) _stop(DirectorLocationState.unavailable);
        },
        onDone: () {
          if (_current(generation)) _stop(DirectorLocationState.unavailable);
        },
      );
      _timer = Timer.periodic(const Duration(seconds: 1), (_) => tick());
      _notify();
    } catch (_) {
      if (_current(generation)) _stop(DirectorLocationState.unavailable);
    } finally {
      _enableInFlight = false;
    }
  }

  DirectorLocationState _permissionState(ForegroundPermission permission) =>
      switch (permission) {
        ForegroundPermission.denied => DirectorLocationState.permissionDenied,
        ForegroundPermission.blocked => DirectorLocationState.permissionBlocked,
        _ => DirectorLocationState.unavailable,
      };

  void _observe(LocationReading reading) {
    final now = clock.elapsedMs;
    final wall = clock.wallTime.millisecondsSinceEpoch;
    // Anchor fix timestamps to the monotonic clock rather than trusting
    // receipt time. A large system time adjustment invalidates the anchor.
    if ((wall - _anchorWall - (now - _anchorMono)).abs() > 2000) {
      _stop(DirectorLocationState.unavailable);
      return;
    }
    final capturedMs = _anchorMono +
        reading.capturedAt.millisecondsSinceEpoch - _anchorWall;
    final fix = SceneFix(latitude: reading.latitude, longitude: reading.longitude,
      accuracyMeters: reading.accuracyMeters, elapsedMs: capturedMs);
    if (reading.mocked || !fix.valid || capturedMs < _anchorMono ||
        capturedMs > now || now - capturedMs > engine.maxFixAgeMs ||
        fix.accuracyMeters > engine.maxAccuracyMeters) {
      _latest = null;
      engine.clearLocationFix(now);
      _state = DirectorLocationState.poorQuality;
      _notify();
      return;
    }
    if (capturedMs <= _lastAccepted) return;
    _lastAccepted = capturedMs;
    _latest = fix;
    engine.observe(fix, nowMs: now);
    _state = DirectorLocationState.tracking;
    _notify();
  }

  /// Timer also expires a prompt if no new positions arrive. Check permission
  /// while foregrounded, never request it again automatically.
  void tick() {
    if (_closed || !engine.locationEnabled) return;
    final now = clock.elapsedMs;
    final wall = clock.wallTime.millisecondsSinceEpoch;
    if ((wall - _anchorWall - (now - _anchorMono)).abs() > 2000) {
      _stop(DirectorLocationState.unavailable);
      return;
    }
    final before = engine.pending;
    engine.tick(now);
    final latest = _latest;
    if (latest != null && now - latest.elapsedMs > engine.maxFixAgeMs) {
      _latest = null;
      _state = DirectorLocationState.waitingForFix;
      _notify();
    } else if (!identical(before, engine.pending)) {
      _notify();
    }
    if (!_checking && now - _lastPermissionCheck >= 2000) {
      _lastPermissionCheck = now;
      unawaited(_recheck(_generation));
    }
  }

  Future<void> _recheck(int generation) async {
    _checking = true;
    try {
      final permission = await port.checkPermission();
      if (!_current(generation)) return;
      if (permission != ForegroundPermission.granted) {
        _stop(_permissionState(permission));
        return;
      }
      final service = await port.serviceEnabled();
      if (_current(generation) && !service) _stop(DirectorLocationState.serviceOff);
    } catch (_) {
      if (_current(generation)) _stop(DirectorLocationState.unavailable);
    } finally {
      if (_current(generation)) _checking = false;
    }
  }

  /// Returning to the foreground requires a new explicit opt-in.
  void setForeground(bool foreground) {
    if (_closed) return;
    _inactive = !foreground;
    if (foreground == _foreground) {
      if (foreground && _state == DirectorLocationState.suspended) {
        _state = DirectorLocationState.off;
        _notify();
      }
      return;
    }
    _foreground = foreground;
    if (!foreground) _stop(DirectorLocationState.suspended);
    else if (_state == DirectorLocationState.suspended) {
      _state = DirectorLocationState.off;
      _notify();
    }
  }

  /// Inactive permission-dialog transitions may occur while requesting.
  /// Active capture is stopped even on an inactive transition.
  void onInactive() {
    _inactive = true;
    if (_state != DirectorLocationState.requesting) setForeground(false);
  }

  void disable() { if (!_closed) _stop(DirectorLocationState.off); }

  Future<void> _cancel<T>(StreamSubscription<T>? sub) async {
    try { await sub?.cancel(); } catch (_) { _cleanupFailed = true; }
  }

  void _stop(DirectorLocationState next) {
    ++_generation;
    _timer?.cancel();
    _timer = null;
    final positions = _positions;
    final services = _services;
    _positions = null;
    _services = null;
    _cleanup = Future.wait<void>([_cleanup, _cancel(positions), _cancel(services)])
        .then<void>((_) {});
    _checking = false;
    _latest = null;
    engine.enableLocation(false, clock.elapsedMs);
    _state = next;
    _notify();
  }

  SceneSuggestion? selectManually(String sceneId) {
    if (_closed || role != SessionRole.director || !_foreground || _inactive) return null;
    final result = engine.selectManually(sceneId, clock.elapsedMs);
    _notify();
    return result;
  }

  /// This is still a cue request, not a studio playback operation.
  SceneSuggestion? approve(SceneSuggestion exact) {
    if (_closed || role != SessionRole.director || !_foreground || _inactive) return null;
    tick();
    final result = engine.approve(exact, clock.elapsedMs);
    _notify();
    return result;
  }

  bool skip(SceneSuggestion exact) {
    if (_closed || role != SessionRole.director || !_foreground || _inactive) return false;
    final result = engine.skip(exact, clock.elapsedMs);
    _notify();
    return result;
  }

  @override
  void dispose() {
    _closed = true;
    _stop(DirectorLocationState.off);
    super.dispose();
  }
}
