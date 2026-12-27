import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:tour_experience_studio/pilot/audio_diagnostics.dart';

AudioRtpSnapshot snapshot(int bytes, int received, int lost, {String stream = 'private', double? jitter, double? rtt}) =>
  AudioRtpSnapshot(stream, bytes, received, lost, jitter, rtt);

void main() {
  test('only one audio stream and explicitly selected successful ICE pair', () {
    const audio = RtcNumericReport('a', 'inbound-rtp', {'kind': 'audio', 'bytesReceived': 3000,
      'packetsReceived': 50, 'packetsLost': 2, 'jitter': .02, 'ssrc': 12345});
    const video = RtcNumericReport('v', 'inbound-rtp', {'kind': 'video', 'bytesReceived': 999999});
    const transport = RtcNumericReport('t', 'transport', {'selectedCandidatePairId': 'p'});
    const selected = RtcNumericReport('p', 'candidate-pair', {'state': 'succeeded', 'currentRoundTripTime': .12, 'address': 'private'});
    const other = RtcNumericReport('x', 'candidate-pair', {'state': 'succeeded', 'currentRoundTripTime': .99});
    final result = AudioRtpSnapshot.extract([audio, video, transport, selected, other])!;
    expect(result.bytes, 3000);
    expect(result.received, 50);
    expect(result.lost, 2);
    expect(result.jitterMs, 20);
    expect(result.roundTripMs, 120);
    expect(AudioRtpSnapshot.extract([audio, other])!.roundTripMs, isNull);
    expect(AudioRtpSnapshot.extract([video]), isNull);
    expect(AudioRtpSnapshot.extract([audio, audio]), isNull);
  });

  test('malformed counters and metrics remain unavailable', () {
    const raw = RtcNumericReport('a', 'inbound-rtp', {'mediaType': 'audio', 'bytesReceived': -1,
      'packetsReceived': 1.5, 'packetsLost': '5', 'jitter': double.infinity});
    final result = AudioRtpSnapshot.extract([raw])!;
    expect([result.bytes, result.received, result.lost, result.jitterMs, result.roundTripMs], everyElement(isNull));
  });

  test('delta rate and loss, zero traffic, resets, stream replacement and long gap', () {
    final w = AudioDiagnosticsWindow();
    expect(w.observe(snapshot(1000, 10, 0), 0).hasData, false);
    final measured = w.observe(snapshot(13000, 100, 10), 3000);
    expect(measured.rtpKbps, 32);
    expect(measured.lossPercent, 10);
    expect(w.observe(snapshot(13000, 100, 10), 6000).hasData, false);
    expect(w.observe(snapshot(2, 1, 0), 9000).hasData, false);
    expect(w.observe(snapshot(300, 100, 0, stream: 'new'), 12000).hasData, false);
    expect(w.observe(snapshot(600, 200, 1, stream: 'new'), 50000).hasData, false);
    expect(w.observe(null, 53000).hasData, false);
    expect(w.observe(snapshot(900, 300, 2, stream: 'new'), 56000).hasData, false);
  });

  test('bounded samples, p95 and clear', () {
    final w = AudioDiagnosticsWindow(capacity: 3);
    for (var i = 0; i < 5; i++) { w.observe(snapshot(i, i, 0, jitter: i.toDouble()), i * 3000); }
    expect(w.intervals.length, 3);
    expect(w.jitterP95, 4);
    expect(w.rttP95, isNull);
    w.clear();
    expect(w.samples, 0);
    expect(w.last, isNull);
  });

  test('late sample after stop/restart does not populate new window', () async {
    final read = Completer<AudioRtpSnapshot?>();
    var changes = 0;
    final sampler = AudioDiagnosticsSampler(read: () => read.future, onChange: () => changes++, elapsedMs: () => 3000);
    sampler.start(autoSample: false);
    final pending = sampler.sample();
    sampler.stop();
    sampler.start(autoSample: false);
    read.complete(snapshot(100, 50, 0, jitter: 5));
    await pending;
    expect(sampler.window.last, isNull);
    await sampler.sample();
    expect(sampler.window.jitterP95, 5);
    expect(changes, 4);
    sampler.dispose();
    expect(sampler.window.last, isNull);
  });
}
