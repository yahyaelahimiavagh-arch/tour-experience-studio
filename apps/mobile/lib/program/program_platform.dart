import 'dart:async';
import 'dart:typed_data';
import 'package:flutter/services.dart';
import '../studio/audio_assets.dart';
import '../studio/pcm_deck_reader.dart';
import '../studio/studio_controller.dart';
import '../tour/tour_program_port.dart';
import 'pcm_wire.dart';

/// Explicit native source and sink; no microphone permission at construction.
/// Method names match the Android local source plugin. Other platforms and
/// missing plugin instances fail explicitly instead of selecting RTC audio.
class ProgramPlatform {
  const ProgramPlatform({
    this.methods = const MethodChannel('tes/program_audio'),
    this.events = const EventChannel('tes/program_frames'),
  });
  final MethodChannel methods;
  final EventChannel events;

  Future<void> startCapture() async {
    final profile = await methods.invokeMapMethod<String, dynamic>('startCapture');
    if (profile?['rate'] != 48000 || profile?['channels'] != 1 || profile?['bits'] != 16) {
      throw const FormatException('Unexpected native PCM capture profile');
    }
  }
  Stream<PcmPacket> frames() => events.receiveBroadcastStream().map((Object? event) {
    if (event is! Uint8List) throw const FormatException('Invalid native PCM packet');
    return PcmPacket.decode(event);
  });
  Future<void> stopCapture() => methods.invokeMethod<void>('stopCapture');
  Future<void> prepare(int generation) => methods.invokeMethod<void>('prepare', {'generation': generation});
  Future<int> push(int generation, Uint8List data) async {
    final accepted = await methods.invokeMethod<int>('push', {'generation': generation, 'pcm': data});
    if (accepted == null || accepted < -1 || accepted > data.length ~/ pcmBytes) {
      throw const FormatException('Invalid native queue response');
    }
    return accepted;
  }
  Future<void> commit(int generation, StudioControls controls) => methods.invokeMethod<void>('commit', {
    'generation': generation, 'micGain': controls.micGain,
    'soundtrackGain': controls.soundtrackGain, 'deckAGain': controls.deckAGain,
    'deckBGain': controls.deckBGain, 'duckGain': controls.duckGain,
    'ducking': controls.ducking, 'micMuted': controls.micMuted,
    'soundtrackMuted': controls.soundtrackMuted, 'crossfadeMs': controls.crossfadeMs,
  });
  Future<void> cancel(int generation) => methods.invokeMethod<void>('cancel', {'generation': generation});
  Future<void> startPlayback() async {
    final profile = await methods.invokeMapMethod<String, dynamic>('startPlayback');
    if (profile?['rate'] != 48000 || profile?['channels'] != 1 || profile?['bits'] != 16) {
      throw const FormatException('Unexpected native PCM playback profile');
    }
  }
  Future<void> enablePlayback(int generation, bool value) =>
    methods.invokeMethod<void>('enablePlayback', {'generation': generation, 'enabled': value});
  Future<bool> play(int generation, Uint8List pcm) async =>
    await methods.invokeMethod<bool>('play', {'generation': generation, 'pcm': pcm}) == true;
  Future<void> stopPlayback() => methods.invokeMethod<void>('stopPlayback');
}

/// One bounded producer per generation. Keep unaccepted frames in a small
/// pending batch until the native queue accepts them; never skip a file block.
/// All file I/O happens in Dart, outside the native media thread.
class _DeckFeed {
  _DeckFeed(this.generation, this.reader);
  final int generation;
  final PcmDeckReader reader;
  Uint8List _pending = Uint8List(0);
  int _readBlocks = 0;
  bool _busy = false, _closed = false;
  Future<void>? _operation;

  Future<void> fill(ProgramPlatform platform) {
    if (_busy || _closed) return Future<void>.value();
    _busy = true;
    return _operation = _fill(platform);
  }

