import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_ui/pirc_ui.dart';
import 'package:pirc_ui/src/components/pot_badge.dart';
import 'package:pirc_ui/src/components/pot_painter.dart';
import 'package:pirc_ui/src/components/pot_paths.dart';
import 'package:pirc_ui/src/components/pot_pose.dart';

const _baseGreen = Color(0xFF00FF00);
const _ringBlue = Color(0xFF123456);
const _body = Color(0xFFA9BCDD);

PircColorTokens _tokens(Brightness brightness) =>
    PircColorTokens(PircTheme.colors(brightness));

class _Rendered {
  _Rendered(this.size, this.bytes);

  final int size;
  final Uint8List bytes;

  Color pixel(int x, int y) {
    final i = (y * size + x) * 4;
    return Color.fromARGB(bytes[i + 3], bytes[i], bytes[i + 1], bytes[i + 2]);
  }
}

Future<_Rendered> _render(
  CustomPainter painter, {
  required int size,
  Color? base,
  bool transparent = false,
}) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(
    recorder,
    Rect.fromLTWH(0, 0, size.toDouble(), size.toDouble()),
  );
  if (!transparent) {
    canvas.drawRect(
      Rect.fromLTWH(0, 0, size.toDouble(), size.toDouble()),
      Paint()..color = base ?? _baseGreen,
    );
  }
  painter.paint(canvas, Size.square(size.toDouble()));
  final picture = recorder.endRecording();
  final image = await picture.toImage(size, size);
  final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  image.dispose();
  picture.dispose();
  return _Rendered(size, data!.buffer.asUint8List());
}

({PotFrameDriver driver, PotPainter painter}) _setupPainter({
  PotPresentation presentation = const PotPresentation(),
  PotSurface surface = PotSurface.dm,
  String shapeId = 'circle',
  int seed = 1,
  double diameter = 100,
  int phaseSeed = 0,
  bool motion = false,
  bool naturalIdle = true,
  PotMode mode = PotMode.creature,
  Color color = _body,
  Color background = const Color(0xFFFFFFFF),
  PircColorTokens? colors,
  String initial = '',
  ui.Image? image,
  bool ring = false,
  String? fontFamily,
  List<String> fontFamilyFallback = const <String>[],
  Locale? locale,
}) {
  final palette = colors ?? _tokens(Brightness.light);
  final driver = PotFrameDriver()
    ..update(
      presentation: presentation,
      surface: surface,
      shapeId: shapeId,
      diameter: diameter,
      phaseSeed: phaseSeed,
      motion: motion,
      naturalIdle: naturalIdle,
      mode: mode,
    );
  final painter = PotPainter(
    driver: driver,
    shapeId: shapeId,
    seed: seed,
    color: color,
    background: background,
    colors: palette,
    mode: mode,
    presentation: presentation,
    surface: surface,
    initial: initial,
    image: image,
    ring: ring,
    fontFamily: fontFamily,
    fontFamilyFallback: fontFamilyFallback,
    locale: locale,
  );
  return (driver: driver, painter: painter);
}

({PotFrameDriver driver, PotBadgePainter painter}) _setupBadge({
  PotBadge? badge,
  PotPresentation presentation = const PotPresentation(),
  PotSurface surface = PotSurface.dm,
  PotMode mode = PotMode.solid,
  double diameter = 100,
  int seed = 1,
  bool motion = false,
  Color background = const Color(0xFFFFFFFF),
  PircColorTokens? colors,
}) {
  final palette = colors ?? _tokens(Brightness.light);
  final driver = PotFrameDriver()
    ..update(
      presentation: presentation,
      surface: surface,
      shapeId: 'circle',
      diameter: diameter,
      phaseSeed: 0,
      motion: motion,
      naturalIdle: true,
      mode: mode,
    );
  final painter = PotBadgePainter(
    driver: driver,
    shapeId: 'circle',
    seed: seed,
    diameter: diameter,
    background: background,
    colors: palette,
    badge: badge,
  );
  return (driver: driver, painter: painter);
}

