import '../visual/voice_priority.dart';

/// Source-level operational indicators, not network loss, audible playback,
/// jitter, RTT or mouth-to-ear latency measurements. No identifiers/history.
enum PcmFlow { paused, waiting, flowing, degraded, stalled, failed }
enum PcmFailure { nativeSink, noProgress, connectionEnded, connectionTimeout, statusUnavailable }

class PcmReceiveSnapshot {
  const PcmReceiveSnapshot(this.flow, {this.received = 0, this.gaps = 0,
    this.late = 0, this.queued = 0, this.localDrops = 0, this.intervalMs = 0,
    this.noQueueMs = 0, this.failure});
  final PcmFlow flow;
  final int received, gaps, late, queued, localDrops, intervalMs, noQueueMs;
  final PcmFailure? failure;
}

const pcmStallMs = 2000;
const pcmNoProgressMs = 12000;
const pcmConnectTimeoutMs = 15000;
const pcmSendMaxAgeMs = 40;
const pcmMaxBufferedPackets = 3;

int _bounded(int n, int max) => n < 0 ? 0 : n > max ? max : n;

int Function() pcmMonotonicClock() {
  final stopwatch = Stopwatch()..start();
  return () => stopwatch.elapsedMilliseconds;
}

/// One interval and one most recent queue-admission timestamp. Reset exactly
/// when receive authorization changes; never count intended mute gaps as loss.
class PcmReceiveMeter {
  int? _since, _intervalStart, _lastQueued, _sequence;
  int _received = 0, _gaps = 0, _late = 0, _queued = 0, _drops = 0;
  bool _everQueued = false;

  void activate(int now) {
    deactivate();
    _since = _intervalStart = now;
  }

  void deactivate() {
    _since = _intervalStart = _lastQueued = _sequence = null;
    _everQueued = false;
    _clearInterval();
  }

  void _clearInterval() { _received = _gaps = _late = _queued = _drops = 0; }

  void packet(int sequence) {
    if (_since == null) return;
    final previous = _sequence;
    if (previous != null) {
      final delta = (sequence - previous) & 0xffffffff;
      // The separate sequence gate admits only forward sequence values.
      if (delta == 0 || delta >= 0x80000000) { late(); return; }
      _gaps = _bounded(_gaps + _bounded(delta - 1, 1000), 65535);
    }
    _sequence = sequence;
    _received = _bounded(_received + 1, 65535);
  }

  void late() { if (_since != null) _late = _bounded(_late + 1, 65535); }
  void drop() { if (_since != null) _drops = _bounded(_drops + 1, 65535); }
  void queued(int now) {
    if (_since == null) return;
    _queued = _bounded(_queued + 1, 65535);
    _lastQueued = now;
    _everQueued = true;
  }

  PcmReceiveSnapshot sample(int now) {
    final start = _intervalStart, since = _since;
    if (start == null || since == null) return const PcmReceiveSnapshot(PcmFlow.paused);
    final noQueue = _bounded(now - (_lastQueued ?? since), pcmNoProgressMs);
    final elapsed = _bounded(now - start, 60000);
    final total = _received + _gaps;
    // A gap includes capture/sender skips and network loss; not pure loss.
    final pressure = (total >= 20 && _gaps * 100 >= total * 5) ||
      (_received >= 20 && (_drops + _late) * 100 >= _received * 5);
    final flow = noQueue >= pcmStallMs ? PcmFlow.stalled :
      !_everQueued ? PcmFlow.waiting :
      pressure || noQueue >= 500 ? PcmFlow.degraded : PcmFlow.flowing;
    final snapshot = PcmReceiveSnapshot(flow, received: _received, gaps: _gaps,
      late: _late, queued: _queued, localDrops: _drops,
      intervalMs: elapsed, noQueueMs: noQueue);
    _clearInterval();
    _intervalStart = now;
    return snapshot;
  }
}

class PcmSendSnapshot {
  const PcmSendSnapshot(this.attempted, this.submitted, this.dropped);
  final int attempted, submitted, dropped;

  /// Local congestion may warn/suspend visuals, but no delivery feedback
  /// exists yet, so clear local send counters never assert healthy voice.
  VoiceHealth get health {
    if (attempted < 20) return VoiceHealth.unknown;
    if (dropped * 100 >= attempted * 15) return VoiceHealth.severe;
    if (dropped * 100 >= attempted * 5) return VoiceHealth.degraded;
    return VoiceHealth.unknown;
  }
}

class _SendBucket {
  int second = -1, attempted = 0, submitted = 0, dropped = 0;
  void reset(int value) { second = value; attempted = submitted = dropped = 0; }
}

/// Four fixed one-second buckets, no packet retention or identifiers.
class PcmSendMeter {
  final _buckets = List.generate(4, (_) => _SendBucket());
  _SendBucket _bucket(int now) {
    final second = now ~/ 1000;
    final bucket = _buckets[second % _buckets.length];
    if (bucket.second != second) bucket.reset(second);
    return bucket;
  }
  void attempt(int now) {
    final b = _bucket(now);
    b.attempted = _bounded(b.attempted + 1, 65535);
  }
  void result(int now, {required bool submitted}) {
    final b = _bucket(now);
    if (submitted) { b.submitted = _bounded(b.submitted + 1, 65535); }
    else { b.dropped = _bounded(b.dropped + 1, 65535); }
  }
  PcmSendSnapshot snapshot(int now) {
    final second = now ~/ 1000;
    var attempts = 0, submitted = 0, dropped = 0;
    for (final b in _buckets) {
      if (b.second < 0 || second - b.second < 0 || second - b.second >= _buckets.length) continue;
      attempts += b.attempted; submitted += b.submitted; dropped += b.dropped;
    }
    return PcmSendSnapshot(attempts, submitted, dropped);
  }
  void reset() { for (final b in _buckets) { b.reset(-1); } }
}

/// No stale frames or backlog growth after mute/leave/connection generation
/// changes. An already-submitted native send cannot be recalled.
bool pcmMaySubmit({required int queuedAt, required int now,
    required int queuedBytes, required int packetBytes}) =>
  now >= queuedAt && now - queuedAt <= pcmSendMaxAgeMs &&
  queuedBytes >= 0 && packetBytes > 0 &&
  queuedBytes <= (pcmMaxBufferedPackets - 1) * packetBytes;
