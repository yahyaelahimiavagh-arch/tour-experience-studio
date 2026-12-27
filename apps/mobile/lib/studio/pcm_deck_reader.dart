import 'dart:io';
import 'dart:typed_data';

import 'audio_assets.dart';

/// A bounded, non-real-time reader of verified local WAV PCM. Platform
/// integration must prefetch off the media callback; Dart file I/O in the
/// native real-time callback is explicitly not allowed.
class PcmDeckReader {
  PcmDeckReader._(this._file, this.frames, this._dataOffset);
  final RandomAccessFile _file;
  final int frames;
  final int _dataOffset;
  int _position = 0;
  bool _closed = false;

  static Future<PcmDeckReader> open(VerifiedAudioAsset asset) async {
    final file = await asset.file.open();
    try {
      await file.setPosition(asset.metadata.wav.dataOffset);
      return PcmDeckReader._(file, asset.metadata.wav.frames, asset.metadata.wav.dataOffset);
    } on Object {
      await file.close();
      rethrow;
    }
  }

  int get position => _position;
  bool get ended => _position >= frames;

  Future<void> seek(int frame) async {
    if (_closed) throw StateError('Deck closed');
    if (frame < 0 || frame > frames) throw RangeError.range(frame, 0, frames);
    await _file.setPosition(_dataOffset + frame * 2);
    _position = frame;
  }

  /// Exactly 480 samples (10 ms). Last block is zero-padded. Caller must
  /// serialize reads/seeks and never invoke it from a real-time audio callback.
  Future<Int16List> read10ms() async {
    if (_closed) throw StateError('Deck closed');
    final remaining = frames - _position;
    final count = remaining > 480 ? 480 : remaining;
    final out = Int16List(480);
    if (count == 0) return out;
    final bytes = await _file.read(count * 2);
    if (bytes.length != count * 2) throw const FormatException('Truncated PCM data');
    final data = ByteData.sublistView(bytes);
    for (var i = 0; i < count; i++) {
      out[i] = data.getInt16(i * 2, Endian.little);
    }
    _position += count;
    return out;
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _file.close();
  }
}