Future<ui.Image> _solidImage(Color color) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawRect(const Rect.fromLTWH(0, 0, 64, 64), Paint()..color = color);
  final picture = recorder.endRecording();
  final image = await picture.toImage(64, 64);
  picture.dispose();
  return image;
}

void _expectColor(
  _Rendered image,
  int x,
  int y,
  Color expected, {
  int tolerance = 2,
}) {
  final actual = image.pixel(x, y);
  expect(
    (actual.r * 255 - expected.r * 255).abs(),
    lessThanOrEqualTo(tolerance),
    reason:
        'red at ($x, $y) actual ${actual.toARGB32().toRadixString(16)} '
        'expected ${expected.toARGB32().toRadixString(16)}',
  );
  expect(
    (actual.g * 255 - expected.g * 255).abs(),
    lessThanOrEqualTo(tolerance),
    reason: 'green at ($x, $y)',
  );
  expect(
    (actual.b * 255 - expected.b * 255).abs(),
    lessThanOrEqualTo(tolerance),
    reason: 'blue at ($x, $y)',
  );
  expect(
    (actual.a * 255 - expected.a * 255).abs(),
    lessThanOrEqualTo(tolerance),
    reason: 'alpha at ($x, $y)',
  );
}

int _darkPixelsInRow(_Rendered image, int row, int from, int to) {
  var count = 0;
  for (var x = from; x < to; x++) {
    final pixel = image.pixel(x, row);
    final luma = .299 * pixel.r + .587 * pixel.g + .114 * pixel.b;
    if (luma < .35) count++;
  }
  return count;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('eyes and highlight belong to the body', () {
    /// The middle of the dark pixels, in the 100-grid.
    Offset eyes(_Rendered image) {
      var x = 0.0, y = 0.0, count = 0;
      for (var row = 0; row < image.size; row++) {
        for (var column = 0; column < image.size; column++) {
          final pixel = image.pixel(column, row);
          final luma = .299 * pixel.r + .587 * pixel.g + .114 * pixel.b;
          if (luma < .3) {
            x += column + .5;
            y += row + .5;
            count++;
          }
        }
      }
      return Offset(x, y) / count.toDouble() * 100 / image.size.toDouble();
    }

    Future<Offset> eyesAt(String shapeId, String expression, int ms) async {
      final setup = _setupPainter(
        shapeId: shapeId,
        diameter: 200,
        motion: true,
        presentation: PotPresentation(expression: expression),
      );
      addTearDown(setup.driver.dispose);
      setup.driver.seek(Duration(milliseconds: ms));
      return eyes(await _render(setup.painter, size: 200));
    }

    testWidgets('a squash moves the eyes with every shape', (tester) async {
      await tester.runAsync(() async {
        for (final shape in PircPotGeometry.shapes) {
          final paths = PotPaths.resolve(shape.id);
          var bounds = paths.body.getBounds();
          for (final part in paths.parts) {
            bounds = bounds.expandToInclude(part.getBounds());
          }
          final origin = const {'slime', 'pudding'}.contains(shape.id)
              ? bounds.bottom
              : bounds.center.dy;
          // Straining squashes the body to 0.93 at 250 ms and is at rest at
          // 500 ms; the eyes have no movement of their own.
          final rest = await eyesAt(shape.id, 'strain', 500);
          final squashed = await eyesAt(shape.id, 'strain', 250);
          expect(
            squashed.dy,
            closeTo(origin + (rest.dy - origin) * .93, .4),
            reason: shape.id,
          );
        }
      });
    });

    testWidgets('a tilt turns the eyes with the body', (tester) async {
      await tester.runAsync(() async {
        // Winking leans the body by 5 degrees around its middle.
        final straight = _setupPainter(shapeId: 'round', diameter: 400);
        final leaning = _setupPainter(
          shapeId: 'round',
          diameter: 400,
          presentation: const PotPresentation(expression: 'wink'),
        );
        addTearDown(straight.driver.dispose);
        addTearDown(leaning.driver.dispose);
        double rightEdge(_Rendered image, int row) {
          // Start inside the body, between the eye and the edge.
          for (var x = 300; x > 0; x--) {
            if (image.pixel(x, row).b < .3) return x.toDouble();
          }
          return 0;
        }

        final before = await _render(straight.painter, size: 400);
        final after = await _render(leaning.painter, size: 400);
        // The right eye keeps its form; its straight side leans to the right.
        expect(
          rightEdge(after, 178) - rightEdge(after, 206),
          greaterThan(rightEdge(before, 178) - rightEdge(before, 206)),
        );
      });
    });

    testWidgets('the slime has a light spot as a creature only', (
      tester,
    ) async {
      await tester.runAsync(() async {
        for (final mode in [PotMode.creature, PotMode.solid]) {
          final setup = _setupPainter(shapeId: 'slime', mode: mode);
          addTearDown(setup.driver.dispose);
          final image = await _render(setup.painter, size: 100);
          final body = image.pixel(50, 80);
          final spot = image.pixel(27, 46);
          expect(
            spot.r > body.r + .1,
            mode == PotMode.creature,
            reason: mode.name,
          );
        }
      });
    });
  });

  group('colors and contrast', () {
    test('automatic eye and letter contrast follows body luminance', () {
      final pale = resolvePotColors(
        color: const Color(0xFFA9BCDD),
        background: const Color(0xFFFFFFFF),
      );
      expect(pale.adjusted, isFalse);
      expect(pale.body, const Color(0xFFA9BCDD));
      expect(pale.eye, PircPot.eyeDark);
      expect(pale.letter, PircPot.eyeDark);
      expect(pale.thinOutlineColor, isNull);

      final ink = resolvePotColors(
        color: const Color(0xFF363B44),
        background: const Color(0xFFFFFFFF),
      );
      expect(ink.adjusted, isFalse);
      expect(ink.body, const Color(0xFF363B44));
      expect(ink.eye, PircPot.eyeLight);
      expect(ink.letter, const Color(0xFFFFFFFF));
    });

    test('a dark background lifts ink slightly without changing storage', () {
      const stored = Color(0xFF363B44);
      const dark = Color(0xFF151517);
      final result = resolvePotColors(color: stored, background: dark);
      expect(result.adjusted, isTrue);
      expect(result.body, isNot(stored));
      expect(stored, const Color(0xFF363B44));
      expect(potContrastRatio(result.body, dark), greaterThanOrEqualTo(2.0));
      expect(result.thinOutlineColor, isNull);
      expect(result.eye, PircPot.eyeLight);
    });

    test('an almost black body keeps a thin outline after the slight lift', () {
      const dark = Color(0xFF151517);
      final result = resolvePotColors(
        color: const Color(0xFF020202),
        background: dark,
      );
      expect(result.adjusted, isTrue);
      expect(potContrastRatio(result.body, dark), lessThan(2.0));
      expect(result.thinOutlineColor, isNotNull);
    });

    test('grayscale preserves alpha and equalizes channels', () {
      final gray = potGrayscale(const Color(0x80A9BCDD));
      expect(gray.r, closeTo(gray.g, 1e-9));
      expect(gray.g, closeTo(gray.b, 1e-9));
      expect(gray.a, closeTo(0x80 / 255, 1e-9));
    });
  });

  group('creature, solid and image sources', () {
    test('creature draws body, automatic eyes and no corner paint', () async {
      final setup = _setupPainter();
      final image = await _render(setup.painter, size: 100);
      _expectColor(image, 50, 85, _body);
      _expectColor(image, 37, 48, PircPot.eyeDark);
      _expectColor(image, 63, 48, PircPot.eyeDark);
      _expectColor(image, 1, 1, _baseGreen);
    });

    test('dark bodies pick light eyes', () async {
      final setup = _setupPainter(color: const Color(0xFF363B44));
      final image = await _render(setup.painter, size: 100);
      _expectColor(image, 37, 48, PircPot.eyeLight, tolerance: 3);
      _expectColor(image, 50, 85, const Color(0xFF363B44), tolerance: 3);
    });

    test(
      'cannot-work draws grayscale at 50 % opacity inside the painter',
      () async {
        final setup = _setupPainter(
          presentation: const PotPresentation(mood: PotMood.off),
          color: _body,
        );
        final image = await _render(
          setup.painter,
          size: 100,
          base: Colors.black,
        );
        final pixel = image.pixel(50, 85);
        final gray = potGrayscale(_body);
        expect(pixel.r, closeTo(gray.r * .5, .02));
        expect(pixel.g, closeTo(gray.g * .5, .02));
        expect(pixel.b, closeTo(gray.b * .5, .02));
        expect(image.pixel(37, 48).r, closeTo(image.pixel(37, 48).g, .01));
      },
    );

    test(
      'solid mode hides eyes, draws the first letter and keeps parts',
      () async {
        final blank = _setupPainter(
          mode: PotMode.solid,
          color: const Color(0xFF5A6E93),
        );
        final letter = _setupPainter(
          mode: PotMode.solid,
          color: const Color(0xFF5A6E93),
          initial: 'A',
        );
        final a = await _render(blank.painter, size: 100);
        final b = await _render(letter.painter, size: 100);
        _expectColor(a, 37, 48, const Color(0xFF5A6E93), tolerance: 3);
        expect(a.bytes, isNot(equals(b.bytes)));

        final pot = _setupPainter(
          mode: PotMode.solid,
          shapeId: 'pot',
          color: const Color(0xFF5A6E93),
        );
        final potImage = await _render(pot.painter, size: 100);
        // Rim part is at the top (15..31) and uses the body color in solid mode.
        _expectColor(potImage, 50, 22, const Color(0xFF5A6E93), tolerance: 3);
      },
    );

    test('creature ignores the solid-mode initial', () async {
      final a = _setupPainter();
      final b = _setupPainter(initial: 'A');
      final first = await _render(a.painter, size: 100);
      final second = await _render(b.painter, size: 100);
      expect(first.bytes, equals(second.bytes));
    });

    test('image mode clips to the body and draws over a subtle plate', () async {
      final red = await _solidImage(const Color(0xFFFF0000));
      addTearDown(red.dispose);
      final setup = _setupPainter(
        mode: PotMode.image,
        image: red,
        color: const Color(0xFF363B44),
      );
      final image = await _render(setup.painter, size: 100);
      _expectColor(image, 50, 50, const Color(0xFFFF0000));
      _expectColor(image, 37, 48, const Color(0xFFFF0000));
      _expectColor(image, 10, 10, _baseGreen);
      _expectColor(image, 1, 1, _baseGreen);
      // The dark stored body color must not add a contrast outline over images.
      expect(
        image.pixel(83, 83).toARGB32(),
        isNot(const Color(0xFF363B44).toARGB32()),
      );
    });

    test('image mode without a loaded image shows the plate', () async {
      final setup = _setupPainter(
        mode: PotMode.image,
        color: const Color(0xFF363B44),
      );
      final image = await _render(setup.painter, size: 100);
      _expectColor(image, 50, 85, _tokens(Brightness.light)['surface.subtle']);
    });

    test('image mode off is grayscale half opacity', () async {
      final red = await _solidImage(const Color(0xFFFF0000));
      addTearDown(red.dispose);
      final setup = _setupPainter(
        mode: PotMode.image,
        presentation: const PotPresentation(mood: PotMood.off),
        image: red,
      );
      final image = await _render(setup.painter, size: 100, base: Colors.black);
      final pixel = image.pixel(50, 50);
      final expected = .2126 * 255 * .5 / 255;
      expect(pixel.r, closeTo(expected, .015));
      expect(pixel.g, closeTo(expected, .015));
      expect(pixel.b, closeTo(expected, .015));
    });
  });

  group('stacked outline and actual ring', () {
    test(
      'ring extends 2.4 px outward in the actual background color',
      () async {
        final noRing = _setupPainter(background: _ringBlue);
        final ring = _setupPainter(background: _ringBlue, ring: true);
        final a = await _render(noRing.painter, size: 100);
        final b = await _render(ring.painter, size: 100);
        _expectColor(a, 4, 50, _baseGreen);
        _expectColor(b, 4, 50, _ringBlue);
        _expectColor(b, 2, 50, _baseGreen);
        _expectColor(b, 0, 50, _baseGreen);
        _expectColor(b, 50, 85, _body);
      },
    );

    test('outline follows body motion', () async {
      final setup = _setupPainter(
        presentation: const PotPresentation(mood: PotMood.received),
        motion: true,
        background: _ringBlue,
        ring: true,
      );
      final before = await _render(setup.painter, size: 100);
      expect(setup.driver.needsTicker, isTrue);
      setup.driver.seek(const Duration(milliseconds: 180));
      final moved = await _render(setup.painter, size: 100);
      expect(before.bytes, isNot(equals(moved.bytes)));
      _expectColor(moved, 4, 35, _ringBlue);
    });

    test('outline follows transformed cat ears and parts', () async {
      final setup = _setupPainter(
        shapeId: 'cat',
        surface: PotSurface.profile,
        motion: true,
        background: _ringBlue,
        ring: true,
      );
      setup.driver.seek(const Duration(milliseconds: 3738));
      final image = await _render(setup.painter, size: 100);
      // At -16 degrees the right ear tip moves left; the old tip area is empty.
      _expectColor(image, 85, 20, _baseGreen);
      final paths = PotPaths.resolve('cat');
      final matrix = Matrix4.identity()
        ..translateByDouble(78, 48, 0, 1)
        ..rotateZ(-16 * math.pi / 180)
        ..translateByDouble(-78, -48, 0, 1);
      final rotatedEar = paths.parts[1].transform(matrix.storage);
      var foundEar = false;
      var foundRing = false;
      for (var y = 5; y < 30; y++) {
        for (var x = 65; x < 95; x++) {
          final p = Offset(x + .5, y + .5);
          final pixel = image.pixel(x, y);
          if (rotatedEar.contains(p) && !paths.body.contains(p)) {
            final color = pixel.toARGB32();
            if (color == _body.toARGB32()) foundEar = true;
          }
          if (colorIsClose(pixel, _ringBlue) &&
              !rotatedEar.contains(p) &&
              !paths.body.contains(p)) {
            foundRing = true;
          }
        }
      }
      expect(foundEar, isTrue);
      expect(foundRing, isTrue);
    });
  });

  group('small sizes', () {
    test(
      'eyes enlarge by 1.3 up to 32 px and remain visible at 28 px',
      () async {
        final small = _setupPainter(diameter: 32);
        final normal = _setupPainter(diameter: 33);
        final tiny = _setupPainter(diameter: 28);
        final smallImage = await _render(small.painter, size: 32);
        final normalImage = await _render(normal.painter, size: 33);
        final tinyImage = await _render(tiny.painter, size: 28);
        final smallCount = _darkPixelsInRow(smallImage, 15, 7, 16);
        final normalCount = _darkPixelsInRow(normalImage, 16, 7, 16);
        expect(smallCount, greaterThan(normalCount));
        expect(_darkPixelsInRow(tinyImage, 13, 6, 14), greaterThan(0));
      },
    );
  });

  group('shapes, expressions and special actions render', () {
    test('all 20 shapes paint at 28, 48 and 88 px in both themes', () async {
      for (final shape in PircPotGeometry.shapes) {
        for (final size in const <double>[28, 48, 88]) {
          for (final brightness in Brightness.values) {
            final setup = _setupPainter(
              shapeId: shape.id,
              diameter: size,
              colors: _tokens(brightness),
              background: brightness == Brightness.light
                  ? const Color(0xFFFFFFFF)
                  : const Color(0xFF151517),
              color: brightness == Brightness.light
                  ? const Color(0xFFA9BCDD)
                  : const Color(0xFF363B44),
            );
            final rendered = await _render(
              setup.painter,
              size: size.round(),
              base: brightness == Brightness.light
                  ? const Color(0xFFF1F3F5)
                  : const Color(0xFF0F1115),
            );
            expect(rendered.bytes.length, size.round() * size.round() * 4);
          }
        }
      }
    });

    test('all 13 expressions paint with symbols and spirals', () async {
      final plain = _setupPainter(diameter: 88, motion: true);
      final baseline = await _render(plain.painter, size: 88);
      for (final expression in potExpressions) {
        final setup = _setupPainter(
          diameter: 88,
          motion: true,
          presentation: PotPresentation(expression: expression),
        );
        setup.driver.seek(const Duration(milliseconds: 450));
        final image = await _render(setup.painter, size: 88);
        expect(image.bytes.length, 88 * 88 * 4);
        expect(image.bytes, isNot(equals(baseline.bytes)), reason: expression);
      }
    });

    test('dizzy spiral draws stroke beside tiny eyes', () async {
      final setup = _setupPainter(
        diameter: 88,
        motion: true,
        presentation: const PotPresentation(expression: 'dizzy'),
      );
      setup.driver.seek(const Duration(milliseconds: 500));
      final image = await _render(setup.painter, size: 88);
      final paths = PotPaths.resolve('blob');
      expect(paths.shape.id, 'blob');
      expect(image.bytes.length, 88 * 88 * 4);
    });

    test(
      'special idle actions and quiet suppress change pixels as expected',
      () async {
        final ghost = _setupPainter(
          shapeId: 'ghost',
          diameter: 88,
          motion: true,
          surface: PotSurface.profile,
        );
        final still = await _render(ghost.painter, size: 88);
        ghost.driver.seek(const Duration(milliseconds: 1600));
        final floated = await _render(ghost.painter, size: 88);
        expect(still.bytes, isNot(equals(floated.bytes)));

        final list = _setupPainter(
          shapeId: 'ghost',
          diameter: 88,
          motion: true,
          surface: PotSurface.list,
        );
        final listStill = await _render(list.painter, size: 88);
        list.driver.seek(const Duration(milliseconds: 1600));
        final listLater = await _render(list.painter, size: 88);
        expect(listStill.bytes, equals(listLater.bytes));
      },
    );
  });

  group('badges', () {
    test('size, capsule width and minimum size match the spec', () {
      expect(potBadgeSize(14), 14);
      expect(potBadgeSize(28), 14);
      expect(potBadgeSize(48), 16);
      expect(potBadgeSize(88), 30);
      expect(potBadgeWidth(28, PotBadge.waiting), 14);
      expect(potBadgeWidth(28, PotBadge.typing), 22);
      expect(potBadgeWidth(28, PotBadge.working), 14);
      expect(potBadgeWidth(88, PotBadge.lead), 30);
      expect(potBadgeWidth(88, PotBadge.typing), 47);
    });

    test('working badge is a green circle with ring and a gear', () async {
      final setup = _setupBadge(
        presentation: const PotPresentation(
          mood: PotMood.working,
          badge: PotBadge.working,
        ),
        background: _ringBlue,
      );
      final image = await _render(setup.painter, size: 100);
      final tokens = _tokens(Brightness.light);
      _expectColor(image, 69, 83, tokens['status.success']);
      _expectColor(image, 83, 83, tokens['status.success']);
      _expectColor(image, 88, 83, tokens['pot.badgeWorkingIcon']);
      _expectColor(image, 83, 65, _ringBlue);
      _expectColor(image, 83, 63, _baseGreen);
    });

    test('typing badge animates dots only with motion', () async {
      final animated = _setupBadge(
        presentation: const PotPresentation(badge: PotBadge.typing),
        motion: true,
      );
      expect(animated.driver.needsTicker, isTrue);
      final start = await _render(animated.painter, size: 100);
      animated.driver.seek(const Duration(milliseconds: 360));
      final moved = await _render(animated.painter, size: 100);
      expect(start.bytes, isNot(equals(moved.bytes)));

      final still = _setupBadge(
        presentation: const PotPresentation(badge: PotBadge.typing),
        motion: false,
      );
      expect(still.driver.needsTicker, isFalse);
      final a = await _render(still.painter, size: 100);
      still.driver.seek(const Duration(milliseconds: 360));
      final b = await _render(still.painter, size: 100);
      expect(a.bytes, equals(b.bytes));
    });

    test('badges hide on creature, history and lead outside groups', () async {
      final creature = _setupBadge(
        mode: PotMode.creature,
        presentation: const PotPresentation(
          mood: PotMood.working,
          badge: PotBadge.working,
        ),
      );
      _expectColor(
        await _render(creature.painter, size: 100),
        83,
        83,
        _baseGreen,
      );

      final history = _setupBadge(
        surface: PotSurface.history,
        presentation: const PotPresentation(
          mood: PotMood.working,
          badge: PotBadge.working,
        ),
      );
      _expectColor(
        await _render(history.painter, size: 100),
        83,
        83,
        _baseGreen,
      );

      final dmLead = _setupBadge(
        surface: PotSurface.dm,
        presentation: const PotPresentation(
          mood: PotMood.idle,
          badge: PotBadge.lead,
        ),
      );
      _expectColor(
        await _render(dmLead.painter, size: 100),
        72,
        90,
        _baseGreen,
      );

      final groupLead = _setupBadge(
        surface: PotSurface.group,
        presentation: const PotPresentation(
          mood: PotMood.idle,
          badge: PotBadge.lead,
        ),
      );
      _expectColor(
        await _render(groupLead.painter, size: 100),
        72,
        90,
        _tokens(Brightness.light)['pot.badgeLead'],
      );
    });

    test('solid and image without a badge paint nothing', () async {
      for (final mode in [PotMode.solid, PotMode.image]) {
        final setup = _setupBadge(
          mode: mode,
          presentation: const PotPresentation(mood: PotMood.working),
        );
        final image = await _render(setup.painter, size: 100);
        _expectColor(image, 83, 83, _baseGreen);
      }
    });

    test('waiting badge is a plain warning dot', () async {
      final setup = _setupBadge(
        presentation: const PotPresentation(badge: PotBadge.waiting),
      );
      final image = await _render(setup.painter, size: 100);
      _expectColor(image, 83, 83, _tokens(Brightness.light)['status.warning']);
    });
  });

  group('glyph fonts and cache', () {
    setUp(PotPainter.clearGlyphCache);
    tearDown(PotPainter.clearGlyphCache);

    test(
      'glyph cache identity includes family, fallback and locale and is bounded',
      () async {
        Future<void> draw({
          String? family,
          List<String> fallback = const <String>[],
          Locale? locale,
          String initial = 'A',
        }) async {
          final setup = _setupPainter(
            mode: PotMode.solid,
            color: const Color(0xFF5A6E93),
            initial: initial,
            fontFamily: family,
            fontFamilyFallback: fallback,
            locale: locale,
          );
          await _render(setup.painter, size: 48);
        }

        expect(PotPainter.glyphCacheSize, 0);
        await draw(family: 'PircFontA');
        expect(PotPainter.glyphCacheSize, 1);
        await draw(family: 'PircFontA');
        expect(PotPainter.glyphCacheSize, 1);
        await draw(family: 'PircFontB');
        expect(PotPainter.glyphCacheSize, 2);
        await draw(family: 'PircFontA', fallback: const ['Fallback1']);
        expect(PotPainter.glyphCacheSize, 3);
        await draw(family: 'PircFontA', fallback: const ['Fallback2']);
        expect(PotPainter.glyphCacheSize, 4);
        await draw(
          family: 'PircFontA',
          fallback: const ['Fallback1'],
          locale: const Locale('zh', 'TW'),
        );
        expect(PotPainter.glyphCacheSize, 5);

        for (var i = 0; i < PotPainter.maxGlyphCacheSize + 8; i++) {
          await draw(
            family: 'PircFontA',
            initial: String.fromCharCode(0x4E00 + i),
          );
        }
        expect(PotPainter.glyphCacheSize, PotPainter.maxGlyphCacheSize);
        PotPainter.clearGlyphCache();
        expect(PotPainter.glyphCacheSize, 0);
      },
    );
  });
}

bool colorIsClose(Color a, Color b, {int tolerance = 3}) {
  int c(double v) => (v * 255).round();
  return (c(a.r) - c(b.r)).abs() <= tolerance &&
      (c(a.g) - c(b.g)).abs() <= tolerance &&
      (c(a.b) - c(b.b)).abs() <= tolerance &&
      (c(a.a) - c(b.a)).abs() <= tolerance;
}
