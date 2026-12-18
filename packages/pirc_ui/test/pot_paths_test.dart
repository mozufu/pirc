import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_ui/src/components/pot_paths.dart';
import 'package:pirc_ui/src/pot_geometry.g.dart';

bool _sameGeometry(Path a, Path b) {
  bool emptyDifference(Path one, Path two) =>
      Path.combine(PathOperation.difference, one, two).computeMetrics().isEmpty;
  return emptyDifference(a, b) && emptyDifference(b, a);
}

void _expectBounds(
  Path path, {
  required double left,
  required double top,
  required double right,
  required double bottom,
  double epsilon = 0.05,
}) {
  final bounds = path.getBounds();
  expect(bounds.left, closeTo(left, epsilon));
  expect(bounds.top, closeTo(top, epsilon));
  expect(bounds.right, closeTo(right, epsilon));
  expect(bounds.bottom, closeTo(bottom, epsilon));
}

void main() {
  setUp(PotPaths.clearCache);

  test('every generated shape resolves with its parts in order', () {
    for (final shape in PircPotGeometry.shapes) {
      final paths = PotPaths.resolve(shape.id);
      expect(paths.shape, same(shape), reason: shape.id);
      expect(paths.parts, hasLength(shape.parts.length), reason: shape.id);
      expect(() => paths.parts.add(Path()), throwsUnsupportedError);

      final bodyMetrics = paths.body.computeMetrics().toList();
      expect(bodyMetrics, hasLength(1), reason: shape.id);
      expect(bodyMetrics.single.isClosed, isTrue, reason: shape.id);
      expect(bodyMetrics.single.length, greaterThan(1), reason: shape.id);
      final bodyBounds = paths.body.getBounds();
      expect(bodyBounds.left, inInclusiveRange(-0.01, 100.01));
      expect(bodyBounds.top, inInclusiveRange(-0.01, 100.01));
      expect(bodyBounds.right, inInclusiveRange(-0.01, 100.01));
      expect(bodyBounds.bottom, inInclusiveRange(-0.01, 100.01));
      expect(bodyBounds.width, greaterThan(20), reason: shape.id);
      expect(bodyBounds.height, greaterThan(20), reason: shape.id);

      for (var i = 0; i < paths.parts.length; i++) {
        final partMetrics = paths.parts[i].computeMetrics().toList();
        expect(partMetrics, hasLength(1), reason: '${shape.id} part $i');
        expect(partMetrics.single.isClosed, isTrue);
        expect(partMetrics.single.length, greaterThan(1));
        final partBounds = paths.parts[i].getBounds();
        expect(partBounds.width, greaterThan(0), reason: '${shape.id} part $i');
        expect(
          partBounds.height,
          greaterThan(0),
          reason: '${shape.id} part $i',
        );
      }
    }
  });

  test('SVG arcs, curves and part order parse accurately', () {
    _expectBounds(
      PotPaths.resolve('circle').body,
      left: 6,
      top: 6,
      right: 94,
      bottom: 94,
    );
    _expectBounds(
      PotPaths.resolve('round').body,
      left: 9,
      top: 9,
      right: 91,
      bottom: 91,
    );
    _expectBounds(
      PotPaths.resolve('pill').body,
      left: 6,
      top: 21,
      right: 94,
      bottom: 79,
    );

    final pot = PotPaths.resolve('pot');
    expect(pot.parts, hasLength(1));
    _expectBounds(pot.parts[0], left: 7, top: 15, right: 93, bottom: 31);

    final sprout = PotPaths.resolve('sprout');
    expect(sprout.parts, hasLength(2));
    expect(sprout.parts[0].getBounds().center.dx, lessThan(50));
    expect(sprout.parts[1].getBounds().center.dx, greaterThan(50));
    expect(sprout.parts[0].getBounds().top, lessThan(35));
    expect(sprout.parts[1].getBounds().top, lessThan(35));

    final apple = PotPaths.resolve('apple');
    expect(apple.parts, hasLength(2));
    expect(
      apple.parts[1].getBounds().center.dx,
      greaterThan(apple.parts[0].getBounds().center.dx),
    );

    final cat = PotPaths.resolve('cat');
    expect(cat.parts, hasLength(2));
    expect(cat.parts[0].getBounds().right, lessThan(50));
    expect(cat.parts[1].getBounds().left, greaterThan(50));
  });

  test('outline is the static union of body and parts', () {
    for (final shape in PircPotGeometry.shapes) {
      final paths = PotPaths.resolve(shape.id);
      final union = paths.union(paths.parts);
      expect(_sameGeometry(paths.outline, union), isTrue, reason: shape.id);
      expect(identical(paths.outline, paths.body), isFalse);
      final outline = paths.outline.getBounds();
      final body = paths.body.getBounds();
      expect(outline.left, lessThanOrEqualTo(body.left + 1));
      expect(outline.top, lessThanOrEqualTo(body.top + 1));
      expect(outline.right, greaterThanOrEqualTo(body.right - 1));
      expect(outline.bottom, greaterThanOrEqualTo(body.bottom - 1));
      for (final part in paths.parts) {
        final bounds = part.getBounds();
        expect(outline.left, lessThanOrEqualTo(bounds.left + 1));
        expect(outline.top, lessThanOrEqualTo(bounds.top + 1));
        expect(outline.right, greaterThanOrEqualTo(bounds.right - 1));
        expect(outline.bottom, greaterThanOrEqualTo(bounds.bottom - 1));
      }
    }
  });

  test('union follows transformed parts for motion', () {
    final cat = PotPaths.resolve('cat');
    final moved = <Path>[
      for (final part in cat.parts) Path()..addPath(part, const Offset(0, -20)),
    ];
    final union = cat.union(moved);
    expect(identical(union, cat.outline), isFalse);
    expect(union.getBounds().top, lessThan(cat.outline.getBounds().top - 10));

    final blob = PotPaths.resolve('blob');
    final copy = blob.union(const <Path>[]);
    expect(identical(copy, blob.body), isFalse);
    expect(_sameGeometry(copy, blob.body), isTrue);
  });

  test('random shapes match the three documented seed groups', () {
    const cases = <int, (String, double, Offset)>{
      1: (
        'M50.0 8.7C51.2 8.5 52.5 8.4 53.7 8.4',
        0.850697966194386,
        Offset(77.27447847593038, 78.27447847593038),
      ),
      11: (
        'M50.0 18.2C51.0 18.6 51.9 18.8 52.8 18.9',
        0.8409724521804159,
        Offset(73.7715986776057, 74.7715986776057),
      ),
      48: (
        'M50.0 8.8C51.2 9.2 52.4 9.7 53.6 10.4',
        0.82,
        Offset(76.23745500151392, 77.23745500151392),
      ),
    };
    for (final MapEntry(key: seed, value: (prefix, scale, badge))
        in cases.entries) {
      final paths = PotPaths.resolve('random', seed: seed);
      final shape = paths.shape;
      expect(shape.id, 'random');
      expect(shape.label, 'Random');
      expect(shape.kind, PircPotShapeKind.basic);
      expect(shape.parts, isEmpty);
      expect(paths.parts, isEmpty);
      expect(() => paths.parts.add(Path()), throwsUnsupportedError);
      expect(shape.eyeDy, 1);
      expect(shape.eyeScale, closeTo(scale, 1e-9));
      expect(shape.badgeAnchor.dx, closeTo(badge.dx, 1e-9));
      expect(shape.badgeAnchor.dy, closeTo(badge.dy, 1e-9));
      expect(shape.exclusiveAnim, isNull);
      expect(shape.bodyPath, startsWith(prefix));
      expect(shape.bodyPath, endsWith('Z'));
      final metrics = paths.body.computeMetrics().toList();
      expect(metrics, hasLength(1));
      expect(metrics.single.isClosed, isTrue);
      final bounds = paths.body.getBounds();
      expect(bounds.left, inInclusiveRange(0, 100));
      expect(bounds.top, inInclusiveRange(0, 100));
      expect(bounds.right, inInclusiveRange(0, 100));
      expect(bounds.bottom, inInclusiveRange(0, 100));
      expect(_sameGeometry(paths.outline, paths.body), isTrue);
    }
  });

  test('random seeds stay bit-identical across VM and web', () {
    const cases = <int, (String, double, Offset)>{
      0: (
        'M50.0 15.8C51.0 15.5 52.1 15.2 53.2 14.9',
        0.82,
        Offset(77.54056065609072, 78.54056065609072),
      ),
      7: (
        'M50.0 16.9C51.0 17.4 51.9 17.9 52.9 18.2',
        0.8523203441475397,
        Offset(73.56841637091934, 74.56841637091934),
      ),
      123456789: (
        'M50.0 14.2C51.1 14.1 52.1 14.2 53.2 14.4',
        0.8244227690183229,
        Offset(74.30203249130395, 75.30203249130395),
      ),
      -5: (
        'M50.0 8.4C51.2 7.9 52.5 7.6 53.8 7.5',
        0.82,
        Offset(76.55927434256637, 77.55927434256637),
      ),
    };
    for (final MapEntry(key: seed, value: (prefix, scale, badge))
        in cases.entries) {
      final shape = PotPaths.resolve('random', seed: seed).shape;
      expect(shape.bodyPath, startsWith(prefix), reason: '$seed');
      expect(shape.eyeScale, closeTo(scale, 1e-9), reason: '$seed');
      expect(shape.badgeAnchor.dx, closeTo(badge.dx, 1e-9), reason: '$seed');
      expect(shape.badgeAnchor.dy, closeTo(badge.dy, 1e-9), reason: '$seed');
    }
    final seed1 = PotPaths.resolve('random', seed: 1).shape;
    final wrapped = PotPaths.resolve('random', seed: 4294967297).shape;
    expect(wrapped.bodyPath, seed1.bodyPath);
    expect(wrapped.eyeScale, closeTo(seed1.eyeScale, 1e-12));
    expect(wrapped.badgeAnchor.dx, closeTo(seed1.badgeAnchor.dx, 1e-9));
  });

  test(
    'cache is bounded, reuses entries and ignores seeds for fixed shapes',
    () {
      final blob = PotPaths.resolve('blob');
      expect(identical(blob, PotPaths.resolve('blob')), isTrue);
      expect(identical(blob, PotPaths.resolve('blob', seed: 97)), isTrue);
      expect(PotPaths.resolve('nope'), same(blob));
      expect(PotPaths.resolve('').shape, same(blob.shape));

      final random1 = PotPaths.resolve('random', seed: 1);
      expect(identical(random1, PotPaths.resolve('random', seed: 1)), isTrue);
      expect(identical(random1, PotPaths.resolve('random', seed: 2)), isFalse);

      PotPaths.clearCache();
      final oldest = PotPaths.resolve('random', seed: 1000);
      final second = PotPaths.resolve('random', seed: 1001);
      for (var i = 2; i < PotPaths.maxCacheSize; i++) {
        PotPaths.resolve('random', seed: 1000 + i);
      }
      expect(PotPaths.cacheSize, PotPaths.maxCacheSize);
      expect(identical(PotPaths.resolve('random', seed: 1000), oldest), isTrue);
      PotPaths.resolve('random', seed: 9000);
      expect(PotPaths.cacheSize, PotPaths.maxCacheSize);
      expect(identical(PotPaths.resolve('random', seed: 1000), oldest), isTrue);
      expect(
        identical(PotPaths.resolve('random', seed: 1001), second),
        isFalse,
      );
      expect(PotPaths.cacheSize, PotPaths.maxCacheSize);
    },
  );
}
