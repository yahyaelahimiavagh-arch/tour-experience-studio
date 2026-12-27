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
