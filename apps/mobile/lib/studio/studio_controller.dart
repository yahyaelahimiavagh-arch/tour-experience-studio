import 'audio_assets.dart';

enum StudioDeck { a, b }

class StudioControls {
  StudioControls({
    this.micGain = 1.0,
    this.soundtrackGain = 0.7,
    this.deckAGain = 1.0,
    this.deckBGain = 1.0,
    this.duckGain = 0.22,
    this.ducking = true,
    this.micMuted = false,
    this.soundtrackMuted = false,
    this.crossfadeMs = 2500,
  }) {
    if (!_inRange(micGain, 0, 2) || !_inRange(soundtrackGain, 0, 1) ||
        !_inRange(deckAGain, 0, 1) || !_inRange(deckBGain, 0, 1) ||
        !_inRange(duckGain, 0, 1) || crossfadeMs < 0 || crossfadeMs > 60000) {
      throw ArgumentError('Invalid studio control value');
    }
  }
  final double micGain;
  final double soundtrackGain;
  final double deckAGain;
  final double deckBGain;
  final double duckGain;
  final bool ducking;
  final bool micMuted;
  final bool soundtrackMuted;
  final int crossfadeMs;

  static bool _inRange(double value, double minimum, double maximum) =>
      value.isFinite && value >= minimum && value <= maximum;

  StudioControls copyWith({
    double? micGain, double? soundtrackGain, double? deckAGain, double? deckBGain,
    double? duckGain, bool? ducking, bool? micMuted, bool? soundtrackMuted,
    int? crossfadeMs,
  }) => StudioControls(
    micGain: micGain ?? this.micGain, soundtrackGain: soundtrackGain ?? this.soundtrackGain,
    deckAGain: deckAGain ?? this.deckAGain, deckBGain: deckBGain ?? this.deckBGain,
    duckGain: duckGain ?? this.duckGain, ducking: ducking ?? this.ducking,
    micMuted: micMuted ?? this.micMuted, soundtrackMuted: soundtrackMuted ?? this.soundtrackMuted,
    crossfadeMs: crossfadeMs ?? this.crossfadeMs,
  );
}

/// Native room integration must provide one verified program track and
/// serialized controls at 10 ms boundaries. No implementation may declare
/// readiness merely because local playback or a microphone track exists.
abstract interface class LiveStudioPort {
  bool get programSourceReady;
  Future<void> configure(StudioControls controls);
  Future<void> loadDeck(StudioDeck deck, VerifiedAudioAsset asset);
  Future<void> crossfadeTo(StudioDeck deck, int durationMs);
  Future<void> stopSoundtrack();
}

class StudioUnavailable implements Exception {
  const StudioUnavailable();
}

/// Current production boundary is deliberately unbound. The real adapter
/// needs native WebRTC audio-source injection, not playing a local song.
class UnboundStudioPort implements LiveStudioPort {
  const UnboundStudioPort();
  @override
  bool get programSourceReady => false;
  @override
  Future<void> configure(StudioControls controls) async => throw const StudioUnavailable();
  @override
  Future<void> loadDeck(StudioDeck deck, VerifiedAudioAsset asset) async => throw const StudioUnavailable();
  @override
  Future<void> crossfadeTo(StudioDeck deck, int durationMs) async => throw const StudioUnavailable();
  @override
  Future<void> stopSoundtrack() async => throw const StudioUnavailable();
}

/// Calls must be serialized by UI/controller owner. Settings can be edited
/// while disconnected, but an on-air action requires an actual ready source.
class StudioController {
  StudioController({required this.store, required this.port});
  final AuthorizedAudioStore store;
  final LiveStudioPort port;
  StudioControls _controls = StudioControls();
  final Map<StudioDeck, AudioAsset> _decks = {};
  StudioControls get controls => _controls;
  bool get programReady => port.programSourceReady;
  Map<StudioDeck, AudioAsset> get loadedDecks => Map.unmodifiable(_decks);

  void _requireSource() {
    if (!programReady) throw const StudioUnavailable();
  }

  Future<void> configure(StudioControls controls) async {
    if (programReady) await port.configure(controls);
    // When disconnected this is a local draft, not an applied on-air setting.
    _controls = controls;
  }

  Future<void> load(StudioDeck deck, String assetId) async {
    _requireSource();
    final verified = await store.verify(assetId);
    await port.loadDeck(deck, verified);
    _decks[deck] = verified.metadata;
  }

  Future<void> transition(StudioDeck deck) async {
    _requireSource();
    if (!_decks.containsKey(deck)) throw StateError('Load an authorized asset first');
    await port.crossfadeTo(deck, controls.crossfadeMs);
  }

  Future<void> silenceSoundtrack() async {
    // Preserve a local silence preference even when the port is disconnected.
    // A ready adapter must silence the actual outbound track immediately.
    _controls = _controls.copyWith(soundtrackMuted: true);
    if (programReady) {
      await port.stopSoundtrack();
      await port.configure(_controls);
    }
  }
}
