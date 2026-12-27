import 'dart:async';
import 'dart:math' as math;

/// Raw report data is read only during extraction. Never export ICE
/// addresses, SDP, track identifiers, SSRCs, media contents or credentials.
class RtcNumericReport {
  const RtcNumericReport(this.id, this.type, this.values);
  final String id, type;
  final Map<dynamic, dynamic> values;
}

int? _counter(Object? value) {
  if (value is! num || !value.isFinite || value < 0 || value > 9007199254740991 ||
      value != value.roundToDouble()) return null;
  return value.toInt();
}
double? _secondsMs(Object? value) {
  if (value is! num || !value.isFinite || value < 0 || value > 60) return null;
  return value.toDouble() * 1000;
}

/// One inbound audio RTP stream only. The report ID stays private in memory
/// solely to prevent deltas across replacement streams.
class AudioRtpSnapshot {
  const AudioRtpSnapshot(this.streamKey, this.bytes, this.received, this.lost,
    this.jitterMs, this.roundTripMs);
  final String streamKey;
  final int? bytes, received, lost;
  final double? jitterMs, roundTripMs;

  static AudioRtpSnapshot? extract(Iterable<RtcNumericReport> reports) {
    final list = reports.toList(growable: false);
    final audio = list.where((r) => r.type == 'inbound-rtp' &&
      (r.values['kind'] ?? r.values['mediaType']) == 'audio').toList(growable: false);
    if (audio.length != 1) return null; // Unknown is not healthy.
    final stream = audio.single, values = stream.values;
    double? rtt;
    // Only the explicitly selected candidate pair; never read candidate
    // local/remote addresses or export any IDs.
    final transports = list.where((r) => r.type == 'transport' &&
      r.values['selectedCandidatePairId'] is String).toList(growable: false);
    if (transports.length == 1) {
      final pairId = transports.single.values['selectedCandidatePairId'];
      final pairs = list.where((r) => r.type == 'candidate-pair' &&
        r.id == pairId && r.values['state'] == 'succeeded').toList(growable: false);
      if (pairs.length == 1) rtt = _secondsMs(pairs.single.values['currentRoundTripTime']);
    }
    return AudioRtpSnapshot(stream.id, _counter(values['bytesReceived']),
      _counter(values['packetsReceived']), _counter(values['packetsLost']),
      _secondsMs(values['jitter']), rtt);
  }
}

class AudioInterval {
  const AudioInterval({this.rtpKbps, this.lossPercent, this.jitterMs, this.roundTripMs});
  final double? rtpKbps, lossPercent, jitterMs, roundTripMs;
  bool get hasData => rtpKbps != null || lossPercent != null || jitterMs != null || roundTripMs != null;
}

/// Bounded diagnostics, no persistence. Measured intervals use a monotonic
/// local stopwatch, never cross-device clock subtraction. RTT/jitter are
/// not end-to-end mouth-to-ear latency. Missing or reset counters stay null.
class AudioDiagnosticsWindow {
  AudioDiagnosticsWindow({this.capacity = 30}) {
    if (capacity < 1 || capacity > 120) throw ArgumentError('Invalid window size');
  }
  final int capacity;
  final List<AudioInterval> _intervals = [];
  AudioRtpSnapshot? _previous;
  int? _previousMs;
  List<AudioInterval> get intervals => List.unmodifiable(_intervals);
  int get samples => _intervals.where((i) => i.hasData).length;
  int get missing => _intervals.length - samples;
  AudioInterval? get last => _intervals.isEmpty ? null : _intervals.last;
  static int? _delta(int? a, int? b) => a == null || b == null || b < a ? null : b - a;

  AudioInterval observe(AudioRtpSnapshot? current, int nowMs) {
    final old = _previous, previousMs = _previousMs;
    double? bitrate, loss;
    final elapsed = previousMs == null ? null : nowMs - previousMs;
    if (current != null && old != null && current.streamKey == old.streamKey &&
        elapsed != null && elapsed >= 500 && elapsed <= 10000) {
      final bytes = _delta(old.bytes, current.bytes);
      final received = _delta(old.received, current.received);
      final lost = _delta(old.lost, current.lost);
      if (bytes != null && bytes > 0) bitrate = bytes * 8 / elapsed;
      if (received != null && lost != null && received + lost > 0) {
        loss = lost * 100 / (received + lost);
      }
    }
    final interval = AudioInterval(rtpKbps: bitrate, lossPercent: loss,
      jitterMs: current?.jitterMs, roundTripMs: current?.roundTripMs);
    _previous = current; _previousMs = nowMs;
    _intervals.add(interval);
    if (_intervals.length > capacity) _intervals.removeAt(0);
    return interval;
  }

  double? p95(double? Function(AudioInterval) select) {
    final values = _intervals.map(select).whereType<double>().toList()..sort();
    return values.isEmpty ? null : values[math.max(0, (values.length * .95).ceil() - 1)];
  }
  double? get jitterP95 => p95((s) => s.jitterMs);
  double? get rttP95 => p95((s) => s.roundTripMs);
  void clear() { _previous = null; _previousMs = null; _intervals.clear(); }
}

class AudioDiagnosticsSampler {
  AudioDiagnosticsSampler({required this.read, required this.onChange, int Function()? elapsedMs})
      : _now = elapsedMs ?? _monotonic();
  final Future<AudioRtpSnapshot?> Function() read;
  final void Function() onChange;
  final int Function() _now;
  final window = AudioDiagnosticsWindow();
  Timer? _timer;
  int _generation = 0;
  bool _running = false, _busy = false, _disposed = false;
  bool get running => _running;
  static int Function() _monotonic() {
    final watch = Stopwatch()..start();
    return () => watch.elapsedMilliseconds;
  }
  void start({bool autoSample = true}) {
    if (_disposed || _running) return;
    _running = true; _generation++; window.clear(); onChange();
    if (autoSample) {
      unawaited(sample());
      _timer = Timer.periodic(const Duration(seconds: 3), (_) => unawaited(sample()));
    }
  }

  Future<void> sample() async {
    if (!_running || _busy || _disposed) return;
    _busy = true;
    final generation = _generation;
    AudioRtpSnapshot? result;
    try { result = await read().timeout(const Duration(seconds: 2)); } catch (_) {}
    finally {
      _busy = false;
      if (_running && !_disposed && generation == _generation) {
        window.observe(result, _now());
        onChange();
      }
    }
  }

  void stop() {
    if (!_running) return;
    _running = false; _generation++;
    _timer?.cancel(); _timer = null;
    onChange();
  }
  void dispose() {
    _disposed = true; _running = false; _generation++;
    _timer?.cancel(); _timer = null; window.clear();
  }
}
