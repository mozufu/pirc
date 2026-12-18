import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_ui/pirc_ui.dart';
import 'package:pirc_ui/src/components/pot_painter.dart';
import 'package:pirc_ui/src/components/pot_paths.dart';
import 'package:pirc_ui/src/components/pot_pose.dart';

const _body = Color(0xFFC3B5E0);
const _ring = Color(0xFF123456);
const _base = Color(0xFF00FF00);
const _catPivotEarAngle = -16.0;
const _peakFrame = Duration(milliseconds: 3738);

class _Rendered {
  _Rendered(this.size, this.bytes);

  final int size;
  final Uint8List bytes;

  Color pixel(int x, int y) {
    final index = (y * size + x) * 4;
    return Color.fromARGB(
      bytes[index + 3],
      bytes[index],
      bytes[index + 1],
      bytes[index + 2],
    );
  }
}

void _expectColor(
  _Rendered image,
  int x,
  int y,
  Color expected, {
  int tolerance = 0,
}) {
  final actual = image.pixel(x, y);
  expect(
    (actual.r * 255 - expected.r * 255).abs(),
    lessThanOrEqualTo(tolerance),
    reason: 'red at ($x, $y)',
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

bool _isBody(Color color) => color.toARGB32() == _body.toARGB32();

Path _rotatedCatEar(PotPaths cat) {
  final pivot = cat.shape.parts[1].pivot!;
  final matrix = Matrix4.identity()
    ..translateByDouble(pivot.dx, pivot.dy, 0, 1)
    ..rotateZ(_catPivotEarAngle * math.pi / 180)
    ..translateByDouble(-pivot.dx, -pivot.dy, 0, 1);
  return cat.parts[1].transform(matrix.storage);
}

Future<_Rendered> _renderCat(Duration elapsed, int size) async {
  final tokens = PircColorTokens(PircTheme.colors(Brightness.light));
  final presentation = const PotPresentation(mood: PotMood.idle);
  final driver = PotFrameDriver()
    ..update(
      presentation: presentation,
      surface: PotSurface.dm,
      shapeId: 'cat',
      diameter: size.toDouble(),
      phaseSeed: 0,
      motion: true,
      naturalIdle: true,
      mode: PotMode.creature,
    );
  if (elapsed > Duration.zero) driver.seek(elapsed);
  final painter = PotPainter(
    driver: driver,
    shapeId: 'cat',
    seed: 1,
    color: _body,
    background: _ring,
    colors: tokens,
    mode: PotMode.creature,
    presentation: presentation,
    surface: PotSurface.dm,
    initial: '',
    ring: true,
  );
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(
    recorder,
    Rect.fromLTWH(0, 0, size.toDouble(), size.toDouble()),
  );
  canvas.drawRect(
    Rect.fromLTWH(0, 0, size.toDouble(), size.toDouble()),
    Paint()..color = _base,
  );
  painter.paint(canvas, Size.square(size.toDouble()));
  final picture = recorder.endRecording();
  final image = await picture.toImage(size, size);
  final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  image.dispose();
  picture.dispose();
  driver.dispose();
  return _Rendered(size, data!.buffer.asUint8List());
}

void main() {
  setUp(PotPaths.clearCache);

  test('cat ear root underlap keeps the merged outline seamless', () {
    final cat = PotPaths.resolve('cat');
    expect(cat.shape.parts, hasLength(2));
    expect(cat.shape.parts[0].pivot, const Offset(22, 48));
    expect(cat.shape.parts[1].pivot, const Offset(78, 48));

    for (final part in cat.parts) {
      final metrics = part.computeMetrics().toList();
      expect(metrics, hasLength(1));
      expect(metrics.single.isClosed, isTrue);
      expect(part.getBounds().left, greaterThanOrEqualTo(0));
      expect(part.getBounds().top, greaterThanOrEqualTo(0));
      expect(part.getBounds().right, lessThanOrEqualTo(100));
      expect(part.getBounds().bottom, lessThanOrEqualTo(100));
    }
    // The runtime underlap extends each root down into the head.
    expect(cat.parts[0].getBounds().bottom, greaterThan(60));
    expect(cat.parts[1].getBounds().bottom, greaterThan(60));

    // Rest silhouette keeps the original outline outside the hidden underlap.
    expect(cat.outline.contains(const Offset(86.5, 55.5)), isTrue);
    expect(cat.outline.contains(const Offset(88.5, 55.5)), isFalse);

    final rotatedRightEar = _rotatedCatEar(cat);
    final peak = cat.union([cat.parts[0], rotatedRightEar]);
    for (final seamPoint in const <Offset>[
      Offset(88.5, 55.5),
      Offset(88.8, 57.5),
      Offset(89.1, 59.5),
    ]) {
      expect(peak.contains(seamPoint), isTrue, reason: 'seam at $seamPoint');
    }
    // The underlap fills the notch without bulging beyond the head contour.
    expect(peak.contains(const Offset(91.0, 55.5)), isFalse);
    expect(peak.contains(const Offset(91.0, 59.5)), isFalse);

    for (final outline in [cat.outline, peak]) {
      final bounds = outline.getBounds();
      expect(bounds.left, greaterThanOrEqualTo(0));
      expect(bounds.top, greaterThanOrEqualTo(0));
      expect(bounds.right, lessThanOrEqualTo(100));
      expect(bounds.bottom, lessThanOrEqualTo(100));
    }
  });

  test('cat ear pixels fill the seam at rest and 3738 ms', () async {
    final rest = await _renderCat(Duration.zero, 100);
    final peak = await _renderCat(_peakFrame, 100);
    expect(rest.bytes, isNot(equals(peak.bytes)));

    _expectColor(rest, 86, 55, _body);
    _expectColor(rest, 87, 56, _body, tolerance: 2);
    _expectColor(rest, 87, 58, _body);
    expect(_isBody(rest.pixel(88, 55)), isFalse);
    for (final y in [55, 56, 57, 58]) {
      _expectColor(peak, 88, y, _body);
    }
    expect(_isBody(peak.pixel(91, 55)), isFalse);

    for (final size in const [28, 48, 88]) {
      for (final elapsed in const [Duration.zero, _peakFrame]) {
        final image = await _renderCat(elapsed, size);
        expect(image.bytes.length, size * size * 4);
        for (var i = 0; i < size; i++) {
          expect(_isBody(image.pixel(i, 0)), isFalse);
          expect(_isBody(image.pixel(i, size - 1)), isFalse);
          expect(_isBody(image.pixel(0, i)), isFalse);
          expect(_isBody(image.pixel(size - 1, i)), isFalse);
        }
      }
    }
  });
}
