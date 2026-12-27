import 'dart:async';
import '../domain.dart';
import '../location/director_location_controller.dart';
import '../location/location_port.dart';
import '../routes/route_cue_preflight.dart';
import '../scenes/scene_engine.dart';
import '../studio/audio_assets.dart';
import '../studio/studio_controller.dart';
import 'live_route.dart';
import 'tour_program_port.dart';

enum TourCueResult { accepted, unavailable, expired, muted, failed, busy }

/// Session-owned director orchestration. The itinerary and narration do not
/// depend on optional music. Approval is exact, never automatic, and cannot
/// imply audible output until a real native source and physical proof exist.
class LiveTourController {
  LiveTourController({required this.publisher, required this.audio,
    required ForegroundLocationPort locationPort, required SessionClock clock,
    required this.program, required this.onChange, required this.failClosed}) {
    location = DirectorLocationController(role: SessionRole.director,
      engine: publisher.route.toView().createEngine(), port: locationPort, clock: clock);
    location.addListener(onChange);
  }
  final LiveRoutePublisher publisher;
  final AuthorizedAudioStore audio;
  final TourProgramPort program;
  final void Function() onChange, failClosed;
  late final DirectorLocationController location;
  StudioControls _controls = StudioControls();
  StudioControls get controls => _controls;
  bool _busy = false, _closed = false, _foreground = true, _faulted = false;
  int _generation = 0, _cancelling = 0;
  String? _acceptedStop;
  bool get busy => _busy || _cancelling > 0;
  bool get sourceReady => !_closed && !_faulted && program.sourceReady;
  String? get acceptedStop => _acceptedStop;
  bool get active => !_closed && _foreground;

  void configure(StudioControls controls) {
    if (!active || busy) return;
    // Controls are staged for next explicit cue; no implicit resume or
    // change to a live program source. Silence uses cancel(), not this draft.
    _controls = controls.copyWith(soundtrackMuted: _controls.soundtrackMuted);
    onChange();
  }
  void allowNextCue() {
    if (!active || busy) return;
    _controls = _controls.copyWith(soundtrackMuted: false);
    onChange();
  }
  void shareRoute(bool share) {
    if (!active) return;
    publisher.setShared(share);
    onChange();
  }
  void markCurrent(String stopId) {
    if (!active) return;
    publisher.markCurrent(stopId);
    onChange();
  }

  bool _eligible(int generation, SceneSuggestion cue) => active && sourceReady &&
    !_controls.soundtrackMuted && _generation == generation && identical(location.pending, cue);

  Future<TourCueResult> approve(SceneSuggestion cue) async {
    if (busy) return TourCueResult.busy;
    if (!active || !identical(location.pending, cue)) return TourCueResult.expired;
    if (_controls.soundtrackMuted) return TourCueResult.muted;
    if (!sourceReady) return TourCueResult.unavailable; // Leave exact cue pending.
    final generation = ++_generation;
    _busy = true;
    onChange();
    try {
      final verified = await verifyCandidateCue(route: publisher.route, suggestion: cue, audio: audio);
      if (!_eligible(generation, cue)) return TourCueResult.expired;
      await program.prepare(verified, generation).timeout(const Duration(seconds: 12));
      if (!_eligible(generation, cue)) {
        if (_generation == generation) await silence();
        return TourCueResult.expired;
      }
      // Recheck rights/identity/hash after native preparation and before
      // consuming the exact prompt. The port must pin the prepared bytes.
      await verifyCandidateCue(route: publisher.route, suggestion: cue, audio: audio);
      if (!_eligible(generation, cue) || location.approve(cue) == null) {
        if (_generation == generation) await silence();
        return TourCueResult.expired;
      }
      await program.commit(_controls, generation).timeout(const Duration(seconds: 5));
      if (!active || !sourceReady || _generation != generation) {
        if (_generation == generation) await silence();
        return TourCueResult.expired;
      }
      _acceptedStop = cue.scene.id;
      publisher.markCurrent(cue.scene.id);
      return TourCueResult.accepted;
    } catch (_) {
      if (_generation == generation && !_closed) await silence();
      return TourCueResult.failed;
    } finally {
      _busy = false;
      if (!_closed) onChange();
    }
  }

  Future<void> _cancelProgram() async {
    final generation = ++_generation;
    _cancelling++;
    _acceptedStop = null;
    _controls = _controls.copyWith(soundtrackMuted: true);
    if (!_closed) onChange();
    try {
      await program.cancel(generation).timeout(const Duration(seconds: 3));
    } catch (_) {
      _faulted = true;
      // An adapter that cannot confirm silence must lose outgoing permission.
      failClosed();
    } finally {
      _cancelling--;
      if (!_closed) onChange();
    }
  }
  Future<void> silence() => _cancelProgram();

  void foreground(bool foreground, {bool inactive = false}) {
    if (_closed) return;
    _foreground = foreground;
    if (foreground) {
      location.setForeground(true);
    } else {
      if (inactive) { location.onInactive(); } else { location.setForeground(false); }
      // Do not broadcast an old itinerary on resume without fresh consent.
      publisher.setShared(false);
      unawaited(_cancelProgram());
    }
    onChange();
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    publisher.close();
    location.removeListener(onChange);
    location.dispose();
    await _cancelProgram();
  }
}
