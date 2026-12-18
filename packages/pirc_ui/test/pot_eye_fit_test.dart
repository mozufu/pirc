import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_ui/src/components/pot_eyes.dart';
import 'package:pirc_ui/src/components/pot_painter.dart';
import 'package:pirc_ui/src/components/pot_paths.dart';
import 'package:pirc_ui/src/components/pot_pose.dart';
import 'package:pirc_ui/src/components/pot_state.dart';
import 'package:pirc_ui/src/tokens.g.dart';

/// One logical pixel on the smallest 20 px avatar in the 100-grid.
const double _minClearanceUnits = 5.0;

/// Checked cap in `pot_painter.dart`; gives 5.43 grid units at `star4`'s
/// limiting pose (received at 270 ms, 20 px) instead of 4.14 at 1.3.
const double _star4SmallEyeFactor = 1.146484375;

double _smallFactorFor(PircPotShape shape, double diameter) {
  if (diameter > PircPot.smallEyeMaxSize) return 1.0;
  return shape.id == 'star4' ? _star4SmallEyeFactor : PircPot.smallEyeFactor;
}

List<Offset> _scaleEyePoints(
  List<Offset> points,
  Offset center,
  double factor,
) {
  if (factor == 1) return points;
  return <Offset>[
    for (final point in points)
      Offset(
        center.dx + (point.dx - center.dx) * factor,
        center.dy + (point.dy - center.dy) * factor,
      ),
  ];
}

typedef _PoseSpec = ({
  String label,
  PotMood mood,
  String? expression,
  bool motion,
  int ms,
});

List<_PoseSpec> _poseSpecs(String shapeId) {
  final specs = <_PoseSpec>[];
  void add(
    String label, {
    PotMood mood = PotMood.idle,
    String? expression,
    bool motion = false,
    int ms = 0,
  }) {
    specs.add((
      label: label,
      mood: mood,
      expression: expression,
      motion: motion,
      ms: ms,
    ));
  }

  for (final mood in PotMood.values) {
    add('mood:${mood.name}', mood: mood);
  }
  for (final ms in const <int>[0, 120, 180, 240, 270, 300, 360, 420, 450]) {
    add('received@$ms', mood: PotMood.received, motion: true, ms: ms);
  }
  for (final ms in const <int>[0, 400, 1400, 2400, 3400]) {
    add('thinking@$ms', mood: PotMood.thinking, motion: true, ms: ms);
  }
  for (final ms in const <int>[0, 450]) {
    add('replying@$ms', mood: PotMood.replying, motion: true, ms: ms);
  }
  for (final ms in const <int>[0, 1200]) {
    add('working@$ms', mood: PotMood.working, motion: true, ms: ms);
  }
  for (final ms in const <int>[0, 2000, 2750]) {
    add('waiting@$ms', mood: PotMood.waiting, motion: true, ms: ms);
  }
  if (const <String>{'ghost', 'gummy', 'slime', 'pudding'}.contains(shapeId)) {
    for (final ms in const <int>[1500, 1600, 2880, 3200, 3400]) {
      add('idle@$ms', motion: true, ms: ms);
    }
  }
  for (final expression in PircPotGeometry.expressions.keys) {
    add('expr:$expression', expression: expression);
  }
  const animated = <String, List<int>>{
    'exclaim': <int>[120, 180, 360, 540, 900],
    'question': <int>[900],
    'puzzled': <int>[1200],
    'heart': <int>[180, 225, 270, 360, 540],
    'star': <int>[400, 800, 1000],
    'dizzy': <int>[700, 1400],
    'happy': <int>[350],
    'sleep': <int>[1800],
    'strain': <int>[125, 250],
  };
  for (final entry in animated.entries) {
    for (final ms in entry.value) {
      add('expr:${entry.key}@$ms', expression: entry.key, motion: true, ms: ms);
    }
  }
  return specs;
}

PotPose _pose({
  required String shapeId,
  required double diameter,
  PotMood mood = PotMood.idle,
  String? expression,
  bool motion = false,
  int ms = 0,
}) {
  final driver = PotFrameDriver();
  try {
    driver.update(
      presentation: PotPresentation(mood: mood, expression: expression),
      surface: PotSurface.dm,
      shapeId: shapeId,
      diameter: diameter,
      phaseSeed: 0,
      motion: motion,
      naturalIdle: true,
      mode: PotMode.creature,
    );
    if (ms > 0) driver.seek(Duration(milliseconds: ms));
    return driver.pose;
  } finally {
    driver.dispose();
  }
}

