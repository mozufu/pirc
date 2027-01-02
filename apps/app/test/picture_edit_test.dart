import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/composer/jpeg.dart';
import 'package:pirc_app/src/composer/picture_edit.dart';

import 'support/pictures.dart';

const _red = Color(0xFFFF0000);
const _green = Color(0xFF00FF00);
const _blue = Color(0xFF0000FF);
const _white = Color(0xFFFFFFFF);

/// The four quarters of [width] by [height], in reading order: red, green,
/// blue and white.
Uint8List _quarters(int width, int height, {int alpha = 255}) {
  final pixels = Uint8List(width * height * 4);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final at = (y * width + x) * 4;
      final left = x < width ~/ 2;
      final top = y < height ~/ 2;
      pixels[at] = left == top && top || !left && !top ? 255 : 0;
      pixels[at + 1] = !left ? 255 : 0;
      pixels[at + 2] = !top ? 255 : 0;
      pixels[at + 3] = alpha;
    }
  }
  return pixels;
}

Uint8List _quarterJpeg(int width, int height, {int quality = 95}) =>
    encodeJpeg(_quarters(width, height), width, height, quality: quality);

/// [jpeg] as a camera writes it: [orientation] and a place in its EXIF data.
Uint8List _withExif(Uint8List jpeg, int orientation) {
  final tiff = [
    ...'MM'.codeUnits, 0, 42, 0, 0, 0, 8, // The header.
    0, 2, // Two entries.
    0x01, 0x0E, 0, 2, 0, 0, 0, 14, 0, 0, 0, 38, // ImageDescription.
    0x01, 0x12, 0, 3, 0, 0, 0, 1, 0, orientation, 0, 0, // Orientation.
    0, 0, 0, 0,
    ...'GPS:25.0,121.5'.codeUnits,
  ];
  final body = [...'Exif'.codeUnits, 0, 0, ...tiff];
  final length = body.length + 2;
  return Uint8List.fromList([
    ...jpeg.take(2),
    0xFF, 0xE1, length >> 8, length & 0xFF, //
    ...body,
    ...jpeg.skip(2),
  ]);
}

Future<({int width, int height, Color Function(int, int) at})> _decode(
  Uint8List bytes,
) async {
  final codec = await ui.instantiateImageCodec(bytes);
  final image = (await codec.getNextFrame()).image;
  final data = (await image.toByteData(
    format: ui.ImageByteFormat.rawStraightRgba,
  ))!;
  final (width, height) = (image.width, image.height);
  image.dispose();
  return (
    width: width,
    height: height,
    at: (int x, int y) {
      final i = (y * width + x) * 4;
      return Color.fromARGB(
        data.getUint8(i + 3),
        data.getUint8(i),
        data.getUint8(i + 1),
        data.getUint8(i + 2),
      );
    },
  );
}

Matcher _near(Color color, {double within = 0.06}) => predicate<Color>(
  (found) =>
      (found.r - color.r).abs() <= within &&
      (found.g - color.g).abs() <= within &&
      (found.b - color.b).abs() <= within,
  'about $color',
);