  Future<void> _fill(ProgramPlatform platform) async {
    try {
      if (_pending.isEmpty && (!reader.ended || _readBlocks < 3)) {
        final buffer = BytesBuilder(copy: false);
        for (var i = 0; i < 5 && (!_closed && (!reader.ended || _readBlocks < 3)); i++) {
          final samples = await reader.read10ms();
          final bytes = Uint8List(pcmBytes);
          final view = ByteData.sublistView(bytes);
          for (var n = 0; n < pcmSamples; n++) { view.setInt16(n * 2, samples[n], Endian.little); }
          buffer.add(bytes);
          _readBlocks++;
        }
        _pending = buffer.takeBytes();
      }
      if (_closed || _pending.isEmpty) return;
      final accepted = await platform.push(generation, _pending);
      if (accepted == -1) {
        _closed = true; // Native retired the generation.
      } else if (accepted > 0) {
        _pending = Uint8List.sublistView(_pending, accepted * pcmBytes);
      }
    } finally {
      _busy = false;
      if (_closed) await reader.close();
    }
  }

  bool get done => _closed || (!_busy && reader.ended && _readBlocks >= 3 && _pending.isEmpty);
  Future<void> close() async {
    _closed = true;
    try { await _operation; } catch (_) { /* Retired feed. */ }
    await reader.close();
    _pending = Uint8List(0);
  }
}

/// Actual candidate source: ready only once a native typed capture starts
/// AND a correctly framed program block reaches Dart. This verifies the
/// local source interface, not audible output on another phone.
class NativePcmProgram implements TourProgramPort {
  NativePcmProgram(this.platform, {required this.onFrame, required this.onFailure});
  final ProgramPlatform platform;
  final void Function(PcmPacket) onFrame;
  final void Function() onFailure;
  final _clock = Stopwatch()..start();
  final Map<int, _DeckFeed> _feeds = {};
  StreamSubscription<PcmPacket>? _capture;
  Timer? _pump;
  int _generation = 0, _lastFrame = -10000;
  int? _preparedGeneration;
  bool _musicFaulted = false;
  bool _started = false, _closed = false, _pumping = false, _failed = false;
  bool get _captureHealthy => _started && !_closed && !_failed && _clock.elapsedMilliseconds - _lastFrame < 1000;
  @override
  bool get sourceReady => _captureHealthy && !_musicFaulted;

  Future<void> start() async {
    if (_closed || _started || _capture != null) throw StateError('Program source unavailable');
    final first = Completer<void>();
    _capture = platform.frames().listen((packet) {
      if (_closed || _failed) return;
      _lastFrame = _clock.elapsedMilliseconds;
      if (!first.isCompleted) first.complete();
      if (_started) onFrame(packet);
    }, onError: (Object error, StackTrace stack) {
      if (!first.isCompleted) first.completeError(StateError('Capture stream failed'));
      if (_started) _fail();
    }, onDone: () {
      if (!first.isCompleted) first.completeError(StateError('Capture ended'));
      if (_started) _fail();
    });
    // Handle an event error even before the start method reply completes.
    unawaited(first.future.catchError((Object _) {}));
    try {
      await platform.startCapture().timeout(const Duration(seconds: 5));
      await first.future.timeout(const Duration(seconds: 3));
      if (_closed) throw StateError('Capture cancelled');
      _started = true;
      _pump = Timer.periodic(const Duration(milliseconds: 30), (_) {
        if (!_captureHealthy) { _fail(); return; }
        unawaited(_fill());
      });
    } catch (_) { await close(); rethrow; }
  }

  void _fail() {
    if (_failed || _closed) return;
    _failed = true;
    onFailure();
    unawaited(close());
  }

