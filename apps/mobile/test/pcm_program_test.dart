import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:tour_experience_studio/domain.dart';
import 'package:tour_experience_studio/program/pcm_wire.dart';
import 'package:tour_experience_studio/program/program_platform.dart';
import 'package:tour_experience_studio/session/lan_room_protocol.dart';
import 'package:tour_experience_studio/session/room_authority.dart';
import 'package:tour_experience_studio/studio/audio_assets.dart';
import 'package:tour_experience_studio/studio/studio_controller.dart';
import 'audio_assets_test.dart' show wavFixture;
import 'lan_room_protocol_test.dart' show FakeMedia;

class FakePlatform extends ProgramPlatform {
  final stream = StreamController<PcmPacket>.broadcast(sync: true);
  int captureStarts = 0, captureStops = 0, playbackStarts = 0, playbackStops = 0;
  int nativeGeneration = 0, enabledGeneration = 0, prepared = 0, committed = 0, cancelled = 0;
  int pushed = 0, played = 0;
  bool enabled = false;
  bool emitFirst = true;
  Completer<void>? playGate;
  final List<int> pushGenerations = [];
  @override
  Stream<PcmPacket> frames() => stream.stream;
  @override
  Future<void> startCapture() async {
    captureStarts++;
    if (emitFirst) stream.add(PcmPacket(1, Uint8List(pcmBytes)));
  }
  @override
  Future<void> stopCapture() async { captureStops++; }
  @override
  Future<void> prepare(int generation) async { nativeGeneration = generation; prepared++; }
  @override
  Future<int> push(int generation, Uint8List data) async {
    pushGenerations.add(generation);
    if (nativeGeneration != generation) return -1;
    expect(data.length % pcmBytes, 0);
    final count = data.length ~/ pcmBytes;
    pushed += count;
    return count;
  }
  @override
  Future<void> commit(int generation, StudioControls controls) async {
    expect(generation, nativeGeneration);
    expect(pushed, greaterThanOrEqualTo(3));
    committed++;
  }
  @override
  Future<void> cancel(int generation) async { nativeGeneration = generation; cancelled++; }
  @override
  Future<void> startPlayback() async { playbackStarts++; }
  @override
  Future<void> enablePlayback(int generation, bool value) async {
    if (generation > enabledGeneration) { enabledGeneration = generation; enabled = value; }
  }
  @override
  Future<bool> play(int generation, Uint8List pcm) async {
    if (!enabled || enabledGeneration != generation) return false;
    played++;
    await playGate?.future;
    return true;
  }
  @override
  Future<void> stopPlayback() async { playbackStops++; enabled = false; }
}

String sdp() => 'v=0\r\na=fingerprint:sha-256 ${List.filled(32, 'AB').join(':')}\r\n'
  'm=application 9 UDP/DTLS/SCTP webrtc-datachannel\r\na=sctp-port:5000\r\n';

