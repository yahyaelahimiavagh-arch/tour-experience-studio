import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'still_media.dart';

/// Local explicit PNG, never a remote URL, no original metadata in output.
/// Decode only bounded dimensions and re-encode one frame without metadata.
/// Reduce dimensions if the normalized lossless image exceeds the LAN budget.
Future<ApprovedStill> normalizeStill(Uint8List bytes, {required bool rightsConfirmed}) async {
  if (!rightsConfirmed || bytes.length > maxStillInputBytes) {
    throw const FormatException('Image approval or input size invalid');
  }
  final dimensions = pngDimensions(bytes, maxEdge: 2048);
  for (final edge in [maxStillEdge, 240, 160]) {
    final scale = math.min(1.0, edge / math.max(dimensions.width, dimensions.height));
    final codec = await ui.instantiateImageCodec(bytes,
      targetWidth: math.max(1, (dimensions.width * scale).round()),
      targetHeight: math.max(1, (dimensions.height * scale).round()),
      allowUpscaling: false);
    try {
      if (codec.frameCount != 1) throw const FormatException('Still PNG required');
      final frame = await codec.getNextFrame();
      try {
        final data = await frame.image.toByteData(format: ui.ImageByteFormat.png);
        if (data != null && data.lengthInBytes <= maxStillBytes) {
          return ApprovedStill.normalized(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
            rightsConfirmed: true);
        }
      } finally { frame.image.dispose(); }
    } finally { codec.dispose(); }
  }
  throw const FormatException('Image too complex for bounded transfer');
}
