import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter_test/flutter_test.dart';
import 'package:tour_experience_studio/visual/still_import.dart';
import 'package:tour_experience_studio/visual/still_media.dart';

Future<Uint8List> syntheticPng() async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  canvas.drawRect(const ui.Rect.fromLTWH(0, 0, 640, 360), ui.Paint()..color = const ui.Color(0xff8844cc));
  final picture = recorder.endRecording();
  final image = await picture.toImage(640, 360);
  try {
    final data = (await image.toByteData(format: ui.ImageByteFormat.png))!;
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  } finally { image.dispose(); picture.dispose(); }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('explicit approved import normalizes bounded synthetic PNG and returns detached bytes', () async {
    final bytes = await syntheticPng();
    await expectLater(normalizeStill(bytes, rightsConfirmed: false), throwsFormatException);
    final approved = await normalizeStill(bytes, rightsConfirmed: true);
    expect(approved.width, 320);
    expect(approved.height, 180);
    expect(approved.bytes.length, lessThanOrEqualTo(maxStillBytes));
    final copy = approved.bytes;
    copy[0] = 0;
    expect(approved.bytes[0], 137);
    expect(ApprovedStill.normalized(approved.bytes, rightsConfirmed: true).hash, approved.hash);
  });
  test('rejects malformed, oversized input dimensions and transport budget', () async {
    expect(() => pngDimensions(Uint8List(99)), throwsFormatException);
    final bytes = await syntheticPng();
    expect(() => ApprovedStill.normalized(bytes, rightsConfirmed: true), throwsFormatException);
    await expectLater(normalizeStill(Uint8List(maxStillInputBytes + 1), rightsConfirmed: true), throwsFormatException);
    await expectLater(readBoundedStill(Stream<List<int>>.fromIterable([Uint8List(maxStillInputBytes), [0]])), throwsFormatException);
    final malformed = Uint8List.fromList(bytes);
    ByteData.sublistView(malformed).setUint32(16, 100000);
    await expectLater(normalizeStill(malformed, rightsConfirmed: true), throwsFormatException);
  });
}
