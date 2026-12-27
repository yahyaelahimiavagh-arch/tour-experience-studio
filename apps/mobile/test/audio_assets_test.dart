import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tour_experience_studio/studio/audio_assets.dart';

/// Synthetic silence fixture only; no copyrighted music or sample.
Uint8List wavFixture({int sampleRate = 48000, int channels = 1, int frames = 480}) {
  final bytes = Uint8List(44 + frames * 2);
  final d = ByteData.sublistView(bytes);
  bytes.setRange(0, 4, 'RIFF'.codeUnits);
  d.setUint32(4, bytes.length - 8, Endian.little);
  bytes.setRange(8, 12, 'WAVE'.codeUnits);
  bytes.setRange(12, 16, 'fmt '.codeUnits);
  d.setUint32(16, 16, Endian.little);
  d.setUint16(20, 1, Endian.little);
  d.setUint16(22, channels, Endian.little);
  d.setUint32(24, sampleRate, Endian.little);
  d.setUint32(28, sampleRate * channels * 2, Endian.little);
  d.setUint16(32, channels * 2, Endian.little);
  d.setUint16(34, 16, Endian.little);
  bytes.setRange(36, 40, 'data'.codeUnits);
  d.setUint32(40, frames * 2, Endian.little);
  return bytes;
}

void main() {
  test('strict WAV metadata derives frame count and rejects unsupported data', () async {
    final directory = await Directory.systemTemp.createTemp('tes-wav-');
    try {
      final file = File('${directory.path}/fixture.wav');
      await file.writeAsBytes(wavFixture());
      final info = await inspectWav(file);
      expect(info.frames, 480);
      expect(info.duration, const Duration(milliseconds: 10));
      await file.writeAsBytes(wavFixture(sampleRate: 44100));
      await expectLater(inspectWav(file), throwsFormatException);
      await file.writeAsBytes(wavFixture(channels: 2));
      await expectLater(inspectWav(file), throwsFormatException);
      final invalid = wavFixture();
      ByteData.sublistView(invalid).setUint32(40, 999999, Endian.little);
      await file.writeAsBytes(invalid);
      await expectLater(inspectWav(file), throwsFormatException);
    } finally { await directory.delete(recursive: true); }
  });

  test('rights confirmation required; copy integrity and removal', () async {
    final directory = await Directory.systemTemp.createTemp('tes-assets-');
    try {
      final original = File('${directory.path}/source.wav');
      await original.writeAsBytes(wavFixture());
      final library = AuthorizedAudioStore(Directory('${directory.path}/library'));
      Future<AudioAsset> import(bool confirmed) => library.importWav(
        source: original, title: 'Synthetic test fixture',
        rights: AssetRights.original, rightsReference: 'Test silence created in code',
        rightsConfirmed: confirmed,
      );
      await expectLater(import(false), throwsStateError);
      expect(await library.list(), isEmpty);
      final asset = await import(true);
      expect(await original.exists(), isTrue);
      expect(asset.wav.frames, 480);
      expect((await library.list()).single.id, asset.id);
      final checked = await library.verify(asset.id);
      expect(checked.metadata.sha256Hex, asset.sha256Hex);
      final bytes = await checked.file.readAsBytes();
      bytes[44] = 1;
      await checked.file.writeAsBytes(bytes);
      await expectLater(library.verify(asset.id), throwsFormatException);
      await expectLater(library.remove('../outside'), throwsFormatException);
      await library.remove(asset.id);
      expect(await library.list(), isEmpty);
      expect(await original.exists(), isTrue);
    } finally { await directory.delete(recursive: true); }
  });
}
