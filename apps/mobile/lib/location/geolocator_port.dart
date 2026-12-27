import 'package:geolocator/geolocator.dart';
import 'location_port.dart';

/// Only called after explicit foreground opt-in. No service credentials; the port itself never uploads.
/// Native manifest/Info.plist permissions are deferred to final runners.
class GeolocatorPort implements ForegroundLocationPort {
  const GeolocatorPort();

  ForegroundPermission _permission(LocationPermission result) => switch (result) {
    LocationPermission.always || LocationPermission.whileInUse =>
      ForegroundPermission.granted,
    LocationPermission.denied => ForegroundPermission.denied,
    LocationPermission.deniedForever => ForegroundPermission.blocked,
    _ => ForegroundPermission.unavailable,
  };

  @override
  Future<bool> serviceEnabled() => Geolocator.isLocationServiceEnabled();
  @override
  Future<ForegroundPermission> checkPermission() async =>
      _permission(await Geolocator.checkPermission());
  @override
  Future<ForegroundPermission> requestPermission() async =>
      _permission(await Geolocator.requestPermission());

  @override
  Stream<LocationReading> readings() => Geolocator.getPositionStream(
    locationSettings: const LocationSettings(
      accuracy: LocationAccuracy.high,
      distanceFilter: 0,
    ),
  ).map((position) => LocationReading(
    latitude: position.latitude, longitude: position.longitude,
    accuracyMeters: position.accuracy, capturedAt: position.timestamp,
    mocked: position.isMocked,
  ));

  @override
  Stream<bool> serviceChanges() => Geolocator.getServiceStatusStream()
      .map((status) => status == ServiceStatus.enabled);
}
