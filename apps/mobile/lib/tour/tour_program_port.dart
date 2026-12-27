import '../studio/audio_assets.dart';
import '../studio/studio_controller.dart';

/// Native adapter must bind to this very room's actual outgoing source.
/// Generation is monotonic per session: cancel(g) invalidates all older
/// preparations/queued commits and silences music without muting narration.
/// prepare must have NO audible side effects. commit must apply settings and
/// transition atomically at a media boundary only if its generation is valid.
/// Implementations must reject stale operations even when native replies race.
abstract interface class TourProgramPort {
  bool get sourceReady;
  Future<void> prepare(VerifiedAudioAsset asset, int generation);
  Future<void> commit(StudioControls controls, int generation);
  Future<void> cancel(int generation);
}

/// Current microphone-only WebRTC adapter cannot inject program PCM. Do not
/// substitute local speaker playback or another room's track.
class UnboundTourProgramPort implements TourProgramPort {
  const UnboundTourProgramPort();
  @override
  bool get sourceReady => false;
  @override
  Future<void> prepare(VerifiedAudioAsset asset, int generation) async => throw const StudioUnavailable();
  @override
  Future<void> commit(StudioControls controls, int generation) async => throw const StudioUnavailable();
  @override
  Future<void> cancel(int generation) async {}
}