void main() {
  test('fixed PCM packet preserves bytes, rejects malformed and oversized packets', () {
    final samples = Uint8List(pcmBytes);
    samples[0] = 42; samples[959] = 255;
    final wire = PcmPacket(0xffffffff, samples).encode();
    expect(wire.length, pcmPacketBytes);
    expect(PcmPacket.decode(wire).sequence, 0xffffffff);
    expect(PcmPacket.decode(wire).pcm, samples);
    expect(() => PcmPacket.decode(Uint8List(pcmPacketBytes)), throwsFormatException);
    expect(() => PcmPacket.decode(Uint8List(pcmPacketBytes + 1)), throwsFormatException);
    expect(() => PcmPacket(-1, samples).encode(), throwsFormatException);
  });

  test('unordered sequence gate rejects duplicate/backward, handles wrap and gaps', () {
    final gate = PcmSequenceGate();
    expect(gate.accept(0xfffffffe), true);
    expect(gate.accept(0xffffffff), true);
    expect(gate.accept(0), true);
    expect(gate.accept(3), true);
    expect(gate.accept(3), false);
    expect(gate.accept(2), false);
    expect(gate.accept(-1), false);
  });

  test('data-only DTLS SDP rejects audio and insecure/invalid descriptions', () {
    requirePcmDataSdp(sdp());
    for (final rejected in [
      sdp().replaceFirst('UDP/DTLS/SCTP', 'UDP/SCTP'),
      sdp().replaceFirst('a=sctp-port:5000', 'a=sctp-port:0'),
      sdp().replaceFirst('sha-256', 'sha-1'),
      sdp() + 'm=audio 0 UDP/TLS/RTP/SAVPF 111\r\n',
      sdp() + 'm=application 9 UDP/DTLS/SCTP webrtc-datachannel\r\n',
    ]) {
      expect(() => requirePcmDataSdp(rejected), throwsFormatException);
    }
  });

  test('PCM room mode explicitly negotiated before membership; no implicit RTP fallback', () async {
    final media = FakeMedia(), authority = RoomAuthority(capacity: 2);
    final server = await LanRoomServer.start(address: InternetAddress.loopbackIPv4,
      authority: authority, media: media, onChange: () {}, allowLoopback: true,
      audioMode: RoomAudioMode.pcmProgram);
    final client = LanRoomClient(RoomInvite.parse(server.invite.toString(), allowLoopback: true));
    try {
      await expectLater(client.join(), throwsA(isA<RoomFault>().having((f) => f.status, 'status', 400)));
      expect(authority.guests, isEmpty);
      final result = await client.join(audioMode: RoomAudioMode.pcmProgram);
      expect(authority.canStream(result.credentials.memberId), false);
      await client.answer(result.credentials, 'synthetic');
      expect(authority.canStream(result.credentials.memberId), false);
      // Synthetic connection state only; not actual RTP/data channel delivery.
      authority.setConnection(result.credentials.memberId, ConnectionStatus.connected);
      expect(authority.canStream(result.credentials.memberId), true);
      authority.setMuted(true);
      expect(authority.canStream(result.credentials.memberId), false);
      authority.setMuted(false);
      await client.leave(result.credentials);
      expect(authority.canStream(result.credentials.memberId), false);
    } finally { client.close(); await server.close(); }
  });

  test('native source readiness requires typed first frame; prepare/commit exact cue and cancel', () async {
    final temp = await Directory.systemTemp.createTemp('tes-pcm-');
    final platform = FakePlatform();
    var output = 0, failures = 0;
    final source = NativePcmProgram(platform, onFrame: (_) => output++, onFailure: () => failures++);
    try {
      expect(source.sourceReady, false);
      await source.start();
      expect(source.sourceReady, true);
      platform.stream.add(PcmPacket(2, Uint8List(pcmBytes)));
      expect(output, 1);
      final store = AuthorizedAudioStore(temp);
      final bytes = wavFixture(frames: 480); // A short cue gets silent preroll padding.
      final asset = await store.importWavStream(source: () => Stream.value(bytes), declaredLength: bytes.length,
        title: 'Synthetic silence', rights: AssetRights.original, rightsReference: 'Fixture', rightsConfirmed: true);
      await source.prepare(await store.verify(asset.id), 1);
      expect(platform.prepared, 1);
      expect(platform.pushed, 3);
      await source.commit(StudioControls(), 1);
      expect(platform.committed, 1);
      await source.cancel(2);
      expect(platform.cancelled, 1);
      await expectLater(source.commit(StudioControls(), 1), throwsA(isA<StudioUnavailable>()));
      expect(failures, 0);
    } finally {
      await source.close();
      await platform.stream.close();
      await temp.delete(recursive: true);
    }
    expect(platform.captureStops, 1);
    expect(source.sourceReady, false);
  });

  test('playback requires fresh enable and drops busy, stale and muted frames', () async {
    final platform = FakePlatform()..playGate = Completer<void>();
    var failures = 0;
    final listener = NativePcmListener(platform, onFailure: () => failures++);
    await listener.start();
    final bytes = Uint8List(pcmBytes);
    listener.receive(PcmPacket(1, bytes));
    expect(platform.played, 0);
    listener.setAllowed(true);
    await Future<void>.delayed(Duration.zero);
    listener.receive(PcmPacket(2, bytes));
    listener.receive(PcmPacket(3, bytes)); // Busy, dropped.
    expect(platform.played, 1);
    listener.setAllowed(false);
    listener.receive(PcmPacket(4, bytes));
    platform.playGate!.complete();
    await Future<void>.delayed(Duration.zero);
    expect(platform.played, 1);
    listener.setAllowed(true);
    await Future<void>.delayed(Duration.zero);
    listener.receive(PcmPacket(3, bytes)); // Reordered, dropped.
    listener.receive(PcmPacket(5, bytes));
    await Future<void>.delayed(Duration.zero);
    expect(platform.played, 2);
    expect(failures, 0);
    await listener.close();
    listener.receive(PcmPacket(6, bytes));
    expect(platform.played, 2);
    expect(platform.playbackStops, 1);
    await platform.stream.close();
  });
}
