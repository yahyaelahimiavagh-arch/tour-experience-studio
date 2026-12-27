import '../scenes/scene_engine.dart';
import '../studio/audio_assets.dart';
import 'route_manifest.dart';

/// Before consuming a live suggestion, resolve against the immutable route
/// revision, then recheck the exact local asset. This does not grant session
/// authority or start playback. Caller must still approve the exact current
/// prompt after async verification and require a ready outbound source.
Future<VerifiedAudioAsset> verifyCandidateCue({
  required RouteManifest route,
  required SceneSuggestion suggestion,
  required AuthorizedAudioStore audio,
}) async {
  if (suggestion.routeId != route.id || suggestion.routeVersion != route.version) {
    throw const FormatException('Cue route revision mismatch');
  }
  for (final stop in route.stops) {
    if (stop.id != suggestion.scene.id) continue;
    final ref = stop.soundtrack;
    if (ref == null || ref.assetId != suggestion.scene.assetId) {
      throw const FormatException('Cue soundtrack mismatch');
    }
    final verified = await audio.verify(ref.assetId);
    if (verified.metadata.sha256Hex != ref.sha256Hex) {
      throw const FormatException('Cue soundtrack hash mismatch');
    }
    return verified;
  }
  throw const FormatException('Cue stop not in route');
}

/// Local advisory check only, tied to the selected immutable revision. It
/// never grants live approval or retains file handles, assets, paths or audio.
class RouteAudioPreflight {
  const RouteAudioPreflight({required this.routeId, required this.routeVersion,
    required this.narrationStops, required this.verifiedStops, required this.unavailableStops});
  final String routeId;
  final int routeVersion, narrationStops, verifiedStops, unavailableStops;
  int get configuredStops => verifiedStops + unavailableStops;
  bool appliesTo(RouteManifest route) => routeId == route.id && routeVersion == route.version;
}

/// Verify each distinct asset at most once per explicit route selection.
/// No media playback, permissions, downloads or background work. The live
/// controller must repeat rights/hash verification at actual cue approval.
Future<RouteAudioPreflight> inspectRouteAudio(RouteManifest route, AuthorizedAudioStore audio,
    {bool Function()? stillAllowed}) async {
  final hashes = <String, String?>{};
  var narration = 0, verified = 0, unavailable = 0;
  void check() {
    if (stillAllowed?.call() == false) throw StateError('Route inspection cancelled');
  }
  for (final stop in route.stops) {
    check();
    final ref = stop.soundtrack;
    if (ref == null) { narration++; continue; }
    if (!hashes.containsKey(ref.assetId)) {
      try { hashes[ref.assetId] = (await audio.verify(ref.assetId)).metadata.sha256Hex; }
      catch (_) { hashes[ref.assetId] = null; }
      check();
    }
    if (hashes[ref.assetId] == ref.sha256Hex) { verified++; }
    else { unavailable++; }
  }
  return RouteAudioPreflight(routeId: route.id, routeVersion: route.version,
    narrationStops: narration, verifiedStops: verified, unavailableStops: unavailable);
}
