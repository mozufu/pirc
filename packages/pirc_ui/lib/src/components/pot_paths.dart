import 'dart:collection';
import 'dart:math' as math;

import 'package:flutter/painting.dart';
import 'package:path_parsing/path_parsing.dart';

import '../tokens.g.dart';

/// Resolved paths for one pot shape in the 100x100 grid.
///
/// Paths are parsed once and kept in a bounded cache. Treat the returned paths
/// as immutable; use `Path.transform` for individual transforms and [union]
/// when parts have moved.
class PotPaths {
  PotPaths._({
    required this.shape,
    required this.body,
    required this.parts,
    this.highlight,
  }) : outline = _union(body, parts);

  /// The resolved shape description. For `random` this includes the generated
  /// body path, eye scale and badge anchor for the requested seed.
  final PircPotShape shape;

  /// Filled body shape.
  final Path body;

  /// Part paths in the same order as [PircPotShape.parts].
  final List<Path> parts;

  /// A light spot drawn over the body and under the eyes, if the shape has one.
  final Path? highlight;

  /// Static union of [body] and [parts] for stacked or ringed avatars.
  final Path outline;

  /// Maximum number of resolved shapes kept in the cache.
  static const int maxCacheSize = 64;

  static final LinkedHashMap<String, PotPaths> _cache =
      LinkedHashMap<String, PotPaths>();

  /// Number of shapes currently cached.
  static int get cacheSize => _cache.length;

  /// Clears resolved shapes; intended for tests.
  static void clearCache() {
    _cache.clear();
  }

  /// Resolves [shapeId], falling back to `blob` for unknown ids.
  ///
  /// `random` generates the shape from [seed]; other shapes ignore [seed].
  static PotPaths resolve(String shapeId, {int seed = 1}) {
    final isRandom = shapeId == 'random';
    final id = !isRandom && PircPotGeometry.shapesById.containsKey(shapeId)
        ? shapeId
        : 'blob';
    final key = isRandom ? 'random:$seed' : id;
    final cached = _cache.remove(key);
    if (cached != null) {
      _cache[key] = cached;
      return cached;
    }
    final resolved = isRandom ? _random(seed) : _static(id);
    _cache[key] = resolved;
    while (_cache.length > maxCacheSize) {
      _cache.remove(_cache.keys.first);
    }
    return resolved;
  }

  /// Union of [body] and the current [transformedParts] for motion, where the
  /// paths are in the same order as [parts].
  Path union(List<Path> transformedParts) => _union(body, transformedParts);

  static PotPaths _static(String shapeId) {
    final shape = PircPotGeometry.shapesById[shapeId]!;
    final body = _parse(shape.bodyPath);
    final parts = List<Path>.unmodifiable([
      for (var index = 0; index < shape.parts.length; index++)
        _part(shapeId, index, _parse(shape.parts[index].path)),
    ]);
    final highlight = shape.highlight;
    return PotPaths._(
      shape: shape,
      body: body,
      parts: parts,
      highlight: highlight == null ? null : _parse(highlight.path),
    );
  }

  /// Runtime root overlap for the cat ears. The generated ear base ends on
  /// the head contour, so a -16 degree twitch can expose a notch between the
  /// right ear root and the head. Extend each ear root down into the body
  /// without changing the imported geometry data; the extension stays hidden
  /// inside the head at rest and fills the seam at the peak prototype angle.
  static Path _part(String shapeId, int index, Path path) {
    if (shapeId != 'cat' || index > 1) return path;
    final left = index == 0;
    final outerX = left ? 12.0 : 88.0;
    final inward = left ? 1.0 : -1.0;
    final underlap = Path()
      ..moveTo(outerX, 56.0)
      ..lineTo(outerX + 2.8 * inward, 65.7)
      ..lineTo(outerX + 8.0 * inward, 48.0)
      ..close();
    return Path.combine(PathOperation.union, path, underlap);
  }