Rect _pointsBounds(List<Offset> points) {
  if (points.isEmpty) return Rect.zero;
  var minX = points.first.dx;
  var maxX = points.first.dx;
  var minY = points.first.dy;
  var maxY = points.first.dy;
  for (final point in points.skip(1)) {
    minX = math.min(minX, point.dx);
    maxX = math.max(maxX, point.dx);
    minY = math.min(minY, point.dy);
    maxY = math.max(maxY, point.dy);
  }
  return Rect.fromLTRB(minX, minY, maxX, maxY);
}

Path _transformedBody(PotPose pose, String shapeId, int seed) {
  final paths = PotPaths.resolve(shapeId, seed: seed);
  var bounds = paths.body.getBounds();
  for (final part in paths.parts) {
    bounds = bounds.expandToInclude(part.getBounds());
  }
  final origin = pose.bodyOriginBottom
      ? Offset(bounds.center.dx, bounds.bottom)
      : bounds.center;
  final matrix = Matrix4.identity()
    ..translateByDouble(pose.bodyOffset.dx, pose.bodyOffset.dy, 0, 1)
    ..translateByDouble(origin.dx, origin.dy, 0, 1);
  if (pose.bodySkewX != 0) matrix.multiply(Matrix4.skewX(pose.bodySkewX));
  matrix
    ..scaleByDouble(pose.bodyScaleX, pose.bodyScaleY, 1, 1)
    ..rotateZ(pose.bodyRotation)
    ..translateByDouble(-origin.dx, -origin.dy, 0, 1);
  return paths.body.transform(Float64List.fromList(matrix.storage));
}

Offset _eyePoint(Offset point, Offset origin, PotEyePose pose) {
  final dx = point.dx - origin.dx;
  final dy = point.dy - origin.dy;
  final cosine = math.cos(pose.rotation);
  final sine = math.sin(pose.rotation);
  final rotatedX = dx * cosine - dy * sine;
  final rotatedY = dx * sine + dy * cosine;
  return Offset(
    origin.dx + rotatedX * pose.scaleX,
    origin.dy + rotatedY * pose.scaleY,
  );
}

List<Offset> _samplePath(Path path, double spacing) {
  final samples = <Offset>[];
  for (final metric in path.computeMetrics()) {
    final count = math.max(8, (metric.length / spacing).ceil());
    for (var i = 0; i < count; i++) {
      samples.add(
        metric.getTangentForOffset(metric.length * i / count)!.position,
      );
    }
  }
  return samples;
}

class _BodyClearance {
  _BodyClearance(Path body, this.clearance) : _body = body {
    for (final point in _samplePath(body, 0.5)) {
      final x = (point.dx / clearance).floor();
      final y = (point.dy / clearance).floor();
      _cells.putIfAbsent(_key(x, y), () => <Offset>[]).add(point);
    }
  }

  final Path _body;
  final double clearance;
  final Map<int, List<Offset>> _cells = <int, List<Offset>>{};

  bool contains(Offset point) {
    if (!_body.contains(point)) return false;
    final x = (point.dx / clearance).floor();
    final y = (point.dy / clearance).floor();
    final limit = clearance * clearance;
    for (var dx = -1; dx <= 1; dx++) {
      for (var dy = -1; dy <= 1; dy++) {
        final cell = _cells[_key(x + dx, y + dy)];
        if (cell == null) continue;
        for (final boundary in cell) {
          final ddx = point.dx - boundary.dx;
          final ddy = point.dy - boundary.dy;
          if (ddx * ddx + ddy * ddy < limit) return false;
        }
      }
    }
    return true;
  }

  static int _key(int x, int y) => (x + 128) * 512 + (y + 128);
}

