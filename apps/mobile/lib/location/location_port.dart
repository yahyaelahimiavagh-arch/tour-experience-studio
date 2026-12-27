/// Foreground-only platform boundary. Explicit director scene or guest consent adapter; no background API.
enum ForegroundPermission { denied, blocked, granted, unavailable }

class LocationReading {
  const LocationReading({required this.latitude, required this.longitude,
    required this.accuracyMeters, required this.capturedAt,
    this.mocked = false});
  final double latitude, longitude, accuracyMeters;
  final DateTime capturedAt;
  final bool mocked;
}

abstract interface class ForegroundLocationPort {
  Future<bool> serviceEnabled();
  Future<ForegroundPermission> checkPermission();
  Future<ForegroundPermission> requestPermission();
  Stream<LocationReading> readings();
  Stream<bool> serviceChanges();
}

abstract interface class SessionClock {
  int get elapsedMs;
  DateTime get wallTime;
}

class MonotonicSessionClock implements SessionClock {
  final Stopwatch _watch = Stopwatch()..start();
  @override
  int get elapsedMs => _watch.elapsedMilliseconds;
  @override
  DateTime get wallTime => DateTime.now();
}
