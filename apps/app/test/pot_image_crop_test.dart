import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/chat/pot_image_crop.dart';

Future<ui.Image> _image(
  int width,
  int height,
  void Function(Canvas canvas) draw,
) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  draw(canvas);
  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  picture.dispose();
  return image;
}

Future<Uint8List> _png(
  int width,
  int height,
  void Function(Canvas canvas) draw,
) async {
  final image = await _image(width, height, draw);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return Uint8List.fromList(data!.buffer.asUint8List());
}

Future<ui.Image> _decode(Uint8List bytes) async {
  final codec = await ui.instantiateImageCodec(bytes);
  final frame = await codec.getNextFrame();
  codec.dispose();
  return frame.image;
}

void _quadrants(Canvas canvas) {
  canvas.drawRect(
    const Rect.fromLTWH(0, 0, 20, 20),
    Paint()..color = const Color(0xFFFF0000),
  );
  canvas.drawRect(
    const Rect.fromLTWH(20, 0, 20, 20),
    Paint()..color = const Color(0xFF00FF00),
  );
  canvas.drawRect(
    const Rect.fromLTWH(0, 20, 20, 20),
    Paint()..color = const Color(0xFF0000FF),
  );
  canvas.drawRect(
    const Rect.fromLTWH(20, 20, 20, 20),
    Paint()..color = const Color(0xFFFFFF00),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('content types come from the accepted file signatures', () {
    expect(
      potImageContentType(
        Uint8List.fromList([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0]),
      ),
      'image/png',
    );
    expect(
      potImageContentType(Uint8List.fromList([0xff, 0xd8, 0xff, 0xe0])),
      'image/jpeg',
    );
    expect(
      potImageContentType(
        Uint8List.fromList([
          0x52,
          0x49,
          0x46,
          0x46,
          0,
          0,
          0,
          0,
          0x57,
          0x45,
          0x42,
          0x50,
        ]),
      ),
      'image/webp',
    );
    expect(potImageContentType(Uint8List.fromList([0x47, 0x49, 0x46])), isNull);
    expect(potImageContentType(Uint8List(0)), isNull);
  });

  test('the mask is 280 wide, centred and 40 below the crop area top', () {
    final mask = potCropMaskRect(390);
    expect(mask.left, 55);
    expect(mask.top, potCropMaskTop);
    expect(mask.width, potCropMaskSize);
    expect(mask.height, potCropMaskSize);
    expect(potCropMaskRect(375).center.dx, 187.5);
  });

  test('the picture always covers the mask and edges clamp its centre', () {
    const mask = Rect.fromLTWH(55, 40, 280, 280);
    final centered = potCropMetrics(
      imageWidth: 40,
      imageHeight: 20,
      centerX: 0.5,
      centerY: 0.5,
      scale: 1,
      maskRect: mask,
    );
    expect(centered.displayWidth, closeTo(560, 1e-9));
    expect(centered.displayHeight, closeTo(280, 1e-9));
    expect(centered.left, closeTo(-85, 1e-9));
    expect(centered.top, closeTo(40, 1e-9));
    expect(centered.centerX, 0.5);
    expect(centered.centerY, 0.5);

    final left = potCropMetrics(
      imageWidth: 40,
      imageHeight: 20,
      centerX: 0,
      centerY: 0,
      scale: 1,
      maskRect: mask,
    );
    expect(left.centerX, closeTo(0.25, 1e-9));
    expect(left.centerY, closeTo(0.5, 1e-9));
    expect(left.left, closeTo(mask.left, 1e-9));
    expect(left.top, closeTo(mask.top, 1e-9));

    final right = potCropMetrics(
      imageWidth: 40,
      imageHeight: 20,
      centerX: 1,
      centerY: 1,
      scale: 1,
      maskRect: mask,
    );
    expect(right.centerX, closeTo(0.75, 1e-9));
    expect(right.centerY, closeTo(0.5, 1e-9));
    expect(right.left + right.displayWidth, closeTo(mask.right, 1e-9));
    expect(right.top + right.displayHeight, closeTo(mask.bottom, 1e-9));

    final zoomed = potCropMetrics(
      imageWidth: 40,
      imageHeight: 20,
      centerX: 0,
      centerY: 0,
      scale: 2,
      maskRect: mask,
    );
    expect(zoomed.centerX, closeTo(0.125, 1e-9));
    expect(zoomed.centerY, closeTo(0.25, 1e-9));

    final clampedScale = potCropMetrics(
      imageWidth: 40,
      imageHeight: 20,
      centerX: 2,
      centerY: -1,
      scale: 9,
      maskRect: mask,
    );
    expect(clampedScale.scale, potCropMaxScale);
    for (final m in [left, right, zoomed, clampedScale]) {
      expect(m.left, lessThanOrEqualTo(mask.left + 1e-9));
      expect(m.left + m.displayWidth, greaterThanOrEqualTo(mask.right - 1e-9));
      expect(m.top, lessThanOrEqualTo(mask.top + 1e-9));
      expect(m.top + m.displayHeight, greaterThanOrEqualTo(mask.bottom - 1e-9));
    }
  });

  test('zoom keeps the focal picture point fixed and pan moves with the '
      'finger', () {
    const mask = Rect.fromLTWH(55, 40, 280, 280);
    final zoomed = potCropTransformed(
      imageWidth: 40,
      imageHeight: 40,
      startCenterX: 0.5,
      startCenterY: 0.5,
      startScale: 1,
      newScale: 2,
      focalStart: const Offset(55, 40),
      focalNow: const Offset(55, 40),
      maskRect: mask,
    );
    expect(zoomed.scale, 2);
    expect(zoomed.left, closeTo(55, 1e-9));
    expect(zoomed.top, closeTo(40, 1e-9));
    expect(zoomed.centerX, closeTo(0.25, 1e-9));
    expect(zoomed.centerY, closeTo(0.25, 1e-9));

    final panned = potCropTransformed(
      imageWidth: 40,
      imageHeight: 20,
      startCenterX: 0.5,
      startCenterY: 0.5,
      startScale: 2,
      newScale: 2,
      focalStart: const Offset(195, 180),
      focalNow: const Offset(165, 180),
      maskRect: mask,
    );
    final before = potCropMetrics(
      imageWidth: 40,
      imageHeight: 20,
      centerX: 0.5,
      centerY: 0.5,
      scale: 2,
      maskRect: mask,
    );
    expect(
      panned.left,
      closeTo(before.left - 30, 1e-9),
      reason: 'a left drag moves the picture left, showing more on the right',
    );
    expect(panned.centerX, greaterThan(0.5));
    expect(panned.centerY, 0.5);
  });

  test(
    'a thumbnail is a 512 square PNG with the composition and brightness',
    () async {
      final source = await _decode(await _png(40, 40, _quadrants));
      final png = await renderPotImageThumbnail(
        source,
        centerX: 0.25,
        centerY: 0.5,
        scale: 2,
        brightness: 0,
      );
      expect(png.length, lessThanOrEqualTo(2 * 1024 * 1024));
      expect(png.sublist(0, 8), [137, 80, 78, 71, 13, 10, 26, 10]);
      final image = await _decode(png);
      expect((image.width, image.height), (512, 512));
      final pixels = (await image.toByteData())!;
      Color at(int x, int y) {
        final i = (y * 512 + x) * 4;
        return Color.fromARGB(
          pixels.getUint8(i + 3),
          pixels.getUint8(i),
          pixels.getUint8(i + 1),
          pixels.getUint8(i + 2),
        );
      }

      expect(at(100, 100), const Color(0xFFFF0000));
      expect(at(400, 100), const Color(0xFFFF0000));
      expect(at(100, 400), const Color(0xFF0000FF));
      expect(at(400, 400), const Color(0xFF0000FF));

      final right = await renderPotImageThumbnail(
        source,
        centerX: 0.75,
        centerY: 0.5,
        scale: 2,
        brightness: 0,
      );
      final rightImage = await _decode(right);
      final rightPixels = (await rightImage.toByteData())!;
      Color rightAt(int x, int y) {
        final i = (y * 512 + x) * 4;
        return Color.fromARGB(
          rightPixels.getUint8(i + 3),
          rightPixels.getUint8(i),
          rightPixels.getUint8(i + 1),
          rightPixels.getUint8(i + 2),
        );
      }

      expect(rightAt(100, 100), const Color(0xFF00FF00));
      expect(rightAt(400, 400), const Color(0xFFFFFF00));

      final again = await renderPotImageThumbnail(
        source,
        centerX: 0.25,
        centerY: 0.5,
        scale: 2,
        brightness: 0,
      );
      expect(listEquals(png, again), isTrue);
      image.dispose();
      rightImage.dispose();
      source.dispose();
    },
  );

  test('brightness scales RGB by 1 + value / 100 and keeps alpha', () async {
    final source = await _decode(
      await _png(8, 8, (canvas) {
        canvas.drawRect(
          const Rect.fromLTWH(0, 0, 8, 8),
          Paint()..color = const Color(0xFF646464),
        );
      }),
    );
    Future<Color> center(int brightness) async {
      final png = await renderPotImageThumbnail(
        source,
        centerX: 0.5,
        centerY: 0.5,
        scale: 1,
        brightness: brightness,
      );
      final image = await _decode(png);
      final data = (await image.toByteData())!;
      final i = (256 * 512 + 256) * 4;
      final color = Color.fromARGB(
        data.getUint8(i + 3),
        data.getUint8(i),
        data.getUint8(i + 1),
        data.getUint8(i + 2),
      );
      image.dispose();
      return color;
    }

    final normal = await center(0);
    final brighter = await center(50);
    final darker = await center(-50);
    expect(normal.r * 255, closeTo(100, 1));
    expect(brighter.r * 255, closeTo(150, 1));
    expect(darker.r * 255, closeTo(50, 1));
    expect(brighter.a, 1);
    expect(darker.a, 1);
    expect(brighter.g, brighter.r);
    expect(brighter.b, brighter.r);
    source.dispose();
  });
}
