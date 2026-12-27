import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tour_experience_studio/studio/audio_assets.dart';
import 'package:tour_experience_studio/studio/pcm_deck_reader.dart';
import 'package:tour_experience_studio/studio/studio_controller.dart';
import 'audio_assets_test.dart' show wavFixture;

class FakeStudioPort implements LiveStudioPort {
  @override
  bool programSourceReady = true;
  StudioControls? lastControls;
  StudioDeck? loaded;
  StudioDeck? selected;
  int? fade;
  bool stopped = false;
  @override
  Future<void> configure(StudioControls controls) async { lastControls = controls; }
  @override
  Future<void> loadDeck(StudioDeck deck, VerifiedAudioAsset asset) async { loaded = deck; }
  @override
  Future<void> crossfadeTo(StudioDeck deck, int durationMs) async {
    selected = deck; fade = durationMs;
  }
  @override
  Future<void> stopSoundtrack() async { stopped = true; }
}

void main() {
  test('disconnected settings are drafts; on-air actions are blocked', () async {
    final directory = await Directory.systemTemp.createTemp('tes-controller-');
    try {
      final controller = StudioController(store: AuthorizedAudioStore(directory),
        port: const UnboundStudioPort());
      expect(controller.programReady, isFalse);
      await controller.configure(StudioControls(soundtrackGain: 0.35, crossfadeMs: 1000));
      expect(controller.controls.soundtrackGain, 0.35);
      await expectLater(controller.transition(StudioDeck.a), throwsA(isA<StudioUnavailable>()));
      await expectLater(controller.load(StudioDeck.a, 'invalid'), throwsA(isA<StudioUnavailable>()));
      await controller.silenceSoundtrack();
      expect(controller.controls.soundtrackMuted, isTrue);
      expect(() => StudioControls(soundtrackGain: double.nan), throwsArgumentError);
      expect(() => StudioControls(crossfadeMs: -1), throwsArgumentError);
    } finally { await directory.delete(recursive: true); }
  });

  test('trusted asset verified before deck load; fade and stop commands', () async {
    final directory = await Directory.systemTemp.createTemp('tes-decks-');
    try {
      final file = File('${directory.path}/voice-fixture.wav');
      final bytes = wavFixture(frames: 600);
      final pcm = ByteData.sublistView(bytes);
      pcm.setInt16(44, 1024, Endian.little);
      pcm.setInt16(44 + 599 * 2, -1024, Endian.little);
      await file.writeAsBytes(bytes);
      final store = AuthorizedAudioStore(Directory('${directory.path}/assets'));
      final asset = await store.importWav(
        source: file, title: 'Synthetic PCM fixture', rights: AssetRights.original,
        rightsReference: 'Generated test signal, no music', rightsConfirmed: true,
      );
      final reader = await PcmDeckReader.open(await store.verify(asset.id));
      try {
        expect((await reader.read10ms()).first, 1024);
        final finalBlock = await reader.read10ms();
        expect(finalBlock[119], -1024);
        expect(finalBlock[120], 0);
        expect(reader.ended, isTrue);
        expect((await reader.read10ms()).every((v) => v == 0), isTrue);
        await reader.seek(0);
        expect((await reader.read10ms()).first, 1024);
      } finally { await reader.close(); }

      final port = FakeStudioPort();
      final controller = StudioController(store: store, port: port);
      await expectLater(controller.transition(StudioDeck.b), throwsStateError);
      await controller.load(StudioDeck.b, asset.id);
      await controller.configure(StudioControls(crossfadeMs: 1500));
      await controller.transition(StudioDeck.b);
      expect(port.loaded, StudioDeck.b);
      expect(port.selected, StudioDeck.b);
      expect(port.fade, 1500);
      await controller.silenceSoundtrack();
      expect(port.stopped, isTrue);
      expect(port.lastControls!.soundtrackMuted, isTrue);
    } finally { await directory.delete(recursive: true); }
  });
}