  Future<void> _fill() async {
    if (_closed || _pumping) return;
    _pumping = true;
    try {
      for (final entry in _feeds.entries.toList()) {
        if (_closed || _feeds[entry.key] != entry.value) continue;
        await entry.value.fill(platform);
        if (entry.value.done && _feeds.remove(entry.key) != null) await entry.value.close();
      }
    } catch (_) {
      // Optional file I/O failure: stop the soundtrack, not guide narration.
      // If native cancellation cannot be confirmed, fail closed on all output.
      if (!_closed) {
        _musicFaulted = true;
        try { await cancel(_generation + 1); } catch (_) { _fail(); }
      }
    } finally { _pumping = false; }
  }

  @override
  Future<void> prepare(VerifiedAudioAsset asset, int generation) async {
    if (!sourceReady || generation <= _generation) throw const StudioUnavailable();
    _generation = generation;
    _preparedGeneration = null;
    // At most two feeds for the two native decks. Reject rather than buffer extra.
    if (_feeds.length >= 2) throw StateError('Prior transition in progress');
    final reader = await PcmDeckReader.open(asset);
    final feed = _DeckFeed(generation, reader);
    try {
      if (!sourceReady || generation != _generation) throw const StudioUnavailable();
      await platform.prepare(generation);
      if (!sourceReady || generation != _generation) throw const StudioUnavailable();
      await feed.fill(platform);
      if (!sourceReady || generation != _generation) throw const StudioUnavailable();
      _feeds[generation] = feed;
      _preparedGeneration = generation;
    } catch (_) { await feed.close(); rethrow; }
  }

  @override
  Future<void> commit(StudioControls controls, int generation) async {
    if (!sourceReady || generation != _generation || _preparedGeneration != generation) throw const StudioUnavailable();
    await platform.commit(generation, controls);
    if (_preparedGeneration == generation) _preparedGeneration = null;
  }

  @override
  Future<void> cancel(int generation) async {
    if (generation < _generation) return;
    _generation = generation;
    _preparedGeneration = null;
    final retired = _feeds.values.toList();
    _feeds.clear();
    try { if (!_closed) await platform.cancel(generation); }
    finally { for (final feed in retired) { await feed.close(); } }
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _started = false;
    _preparedGeneration = null;
    _pump?.cancel();
    final retired = _feeds.values.toList();
    _feeds.clear();
    try { await platform.stopCapture(); }
    catch (_) { /* Native lifecycle independently stops capture. */ }
    finally {
      await _capture?.cancel();
      for (final feed in retired) { await feed.close(); }
    }
  }
}

/// Sink permission generation: no queued network audio until authenticated
/// foreground listening; drop on busy, stale, duplicate or out-of-order data.
class NativePcmListener {
  NativePcmListener(this.platform, {required this.onFailure});
  final ProgramPlatform platform;
  final void Function() onFailure;
  final PcmSequenceGate _sequences = PcmSequenceGate();
  int _generation = 0;
  bool _started = false, _closed = false, _allowed = false, _ready = false, _busy = false;
  Future<void> start() async {
    try {
      await platform.startPlayback();
      if (_closed) { await platform.stopPlayback(); throw StateError('Listener closed'); }
      _started = true;
    } catch (_) { await close(); rethrow; }
  }
  void setAllowed(bool value) {
    if (!_started || _closed || _allowed == value) return;
    _allowed = value;
    _ready = false;
    final generation = ++_generation;
    unawaited(() async {
      try {
        await platform.enablePlayback(generation, value);
        if (!_closed && generation == _generation && value) _ready = true;
      } catch (_) { if (!_closed && generation == _generation) onFailure(); }
    }());
  }
  void receive(PcmPacket packet) {
    if (_closed || !_sequences.accept(packet.sequence) || !_ready || !_allowed || _busy) return;
    _busy = true;
    final generation = _generation;
    unawaited(() async {
      try { await platform.play(generation, packet.pcm); }
      catch (_) { if (!_closed && generation == _generation) onFailure(); }
      finally { _busy = false; }
    }());
  }
  Future<void> close() async {
    if (_closed) return;
    _closed = true; _ready = _allowed = false; ++_generation;
    try { await platform.stopPlayback(); } catch (_) {}
  }
}