  static PotPaths _random(int seed) {
    final rnd = _JsRandom(seed);
    const ks = <int>[2, 3, 4, 5, 6];
    final amplitudes = <double>[];
    final phases = <double>[];
    for (final k in ks) {
      amplitudes.add(
        (PircPot.randomAmplitudeBase +
                rnd.next() * PircPot.randomAmplitudeSpan) *
            (k <= 3
                ? PircPot.randomLowHarmonicGain
                : PircPot.randomHighHarmonicGain),
      );
      phases.add(rnd.next() * PircPot.randomPhaseRange);
    }
    final count = PircPot.randomSampleCount.toInt();
    final radii = List<double>.filled(count, 0);
    var min = double.infinity;
    var max = 0.0;
    for (var i = 0; i < count; i++) {
      final theta = PircPot.randomPhaseRange * i / count;
      var radius = 1.0;
      for (var h = 0; h < ks.length; h++) {
        radius += amplitudes[h] * math.cos(ks[h] * theta + phases[h]);
      }
      radii[i] = radius;
      if (radius < min) min = radius;
      if (radius > max) max = radius;
    }
    final scale = PircPot.randomRadius / max;
    final points = <Offset>[];
    for (var i = 0; i < count; i++) {
      final theta = PircPot.randomPhaseRange * i / count;
      final radius = radii[i];
      points.add(
        Offset(
          PircPot.randomCenterX + radius * scale * math.sin(theta),
          PircPot.randomCenterY - radius * scale * math.cos(theta),
        ),
      );
    }
    final path = StringBuffer()
      ..write('M${_fixed1(points[0].dx)} ${_fixed1(points[0].dy)}');
    for (var i = 0; i < count; i++) {
      final p0 = points[(i - 1 + count) % count];
      final p1 = points[i];
      final p2 = points[(i + 1) % count];
      final p3 = points[(i + 2) % count];
      final c1x = p1.dx + (p2.dx - p0.dx) / 6;
      final c1y = p1.dy + (p2.dy - p0.dy) / 6;
      final c2x = p2.dx - (p3.dx - p1.dx) / 6;
      final c2y = p2.dy - (p3.dy - p1.dy) / 6;
      path.write(
        'C${_fixed1(c1x)} ${_fixed1(c1y)} '
        '${_fixed1(c2x)} ${_fixed1(c2y)} '
        '${_fixed1(p2.dx)} ${_fixed1(p2.dy)}',
      );
    }
    path.write('Z');
    final bodyPath = path.toString();
    final badgeIndex = PircPot.randomBadgeSample.toInt();
    final badgeRadius =
        radii[badgeIndex] * scale * PircPot.randomBadgeRadiusFactor;
    final shape = PircPotShape(
      id: 'random',
      label: 'Random',
      kind: PircPotShapeKind.basic,
      bodyPath: bodyPath,
      parts: const <PircPotShapePart>[],
      eyeDy: PircPot.randomEyeDy,
      eyeScale: math.max(
        PircPot.randomEyeScaleMin,
        math.min(
          PircPot.randomEyeScaleMax,
          min / max * PircPot.randomEyeScaleFactor,
        ),
      ),
      badgeAnchor: Offset(
        PircPot.randomCenterX + badgeRadius * PircPot.randomBadgeDiagonal,
        PircPot.randomCenterY + badgeRadius * PircPot.randomBadgeDiagonal,
      ),
    );
    return PotPaths._(
      shape: shape,
      body: _parse(bodyPath),
      parts: const <Path>[],
    );
  }

  static Path _parse(String source) {
    final proxy = _FlutterPathProxy();
    writeSvgPathDataToPath(source, proxy);
    return proxy.path;
  }

  static Path _union(Path body, List<Path> parts) {
    var result = Path.from(body);
    for (final part in parts) {
      result = Path.combine(PathOperation.union, result, part);
    }
    return result;
  }

  static String _fixed1(double value) => value.toStringAsFixed(1);
}

class _FlutterPathProxy extends PathProxy {
  final Path path = Path();

  @override
  void moveTo(double x, double y) => path.moveTo(x, y);

  @override
  void lineTo(double x, double y) => path.lineTo(x, y);

  @override
  void cubicTo(
    double x1,
    double y1,
    double x2,
    double y2,
    double x3,
    double y3,
  ) => path.cubicTo(x1, y1, x2, y2, x3, y3);

  @override
  void close() => path.close();
}

class _JsRandom {
  _JsRandom(int seed)
    : _state = _signed32(
        _unsigned32(seed) * PircPot.randomSeedMultiplier.toInt() +
            PircPot.randomSeedOffset.toInt(),
      );

  int _state;

  double next() {
    _state = _signed32(_state + PircPot.randomStepIncrement.toInt());
    final a = _state;
    var q = _imul(a ^ (_unsigned32(a) ~/ 32768), 1 | a);
    final inner = _signed32(q + _imul(q ^ (_unsigned32(q) ~/ 128), 61 | q));
    q = _signed32(inner ^ q);
    return _unsigned32(q ^ (_unsigned32(q) ~/ 16384)) / 4294967296;
  }
}

const int _two32 = 4294967296;

int _unsigned32(int value) {
  final mod = value % _two32;
  return mod < 0 ? mod + _two32 : mod;
}

int _signed32(int value) {
  final unsigned = _unsigned32(value);
  return unsigned >= 0x80000000 ? unsigned - _two32 : unsigned;
}

/// Web-safe signed 32-bit multiply, matching JavaScript's `Math.imul`.
int _imul(int a, int b) {
  final ua = _unsigned32(a);
  final ub = _unsigned32(b);
  final aLow = ua % 65536;
  final aHigh = ua ~/ 65536;
  final bLow = ub % 65536;
  final bHigh = ub ~/ 65536;
  final low = aLow * bLow;
  final high = (aHigh * bLow + aLow * bHigh) % 65536;
  return _signed32(low + high * 65536);
}
