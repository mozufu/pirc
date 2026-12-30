import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

/// A real PNG of [width] by [height]: bands of [top] and [bottom] colour
/// (0xRRGGBB), so that cropping and scaling show in a picture.
Uint8List pngBytes(
  int width,
  int height, {
  int top = 0x6B8FD4,
  int bottom = 0x2F6B4F,
}) {
  final raw = BytesBuilder();
  for (var y = 0; y < height; y++) {
    raw.addByte(0);
    final colour = y < height * 3 ~/ 5 ? top : bottom;
    final row = Uint8List(width * 3);
    for (var x = 0; x < width; x++) {
      // A diagonal stripe, so the picture is not two flat halves.
      final c = (x + y) % (width ~/ 3 + 1) < width ~/ 12 ? 0xF2E3B3 : colour;
      row[x * 3] = c >> 16;
      row[x * 3 + 1] = (c >> 8) & 0xff;
      row[x * 3 + 2] = c & 0xff;
    }
    raw.add(row);
  }
  List<int> word(int value) => [
    value >> 24 & 0xff,
    value >> 16 & 0xff,
    value >> 8 & 0xff,
    value & 0xff,
  ];
  List<int> chunk(String type, List<int> data) {
    final body = [...type.codeUnits, ...data];
    var crc = 0xffffffff;
    for (final byte in body) {
      crc ^= byte;
      for (var i = 0; i < 8; i++) {
        crc = crc & 1 == 1 ? 0xedb88320 ^ (crc >> 1) : crc >> 1;
      }
    }
    return [...word(data.length), ...body, ...word(crc ^ 0xffffffff)];
  }

  return Uint8List.fromList([
    0x89,
    0x50,
    0x4e,
    0x47,
    0x0d,
    0x0a,
    0x1a,
    0x0a,
    ...chunk('IHDR', [...word(width), ...word(height), 8, 2, 0, 0, 0]),
    ...chunk('IDAT', zlib.encode(raw.takeBytes())),
    ...chunk('IEND', const []),
  ]);
}

/// Lets pictures decode, which happens outside the test's fake time.
Future<void> decodePictures(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 100));
  }
  await tester.pumpAndSettle();
}
