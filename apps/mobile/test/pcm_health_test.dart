import 'dart:async';
import 'dart:typed_data';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tour_experience_studio/dev/room_session_screen.dart';
import 'package:tour_experience_studio/program/pcm_health.dart';
import 'package:tour_experience_studio/program/pcm_wire.dart';
import 'package:tour_experience_studio/program/program_platform.dart';
import 'package:tour_experience_studio/visual/voice_priority.dart';
import 'pcm_program_test.dart' show FakePlatform;

class RefusingPlatform extends FakePlatform {
  @override
  Future<bool> play(int generation, Uint8List pcm) async => false;
}

class SlowStopPlatform extends FakePlatform {
  final stopGate = Completer<void>();
  @override
  Future<void> stopPlayback() async {
    await stopGate.future;
    await super.stopPlayback();
  }
}

Future<void> settle() => Future<void>.delayed(Duration.zero);
PcmPacket frame(int sequence) => PcmPacket(sequence, Uint8List(pcmBytes));

void main() {
  test('receiver counts wrap gaps and local drops; mute starts a fresh interval', () {
    final meter = PcmReceiveMeter()..activate(0);
    meter.packet(0xfffffffe);
    meter.queued(100);
    meter.packet(0xffffffff);
    meter.packet(2); // 0 and 1 not seen.
    meter.late();
    meter.drop();
    final sample = meter.sample(1000);
    expect(sample.received, 3);
    expect(sample.gaps, 2);
    expect(sample.late, 1);
    expect(sample.localDrops, 1);
    expect(sample.queued, 1);
    expect(sample.flow, PcmFlow.degraded);
    meter.deactivate();
    meter.packet(100);
    expect(meter.sample(9000).flow, PcmFlow.paused);
    meter.activate(9000);
    meter.packet(99999);
    meter.queued(9990);
    final reset = meter.sample(10000);
    expect(reset.gaps, 0);
    expect(reset.late, 0);
    expect(reset.flow, PcmFlow.flowing);
  });

  test('receiver caps huge sequence gaps and stall follows queue progress not traffic', () {
    final meter = PcmReceiveMeter()..activate(0);
    meter.packet(1);
    meter.packet(0x7fffffff);
    meter.drop();
    final stalled = meter.sample(2000);
    expect(stalled.gaps, 1000);
    expect(stalled.flow, PcmFlow.stalled);
    expect(stalled.noQueueMs, pcmStallMs);
    meter.packet(0x80000000);
    meter.queued(2050);
    final recovered = meter.sample(2200);
    expect(recovered.flow, PcmFlow.flowing);
    expect(recovered.noQueueMs, 150);
    expect(meter.sample(40000).noQueueMs, pcmNoProgressMs);
  });

  test('sender reports pressure but never claims delivery; expires bounded buckets', () {
    final meter = PcmSendMeter();
    for (var i = 0; i < 100; i++) {
      meter.attempt(1000);
      meter.result(1000, submitted: i >= 15);
    }
    final severe = meter.snapshot(1500);
    expect(severe.attempted, 100);
    expect(severe.submitted, 85);
    expect(severe.dropped, 15);
    expect(severe.health, VoiceHealth.severe);
    expect(meter.snapshot(5000).attempted, 0);
    meter.reset();
    for (var i = 0; i < 100; i++) {
      meter.attempt(5000);
      meter.result(5000, submitted: i >= 5);
    }
    expect(meter.snapshot(5500).health, VoiceHealth.degraded);
    meter.reset();
    for (var i = 0; i < 100; i++) {
      meter.attempt(6000);
      meter.result(6000, submitted: true);
    }
    expect(meter.snapshot(6500).health, VoiceHealth.unknown);
  });

  test('send deadline and exact backlog cap reject stale and invalid data', () {
    bool allowed(int now, int pending) => pcmMaySubmit(queuedAt: 100,
      now: now, queuedBytes: pending, packetBytes: pcmPacketBytes);
    expect(allowed(140, 2 * pcmPacketBytes), true);
    expect(allowed(141, 0), false);
    expect(allowed(120, 2 * pcmPacketBytes + 1), false);
    expect(allowed(99, 0), false);
    expect(allowed(100, -1), false);
  });

  test('stall refresh once, recover only through queue progress, terminal at 12s', () async {
    final platform = FakePlatform();
    var now = 0, stalls = 0, failures = 0;
    final listener = NativePcmListener(platform, elapsedMs: () => now,
      onStall: () => stalls++, onFailure: () => failures++);
    try {
      await listener.start();
      listener.setAllowed(true);
      await settle();
      now = 2000;
      listener.checkProgress();
      expect(stalls, 1);
      now = 3000;
      listener.checkProgress();
      expect(stalls, 1);
      listener.receive(frame(1));
      await settle();
      now = 3100;
      listener.checkProgress();
      expect(listener.health.flow, PcmFlow.flowing);
      now = 5100;
      listener.checkProgress();
      expect(stalls, 2);
      // Intentional mute must not cause a watchdog disconnect.
      listener.setAllowed(false);
      now = 20000;
      listener.checkProgress();
      expect(failures, 0);
      expect(listener.health.flow, PcmFlow.paused);
      listener.setAllowed(true);
      await settle();
      now += pcmNoProgressMs;
      listener.checkProgress();
      expect(failures, 1);
      expect(listener.health.failure, PcmFailure.noProgress);
      listener.checkProgress();
      expect(failures, 1);
    } finally { await listener.close(); await platform.stream.close(); }
  });

  test('native queue refusal is not a successful decode or playback', () async {
    final platform = RefusingPlatform();
    var now = 0;
    final listener = NativePcmListener(platform, elapsedMs: () => now, onFailure: () {});
    try {
      await listener.start();
      listener.setAllowed(true);
      await settle();
      for (var i = 1; i <= 20; i++) {
        listener.receive(frame(i)); await settle();
      }
      now = 2000;
      listener.checkProgress();
      expect(listener.health.received, 20);
      expect(listener.health.queued, 0);
      expect(listener.health.localDrops, 20);
      expect(listener.health.flow, PcmFlow.stalled);
    } finally { await listener.close(); await platform.stream.close(); }
  });

  test('late queue result across mute epoch cannot count as resumed progress', () async {
    final platform = FakePlatform()..playGate = Completer<void>();
    var now = 0;
    final listener = NativePcmListener(platform, elapsedMs: () => now, onFailure: () {});
    try {
      await listener.start();
      listener.setAllowed(true); await settle();
      listener.receive(frame(1));
      listener.setAllowed(false); await settle();
      listener.setAllowed(true); await settle();
      platform.playGate!.complete(); await settle();
      now = 2000; listener.checkProgress();
      expect(listener.health.queued, 0);
      expect(listener.health.flow, PcmFlow.stalled);
      listener.receive(frame(2)); await settle();
      now = 2100; listener.checkProgress();
      expect(listener.health.queued, 1);
      expect(listener.health.flow, PcmFlow.flowing);
    } finally { await listener.close(); await platform.stream.close(); }
  });

  test('concurrent close awaits same native stop; late frames cannot restart', () async {
    final platform = SlowStopPlatform();
    final listener = NativePcmListener(platform, onFailure: () {});
    await listener.start();
    listener.setAllowed(true); await settle();
    final first = listener.close(), second = listener.close();
    expect(identical(first, second), true);
    listener.setAllowed(true);
    listener.receive(frame(1));
    expect(platform.played, 0);
    expect(platform.playbackStops, 0);
    platform.stopGate.complete();
    await Future.wait([first, second]);
    expect(platform.playbackStops, 1);
    await platform.stream.close();
  });

  testWidgets('program panel distinguishes queue admission from audible output', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: ProgramFlowPanel(
      snapshot: PcmReceiveSnapshot(PcmFlow.stalled, received: 5, localDrops: 5, intervalMs: 1000),
    ))));
    expect(find.textContaining('Program stalled'), findsOneWidget);
    expect(find.textContaining('Queue admission is not audible playback'), findsOneWidget);
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: ProgramFlowPanel(
      snapshot: PcmReceiveSnapshot(PcmFlow.paused), failure: PcmFailure.connectionTimeout,
    ))));
    expect(find.text('Connection timed out. Reconnect explicitly.'), findsOneWidget);
  });
}
