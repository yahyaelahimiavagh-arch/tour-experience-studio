/// Explicitly allowlisted, read-only guest route description. No media file
/// references, license paperwork, trigger rules, session credentials, or
/// director/guest live positions. Transport/guest consent is future work.
class GuestStopContext {
  const GuestStopContext({required this.id, required this.title,
    required this.note, required this.latitude, required this.longitude});
  final String id, title, note;
  final double latitude, longitude;
  Map<String, Object> toJson() => {
    'id': id, 'title': title, 'note': note, 'lat': latitude, 'lon': longitude,
  };
}
class GuestRouteContext {
  GuestRouteContext({required this.routeId, required this.routeVersion,
    required this.title, required Iterable<GuestStopContext> stops})
      : stops = List<GuestStopContext>.unmodifiable(stops);
  final String routeId, title;
  final int routeVersion;
  final List<GuestStopContext> stops;
  Map<String, Object> toJson() => {
    'schema': 1, 'routeId': routeId, 'routeVersion': routeVersion, 'title': title,
    'stops': stops.map((s) => s.toJson()).toList(growable: false),
  };
}