bool _eyesStayClear({
  required PotPose pose,
  required PircPotShape shape,
  required double factor,
  required _BodyClearance clearance,
}) {
  final left = _scaleEyePoints(
    pose.leftEyePoints,
    PircPotGeometry.eyeLeftCenter,
    factor,
  );
  final right = _scaleEyePoints(
    pose.rightEyePoints,
    PircPotGeometry.eyeRightCenter,
    factor,
  );
  final groupOrigin = _pointsBounds(<Offset>[...left, ...right]).center;
  final sides = <(List<Offset> points, PotEyePose eye)>[
    (left, pose.leftEye),
    (right, pose.rightEye),
  ];
  for (final (points, eyePose) in sides) {
    if (points.isEmpty) continue;
    final eyeOrigin = _pointsBounds(points).center;
    for (final sample in _samplePath(PotEyes.path(points), 0.75)) {
      final eye = _eyePoint(sample, eyeOrigin, eyePose);
      final group = Offset(
        groupOrigin.dx +
            pose.eyeGroupOffset.dx +
            (eye.dx - groupOrigin.dx) * pose.eyeGroupScale,
        groupOrigin.dy +
            pose.eyeGroupOffset.dy +
            (eye.dy - groupOrigin.dy) * pose.eyeGroupScale,
      );
      final placed = Offset(
        50 + (group.dx - 50) * shape.eyeScale,
        48 + shape.eyeDy + (group.dy - 48) * shape.eyeScale,
      );
      if (!clearance.contains(placed)) return false;
    }
  }
  return true;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('star4 needs the checked cap while other shapes keep 1.3', () {
    const cap = _star4SmallEyeFactor;
    expect(cap, greaterThan(1.0));
    expect(cap, lessThan(PircPot.smallEyeFactor));
    for (final shape in PircPotGeometry.shapes) {
      expect(
        _smallFactorFor(shape, 24),
        shape.id == 'star4' ? cap : PircPot.smallEyeFactor,
        reason: shape.id,
      );
      expect(_smallFactorFor(shape, 36), 1.0, reason: shape.id);
    }
    for (final seed in const <int>[1, 11, 48]) {
      final shape = PotPaths.resolve('random', seed: seed).shape;
      expect(_smallFactorFor(shape, 24), PircPot.smallEyeFactor);
      expect(_smallFactorFor(shape, 36), 1.0);
    }

    // Limiting pose measured for the cap: star4 at 20 px, received at 270 ms.
    final paths = PotPaths.resolve('star4');
    final pose = _pose(
      shapeId: 'star4',
      diameter: 20,
      mood: PotMood.received,
      motion: true,
      ms: 270,
    );
    final clearance = _BodyClearance(
      _transformedBody(pose, 'star4', 1),
      _minClearanceUnits,
    );
    expect(
      _eyesStayClear(
        pose: pose,
        shape: paths.shape,
        factor: PircPot.smallEyeFactor,
        clearance: clearance,
      ),
      isFalse,
    );
    expect(
      _eyesStayClear(
        pose: pose,
        shape: paths.shape,
        factor: cap,
        clearance: clearance,
      ),
      isTrue,
    );
  });

  test('all shapes and random seeds stay clear across states and poses', () {
    final targets = <(String, int)>[
      for (final shape in PircPotGeometry.shapes) (shape.id, 1),
      ('random', 1),
      ('random', 11),
      ('random', 48),
    ];
    for (final size in const <double>[20, 28, 32]) {
      for (final (shapeId, seed) in targets) {
        final paths = PotPaths.resolve(shapeId, seed: seed);
        final shape = paths.shape;
        final shapeSpecs = _poseSpecs(shape.id);
        for (final spec in shapeSpecs) {
          final pose = _pose(
            shapeId: shape.id,
            diameter: size,
            mood: spec.mood,
            expression: spec.expression,
            motion: spec.motion,
            ms: spec.ms,
          );
          final clearance = _BodyClearance(
            _transformedBody(pose, shape.id, seed),
            _minClearanceUnits,
          );
          expect(
            _eyesStayClear(
              pose: pose,
              shape: shape,
              factor: _smallFactorFor(shape, size),
              clearance: clearance,
            ),
            isTrue,
            reason: '$shapeId seed=$seed size=$size ${spec.label}',
          );
        }
      }
    }
  });

  test(
    'small-size fitting leaves automatic lighting and contrast unchanged',
    () {
      final pale = resolvePotColors(
        color: const Color(0xFFA9BCDD),
        background: const Color(0xFFFFFFFF),
      );
      expect(pale.adjusted, isFalse);
      expect(pale.eye, PircPot.eyeDark);
      expect(pale.letter, PircPot.eyeDark);

      final ink = resolvePotColors(
        color: const Color(0xFF363B44),
        background: const Color(0xFFFFFFFF),
      );
      expect(ink.eye, PircPot.eyeLight);
      expect(ink.letter, const Color(0xFFFFFFFF));

      const dark = Color(0xFF151517);
      final lifted = resolvePotColors(
        color: const Color(0xFF363B44),
        background: dark,
      );
      expect(lifted.adjusted, isTrue);
      expect(potContrastRatio(lifted.body, dark), greaterThanOrEqualTo(2.0));
      expect(lifted.eye, PircPot.eyeLight);
    },
  );
}