Future<PictureFile> _render(
  Uint8List bytes,
  PictureEdit edit, {
  String mimeType = 'image/jpeg',
  int maxBytes = 11 << 20,
}) async {
  final image = await readPicture(bytes);
  try {
    return await renderPicture(
      image,
      edit,
      mimeType: mimeType,
      maxBytes: maxBytes,
    );
  } finally {
    image.dispose();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('the JPEG writer', () {
    for (final (width, height) in [(64, 48), (61, 43), (8, 8), (1, 1)]) {
      test('$width by $height is read back with its colours', () async {
        final picture = await _decode(_quarterJpeg(width, height));
        expect((picture.width, picture.height), (width, height));
        if (width < 16) return;
        final right = width - 6;
        final bottom = height - 6;
        expect(picture.at(5, 5), _near(_red));
        expect(picture.at(right, 5), _near(_green));
        expect(picture.at(5, bottom), _near(_blue));
        expect(picture.at(right, bottom), _near(_white));
      });
    }

    test('detail survives: noise comes back close to what it was', () async {
      const side = 96;
      final random = math.Random(7);
      final pixels = Uint8List(side * side * 4);
      for (var i = 0; i < pixels.length; i += 4) {
        final shade = 60 + random.nextInt(130);
        pixels[i] = shade;
        pixels[i + 1] = shade;
        pixels[i + 2] = shade;
        pixels[i + 3] = 255;
      }
      final picture = await _decode(
        encodeJpeg(pixels, side, side, quality: 95),
      );
      var error = 0.0;
      for (var y = 0; y < side; y++) {
        for (var x = 0; x < side; x++) {
          error += (picture.at(x, y).g * 255 - pixels[(y * side + x) * 4])
              .abs();
        }
      }
      expect(error / (side * side), lessThan(4));
    });

    test('what is transparent is white', () async {
      final picture = await _decode(
        encodeJpeg(_quarters(32, 32, alpha: 0), 32, 32),
      );
      expect(picture.at(4, 4), _near(_white));
    });

    test('a lower quality is a smaller file', () {
      final random = math.Random(3);
      final pixels = Uint8List.fromList([
        for (var i = 0; i < 64 * 64 * 4; i++)
          i % 4 == 3 ? 255 : random.nextInt(256),
      ]);
      expect(
        encodeJpeg(pixels, 64, 64, quality: 40).length,
        lessThan(encodeJpeg(pixels, 64, 64).length),
      );
    });
  });

  test('a large photo is read within the set number of pixels', () {
    for (final (width, height) in [
      (8000, 6000),
      (12000, 9000),
      (20000, 1000),
      (1000, 30000),
    ]) {
      final size = pictureEditSize(width, height);
      expect(
        size.width! * size.height!,
        lessThanOrEqualTo(pictureEditMaxPixels),
      );
      expect(
        math.max(size.width!, size.height!),
        lessThanOrEqualTo(pictureEditMaxSide),
      );
      expect(
        size.width! / size.height!,
        closeTo(width / height, width / height * 0.02),
      );
    }
    final small = pictureEditSize(900, 640);
    expect((small.width, small.height), (900, 640));
  });

  group('the result', () {
    test('a crop keeps that part, in its own pixels', () async {
      final file = await _render(
        _quarterJpeg(80, 60),
        const PictureEdit(crop: Rect.fromLTRB(40, 0, 80, 30)),
      );
      expect(file.mimeType, 'image/jpeg');
      final picture = await _decode(file.bytes);
      expect((picture.width, picture.height), (40, 30));
      expect(picture.at(4, 4), _near(_green));
      expect(picture.at(35, 25), _near(_green));
    });

    test('each quarter turn goes to the right', () async {
      // Where red, the first quarter, is after each turn.
      for (final (turns, x, y) in [(1, 50, 5), (2, 70, 50), (3, 5, 70)]) {
        final file = await _render(
          _quarterJpeg(80, 60),
          PictureEdit(turns: turns),
        );
        final picture = await _decode(file.bytes);
        expect((
          picture.width,
          picture.height,
        ), turns.isOdd ? (60, 80) : (80, 60));
        expect(picture.at(x, y), _near(_red), reason: '$turns');
      }
    });

    test('a line keeps its place on the picture when it is cropped and '
        'turned', () async {
      const line = PictureLine(
        points: [Offset(50, 15), Offset(70, 15)],
        color: Color(0xFF000000),
        width: 8,
      );
      final bytes = pngBytes(80, 60, top: 0xFFFFFF, bottom: 0xFFFFFF);
      final plain = await _decode(
        (await _render(
          bytes,
          const PictureEdit(lines: [line]),
          mimeType: 'image/png',
        )).bytes,
      );
      expect(plain.at(60, 15), _near(line.color));
      expect(plain.at(20, 15), isNot(_near(line.color)));

      final turned = await _decode(
        (await _render(
          bytes,
          const PictureEdit(
            turns: 1,
            crop: Rect.fromLTRB(40, 0, 80, 30),
            lines: [line],
          ),
          mimeType: 'image/png',
        )).bytes,
      );
      // (60, 15) of the picture is (20, 15) of the part, and turned to the
      // right (30 - 15, 20).
      expect((turned.width, turned.height), (30, 40));
      expect(turned.at(15, 20), _near(line.color));
      expect(turned.at(3, 20), isNot(_near(line.color)));
    });

    test('the camera orientation is applied and its data is gone', () async {
      // Taken with the camera on its side: shown turned to the right.
      final photo = _withExif(_quarterJpeg(80, 60), 6);
      final shown = await readPicture(photo);
      expect((shown.width, shown.height), (60, 80));
      shown.dispose();

      final file = await _render(
        photo,
        const PictureEdit(crop: Rect.fromLTRB(0, 0, 60, 79)),
      );
      final picture = await _decode(file.bytes);
      expect((picture.width, picture.height), (60, 79));
      expect(picture.at(50, 5), _near(_red));
      expect(picture.at(5, 5), _near(_blue));
      final text = latin1.decode(file.bytes);
      expect(latin1.decode(photo), contains('GPS:25.0'));
      expect(text, isNot(contains('GPS:25.0')));
      expect(text, isNot(contains('Exif')));
    });

    test('a PNG stays one, and gives way to a JPEG over the limit', () async {
      final random = math.Random(1);
      final image = await _noise(random, 200);
      const edit = PictureEdit(turns: 1);
      final png = await renderPicture(image, edit, mimeType: 'image/png');
      expect(png.mimeType, 'image/png');
      final limit = png.bytes.length - 1;
      final jpeg = await renderPicture(
        image,
        edit,
        mimeType: 'image/png',
        maxBytes: limit,
      );
      expect(jpeg.mimeType, 'image/jpeg');
      expect(jpeg.bytes.length, lessThanOrEqualTo(limit));
      expect((await _decode(jpeg.bytes)).width, 200);
      image.dispose();
    });

    test('a result over the limit is scaled down until it fits', () async {
      final image = await _noise(math.Random(2), 200);
      final file = await renderPicture(
        image,
        const PictureEdit(turns: 1),
        mimeType: 'image/jpeg',
        maxBytes: 9000,
      );
      image.dispose();
      expect(file.bytes.length, lessThanOrEqualTo(9000));
      final picture = await _decode(file.bytes);
      expect(picture.width, inInclusiveRange(20, 199));
      expect(picture.height, picture.width);
    });
  });

  test('undo and redo go through every kind of step', () {
    const line = PictureLine(points: [Offset.zero], color: _red, width: 3);
    final history = PictureHistory(PictureEdit.none);
    final turned = PictureEdit.none.turned();
    final drawn = turned.drawn(line);
    final cropped = drawn.cropped(const Rect.fromLTRB(0, 0, 9, 9), shape: null);
    history
      ..add(turned)
      ..add(drawn)
      ..add(cropped)
      ..add(cropped); // Nothing changed: no step.
    history.undo();
    expect(history.now, drawn);
    history.undo();
    expect(history.now, turned);
    history.redo();
    expect(history.now, drawn);
    history.add(drawn.turned());
    expect(history.canRedo, isFalse, reason: 'a new step ends the old ones');
    history
      ..undo()
      ..undo()
      ..undo()
      ..undo();
    expect(history.now, PictureEdit.none);
    expect(history.canUndo, isFalse);
  });

  test('a place on the screen is one on the picture, whatever the turn', () {
    for (var turns = 0; turns < 4; turns++) {
      final place = PicturePlace.fit(
        turns: turns,
        part: const Rect.fromLTRB(10, 20, 90, 60),
        area: const Rect.fromLTWH(0, 0, 300, 200),
        zoom: 2,
        pan: const Offset(7, -9),
      );
      const at = Offset(33, 41);
      final back = place.toPicture(place.toSurface(at));
      expect((back - at).distance, lessThan(1e-9), reason: '$turns');
    }
  });

  test('a picture that moves is told from one that does not', () {
    List<int> gif(int frames) => [
      ...'GIF89a'.codeUnits, 1, 0, 1, 0, 0x80, 0, 0, //
      0, 0, 0, 255, 255, 255, //
      for (var i = 0; i < frames; i++) ...[
        0x21, 0xF9, 4, 0, 10, 0, 0, 0, //
        0x2C, 0, 0, 0, 0, 1, 0, 1, 0, 0, 2, 2, 0x44, 1, 0, //
      ],
      0x3B,
    ];
    bool moves(List<int> bytes) => isMovingPicture(Uint8List.fromList(bytes));
    expect(moves(gif(1)), isFalse);
    expect(moves(gif(2)), isTrue);
    expect(moves(gif(2).take(20).toList()), isFalse, reason: 'cut short');
    expect(moves(pngBytes(4, 4)), isFalse);
    final png = pngBytes(4, 4);
    expect(
      moves([
        ...png.take(33),
        0, 0, 0, 8, ...'acTL'.codeUnits, 0, 0, 0, 2, 0, 0, 0, 0, 0, 0, 0, 0, //
        ...png.skip(33),
      ]),
      isTrue,
    );
    List<int> webp(int flags) => [
      ...'RIFF'.codeUnits, 0, 0, 0, 0, ...'WEBPVP8X'.codeUnits, //
      10, 0, 0, 0, flags, 0, 0, 0, //
    ];
    expect(moves(webp(0x02)), isTrue);
    expect(moves(webp(0x10)), isFalse);
    expect(moves(_quarterJpeg(8, 8)), isFalse);
    expect(moves(const []), isFalse);
  });

  test('the file name follows the type of the result', () {
    expect(pictureFileName('a.JPG', 'image/jpeg'), 'a.JPG');
    expect(pictureFileName('a.b.webp', 'image/jpeg'), 'a.b.jpg');
    expect(pictureFileName('a.jpg', 'image/png'), 'a.png');
    expect(pictureFileName('scan 1.2', 'image/png'), 'scan 1.2.png');
  });
}

/// A picture that compresses badly.
Future<ui.Image> _noise(math.Random random, int side) async {
  final pixels = Uint8List.fromList([
    for (var i = 0; i < side * side * 4; i++)
      i % 4 == 3 ? 255 : random.nextInt(256),
  ]);
  final buffer = await ui.ImmutableBuffer.fromUint8List(pixels);
  final descriptor = ui.ImageDescriptor.raw(
    buffer,
    width: side,
    height: side,
    pixelFormat: ui.PixelFormat.rgba8888,
  );
  final codec = await descriptor.instantiateCodec();
  return (await codec.getNextFrame()).image;
}
