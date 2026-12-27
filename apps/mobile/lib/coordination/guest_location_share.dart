import 'dart:async';
import '../location/location_port.dart';
import 'coordination_models.dart';

enum GuestShareState { off, requesting, waiting, sharing, unavailable }

/// Explicit foreground consent. One current reading; no queue, no history.
/// Transport functions are bound to the current authenticated guest.
class GuestLocationShare {
  GuestLocationShare({required this.port, required this.clock, required this.consent,
    required this.sendPosition, required this.onChange, int initialSequence = 0})
    : _sequence = initialSequence;
  final ForegroundLocationPort port;
  final SessionClock clock;
  final Future<void> Function(int sequence, bool enabled, int? policyEpoch) consent;
  final Future<void> Function(int sequence, double latitude, double longitude, double accuracy) sendPosition;
  final void Function() onChange;
  GuestShareState _state = GuestShareState.off;
  GuestShareState get state => _state;
  bool get active => _state == GuestShareState.requesting ||
    _state == GuestShareState.waiting || _state == GuestShareState.sharing;
  int _sequence, _generation = 0, _policyEpoch = 0;
  bool _foreground = true, _closed = false, _enableInFlight = false, _sending = false;
  bool _grantAttempted = false, _granted = false;
  StreamSubscription<LocationReading>? _readings;
  StreamSubscription<bool>? _services;
  Timer? _timer;
  LocationReading? _latest;
  DateTime? _lastSent;
  Future<void> _cleanup = Future<void>.value();

  bool _current(int generation) => !_closed && _foreground && generation == _generation;
  void _notify() { if (!_closed) onChange(); }

  Future<void> start({required int policyEpoch}) async {
    if (_closed || !_foreground || active || _enableInFlight) return;
    _enableInFlight = true;
    final gen = ++_generation;
    _policyEpoch = policyEpoch;
    _state = GuestShareState.requesting;
    _notify();
    try {
      await _cleanup;
      if (!_current(gen)) return;
      if (!await port.serviceEnabled()) throw StateError('Location service unavailable');
      if (!_current(gen)) return;
      var permission = await port.checkPermission();
      if (!_current(gen)) return;
      if (permission == ForegroundPermission.denied) permission = await port.requestPermission();
      if (!_current(gen)) return;
      if (permission != ForegroundPermission.granted) throw StateError('No foreground permission');
      _grantAttempted = true;
      await consent(++_sequence, true, policyEpoch);
      if (!_current(gen)) return;
      _granted = true;
      _state = GuestShareState.waiting;
      _readings = port.readings().listen((reading) {
        if (_current(gen)) _latest = reading;
      }, onError: (Object error) { if (_current(gen)) unawaited(stop(unavailable: true)); },
        onDone: () { if (_current(gen)) unawaited(stop(unavailable: true)); });
      _services = port.serviceChanges().listen((enabled) {
        if (_current(gen) && !enabled) unawaited(stop(unavailable: true));
      }, onError: (Object error) { if (_current(gen)) unawaited(stop(unavailable: true)); },
        onDone: () { if (_current(gen)) unawaited(stop(unavailable: true)); });
      _timer = Timer.periodic(const Duration(seconds: 8), (_) => unawaited(tick()));
      _notify();
    } catch (_) {
      if (_current(gen)) await stop(unavailable: true);
    } finally { _enableInFlight = false; }
  }

  /// Called on bounded periodic cadence; reject mock/stale/invalid samples.
  Future<void> tick() async {
    if (!_granted || !_foreground || _closed || _sending) return;
    _sending = true;
    final gen = _generation;
    try {
      final permission = await port.checkPermission();
      if (!_current(gen)) return;
      if (permission != ForegroundPermission.granted || !await port.serviceEnabled()) {
        throw StateError('Location unavailable');
      }
      if (!_current(gen)) return;
      final reading = _latest, now = clock.wallTime;
      if (reading == null || reading.mocked || !reading.latitude.isFinite || !reading.longitude.isFinite ||
          reading.latitude.abs() > 90 || reading.longitude.abs() > 180 ||
          !reading.accuracyMeters.isFinite || reading.accuracyMeters < 0 || reading.accuracyMeters > 100 ||
          reading.capturedAt.isAfter(now) || now.difference(reading.capturedAt) > const Duration(seconds: 12) ||
          (_lastSent != null && !reading.capturedAt.isAfter(_lastSent!))) {
        _state = GuestShareState.waiting;
        _notify();
        return;
      }
      // Coarsen before it leaves the phone, not merely in the host UI.
      double coarse(double n) => (n * 10000).round() / 10000;
      await sendPosition(_sequence, coarse(reading.latitude), coarse(reading.longitude), reading.accuracyMeters);
      if (_current(gen)) {
        _lastSent = reading.capturedAt;
        _state = GuestShareState.sharing;
        _notify();
      }
    } catch (_) { if (_current(gen)) await stop(unavailable: true); }
    finally { _sending = false; }
  }

  /// Host snapshots may lag a request. Ignore pre-grant snapshots during
  /// start, and ignore earlier sequence snapshots after a fresh grant.
  void reconcile(CoordinationSnapshot? remote) {
    if (!active || remote == null) {
      if (remote == null && active) unawaited(stop(unavailable: true));
      return;
    }
    if (!remote.locationAllowed || remote.locationEpoch > _policyEpoch || (_granted && remote.sequence >= _sequence &&
        (!remote.sharing || remote.sequence != _sequence))) {
      unawaited(stop(unavailable: true));
    }
  }

  void setForeground(bool foreground) {
    _foreground = foreground;
    if (!foreground && active) unawaited(stop());
  }

  Future<void> stop({bool unavailable = false}) async {
    final hadGrant = _grantAttempted;
    ++_generation;
    _grantAttempted = false;
    _granted = false;
    _timer?.cancel(); _timer = null;
    _latest = null; _lastSent = null;
    final readings = _readings, services = _services;
    _readings = null; _services = null;
    _state = unavailable ? GuestShareState.unavailable : GuestShareState.off;
    _notify();
    Future<void> cleanup() async {
      try { await readings?.cancel(); } catch (_) {}
      try { await services?.cancel(); } catch (_) {}
    }
    // Issue revoke before waiting for local subscriptions; sequence prevents a
    // delayed in-flight start/update from reviving a revoked grant.
    Future<void> revoke() async {
      if (hadGrant) {
        try { await consent(++_sequence, false, null); } catch (_) { /* 20-second host lease. */ }
      }
    }
    final previous = _cleanup;
    _cleanup = Future.wait<void>([previous, cleanup(), revoke()]).then<void>((_) {});
    await _cleanup;
  }

  Future<void> close() async {
    _closed = true;
    await stop();
  }
}
