import 'dart:typed_data';
import 'package:crypto/crypto.dart';

/// In-memory, explicitly rights-approved normalized PNG. Keep transport
/// bounded under the existing JSON limit even after base64 encoding.
const maxStillBytes = 64 * 1024;
const maxStillEdge = 320;
const maxStillInputBytes = 2 * 1024 * 1024;
const _pngSignature = <int>[137, 80, 78, 71, 13, 10, 26, 10];

Future<Uint8List> readBoundedStill(Stream<List<int>> stream) async {
  final builder = BytesBuilder(copy: false);
  await for (final chunk in stream) {
    if (chunk.length > maxStillInputBytes - builder.length) {
      throw const FormatException('Image input exceeds size limit');
    }
    builder.add(chunk);
  }
  return builder.takeBytes();
}

/// Reject non-PNG or oversized dimensions before platform decode. Full
/// decoder validation and normalization are performed by the Flutter importer.
({int width, int height}) pngDimensions(Uint8List bytes, {int maxEdge = maxStillEdge}) {
  if (bytes.length < 33) {
    throw const FormatException('PNG required');
  }
  for (var i = 0; i < _pngSignature.length; i++) {
    if (bytes[i] != _pngSignature[i]) throw const FormatException('PNG required');
  }
  final header = ByteData.sublistView(bytes);
  if (header.getUint32(8) != 13 || header.getUint32(12) != 0x49484452) {
    throw const FormatException('PNG header required');
  }
  final width = header.getUint32(16), height = header.getUint32(20);
  if (width < 1 || height < 1 || width > maxEdge || height > maxEdge) {
    throw const FormatException('PNG dimensions out of bounds');
  }
  return (width: width, height: height);
}

class ApprovedStill {
  ApprovedStill._(this._bytes, this.hash, this.width, this.height);
  final Uint8List _bytes;
  final String hash;
  final int width, height;
  Uint8List get bytes => Uint8List.fromList(_bytes);

  factory ApprovedStill.normalized(Uint8List bytes, {required bool rightsConfirmed}) {
    if (!rightsConfirmed) throw const FormatException('Image rights not confirmed');
    if (bytes.length > maxStillBytes) throw const FormatException('Image exceeds transport budget');
    final size = pngDimensions(bytes);
    final copy = Uint8List.fromList(bytes);
    return ApprovedStill._(copy, sha256.convert(copy).toString(), size.width, size.height);
  }
}
