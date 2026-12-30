import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_ui/src/components/pot_eyes.dart';

const _forms = <String>[
  'base',
  'wide',
  'bean',
  'tiny',
  'line',
  'flat',
  'small',
  'big',
  'happy',
  'chev',
  'heart',
  'star',
  'ring',
  'thin',
];

/// Reference hole of the `ring` form, from the prototype's eyeHole.
const _ringHole = <String, List<Offset>>{
  'L:ring': <Offset>[
    Offset(37, 42.8),
    Offset(39.1, 43.3626933041054),
    Offset(40.6373066958946, 44.9),
    Offset(41.2, 47),
    Offset(40.6373066958946, 49.1),
    Offset(39.1, 50.6373066958946),
    Offset(37, 51.2),
    Offset(34.9, 50.6373066958946),
    Offset(33.3626933041054, 49.1),
    Offset(32.8, 47),
    Offset(33.3626933041054, 44.9),
    Offset(34.9, 43.3626933041054),
  ],
  'R:ring': <Offset>[
    Offset(63, 42.8),
    Offset(65.1, 43.3626933041054),
    Offset(66.6373066958946, 44.9),
    Offset(67.2, 47),
    Offset(66.6373066958946, 49.1),
    Offset(65.1, 50.6373066958946),
    Offset(63, 51.2),
    Offset(60.9, 50.6373066958946),
    Offset(59.3626933041054, 49.1),
    Offset(58.8, 47),
    Offset(59.3626933041054, 44.9),
    Offset(60.9, 43.3626933041054),
  ],
};

/// Reference normalized points from the F prototype
/// (`BotF.dc.html` eyeForm + eyePath) for the long capsule at scale 1.
const _reference = <String, List<Offset>>{
  'L:ring': <Offset>[
    Offset(37, 39.5),
    Offset(40.75, 40.5048094716167),
    Offset(43.4951905283833, 43.25),
    Offset(44.5, 47),
    Offset(43.4951905283833, 50.75),
    Offset(40.75, 53.4951905283833),
    Offset(37, 54.5),
    Offset(33.25, 53.4951905283833),
    Offset(30.5048094716167, 50.75),
    Offset(29.5, 47),
    Offset(30.5048094716167, 43.25),
    Offset(33.25, 40.5048094716167),
  ],
  'L:thin': <Offset>[
    Offset(31.0073564766381, 45.3562449914293),
    Offset(34.1961158508618, 47.6332538169186),
    Offset(37, 48.3),
    Offset(39.8038841491382, 47.6332538169186),
    Offset(42.9926435233619, 45.3562449914293),
    Offset(44.9437550085707, 45.6926435233619),
    Offset(44.6073564766381, 47.6437550085707),
    Offset(40.9961158508618, 50.1667461830814),
    Offset(37, 51.1),
    Offset(33.0038841491382, 50.1667461830814),
    Offset(29.3926435233619, 47.6437550085707),
    Offset(29.0562449914293, 45.6926435233619),
  ],
  'R:ring': <Offset>[
    Offset(63, 39.5),
    Offset(66.75, 40.5048094716167),
    Offset(69.4951905283833, 43.25),
    Offset(70.5, 47),
    Offset(69.4951905283833, 50.75),
    Offset(66.75, 53.4951905283833),
    Offset(63, 54.5),
    Offset(59.25, 53.4951905283833),
    Offset(56.5048094716167, 50.75),
    Offset(55.5, 47),
    Offset(56.5048094716167, 43.25),
    Offset(59.25, 40.5048094716167),
  ],
  'R:thin': <Offset>[
    Offset(57.0073564766381, 45.3562449914293),
    Offset(60.1961158508618, 47.6332538169186),
    Offset(63, 48.3),
    Offset(65.8038841491382, 47.6332538169186),
    Offset(68.9926435233619, 45.3562449914293),
    Offset(70.9437550085707, 45.6926435233619),
    Offset(70.6073564766381, 47.6437550085707),
    Offset(66.9961158508618, 50.1667461830814),
    Offset(63, 51.1),
    Offset(59.0038841491382, 50.1667461830814),
    Offset(55.3926435233619, 47.6437550085707),
    Offset(55.0562449914293, 45.6926435233619),
  ],
  'L:base': <Offset>[
    Offset(37, 38.5),
    Offset(40.4022009233237, 40.2372720659124),
    Offset(41.2, 44.0342184758205),
    Offset(41.2, 48),
    Offset(41.2, 51.9657815241795),
    Offset(40.4022009233237, 55.7627279340876),
    Offset(37, 57.5),
    Offset(33.5977990766763, 55.7627279340876),
    Offset(32.8, 51.9657815241795),
    Offset(32.8, 48),
    Offset(32.8, 44.0342184758205),
    Offset(33.5977990766763, 40.2372720659124),
  ],
  'L:wide': <Offset>[
    Offset(37, 39.5),
    Offset(40.75, 40.5048094716167),
    Offset(43.4951905283833, 43.25),
    Offset(44.5, 47),
    Offset(43.4951905283833, 50.75),
    Offset(40.75, 53.4951905283833),
    Offset(37, 54.5),
    Offset(33.25, 53.4951905283833),
    Offset(30.5048094716167, 50.75),
    Offset(29.5, 47),
    Offset(30.5048094716167, 43.25),
    Offset(33.25, 40.5048094716167),
  ],
  'L:bean': <Offset>[
    Offset(37, 45.6),
    Offset(38.7, 46.0555136271329),
    Offset(39.9444863728671, 47.3),
    Offset(40.4, 49),
    Offset(39.9444863728671, 50.7),
    Offset(38.7, 51.9444863728671),
    Offset(37, 52.4),
    Offset(35.3, 51.9444863728671),
    Offset(34.0555136271329, 50.7),
    Offset(33.6, 49),
    Offset(34.0555136271329, 47.3),
    Offset(35.3, 46.0555136271329),
  ],
  'L:tiny': <Offset>[
    Offset(37, 46.5),
    Offset(37.75, 46.7009618943233),
    Offset(38.2990381056767, 47.25),
    Offset(38.5, 48),
    Offset(38.2990381056767, 48.75),
    Offset(37.75, 49.2990381056767),
    Offset(37, 49.5),
    Offset(36.25, 49.2990381056767),
    Offset(35.7009618943233, 48.75),
    Offset(35.5, 48),
    Offset(35.7009618943233, 47.25),
    Offset(36.25, 46.7009618943233),
  ],
  'L:line': <Offset>[
    Offset(37, 46.7),
    Offset(39.6042771838761, 46.7),
    Offset(42.1765422299815, 46.9176058795072),
    Offset(43.5, 49),
    Offset(42.1765422299815, 51.0823941204928),
    Offset(39.6042771838761, 51.3),
    Offset(37, 51.3),
    Offset(34.3957228161239, 51.3),
    Offset(31.8234577700185, 51.0823941204928),
    Offset(30.5, 49),
    Offset(31.8234577700185, 46.9176058795072),
    Offset(34.3957228161239, 46.7),
  ],
  'L:flat': <Offset>[
    Offset(37, 48),
    Offset(39.5707963267949, 48),
    Offset(41.9642781177792, 48.7324878223008),
    Offset(43, 51),
    Offset(41.9642781177792, 53.2675121776992),
    Offset(39.5707963267949, 54),
    Offset(37, 54),
    Offset(34.4292036732051, 54),
    Offset(32.0357218822208, 53.2675121776992),
    Offset(31, 51),
    Offset(32.0357218822208, 48.7324878223009),
    Offset(34.4292036732051, 48),
  ],
  'L:small': <Offset>[
    Offset(37, 44.49),
    Offset(38.9732765355278, 45.4976177982292),
    Offset(39.436, 47.6998467159759),
    Offset(39.436, 50),
    Offset(39.436, 52.3001532840241),
    Offset(38.9732765355278, 54.5023822017708),
    Offset(37, 55.51),
    Offset(35.0267234644722, 54.5023822017708),
    Offset(34.564, 52.3001532840241),
    Offset(34.564, 50),
    Offset(34.564, 47.6998467159759),
    Offset(35.0267234644722, 45.4976177982292),
  ],
  'L:big': <Offset>[
    Offset(37, 35.55),
    Offset(40.7424210156561, 37.4609992725037),
    Offset(41.62, 41.6376403234025),
    Offset(41.62, 46),
    Offset(41.62, 50.3623596765975),
    Offset(40.7424210156561, 54.5390007274963),
    Offset(37, 56.45),
    Offset(33.2575789843439, 54.5390007274963),
    Offset(32.38, 50.3623596765975),
    Offset(32.38, 46),
    Offset(32.38, 41.6376403234025),
    Offset(33.2575789843439, 37.4609992725037),
  ],
  'L:happy': <Offset>[
    Offset(37, 42.4),
    Offset(42.1795937573991, 44.7616689376822),
    Offset(45.8249131953383, 49.9703721782049),
    Offset(45.1296278217951, 53.7249131953383),
    Offset(41.3750868046617, 53.0296278217951),
    Offset(38.4204062426009, 48.6383310623179),
    Offset(37, 47.8),
    Offset(35.5795937573991, 48.6383310623179),
    Offset(32.6249131953383, 53.0296278217951),
    Offset(28.8703721782049, 53.7249131953383),
    Offset(28.1750868046617, 49.9703721782049),
    Offset(31.8204062426009, 44.7616689376822),
  ],
  'L:chev': <Offset>[
    Offset(33.758799511253, 40.1957207005374),
    Offset(38.0203404316955, 43.1694893524567),
    Offset(43.7, 48),
    Offset(38.0203404316955, 52.8305106475433),
    Offset(33.758799511253, 55.8042792994626),
    Offset(30.6957207005374, 55.258799511253),
    Offset(31.241200488747, 52.1957207005374),
    Offset(35.5796595683045, 49.1694893524567),
    Offset(39.3, 48),
    Offset(35.5796595683045, 46.8305106475433),
    Offset(31.241200488747, 43.8042792994626),
    Offset(30.6957207005374, 40.741200488747),
  ],
  'L:heart': <Offset>[
    Offset(42.1961524227066, 43.75),
    Offset(45, 47.5),
    Offset(42.1961524227066, 52.25),
    Offset(38, 56.1291651245988),
    Offset(37, 58),
    Offset(36, 56.1291651245989),
    Offset(31.8038475772934, 52.25),
    Offset(29, 47.5),
    Offset(31.8038475772934, 43.75),
    Offset(36, 44.8708348754011),
    Offset(37, 47),
    Offset(38, 44.8708348754012),
  ],
  'L:star': <Offset>[
    Offset(37, 38.5),
    Offset(38.6328125, 45.1718857907664),
    Offset(39.8281142092336, 46.3671875),
    Offset(46.5, 48),
    Offset(39.8281142092336, 49.6328125),
    Offset(38.6328125, 50.8281142092336),
    Offset(37, 57.5),
    Offset(35.3671875, 50.8281142092336),
    Offset(34.1718857907664, 49.6328125),
    Offset(27.5, 48),
    Offset(34.1718857907664, 46.3671875),
    Offset(35.3671875, 45.1718857907664),
  ],
  'R:base': <Offset>[
    Offset(63, 38.5),
    Offset(66.4022009233237, 40.2372720659124),
    Offset(67.2, 44.0342184758205),
    Offset(67.2, 48),
    Offset(67.2, 51.9657815241795),
    Offset(66.4022009233237, 55.7627279340876),
    Offset(63, 57.5),
    Offset(59.5977990766763, 55.7627279340876),
    Offset(58.8, 51.9657815241795),
    Offset(58.8, 48),
    Offset(58.8, 44.0342184758205),
    Offset(59.5977990766763, 40.2372720659124),
  ],
  'R:wide': <Offset>[
    Offset(63, 39.5),
    Offset(66.75, 40.5048094716167),
    Offset(69.4951905283833, 43.25),
    Offset(70.5, 47),
    Offset(69.4951905283833, 50.75),
    Offset(66.75, 53.4951905283833),
    Offset(63, 54.5),
    Offset(59.25, 53.4951905283833),
    Offset(56.5048094716167, 50.75),
    Offset(55.5, 47),
    Offset(56.5048094716167, 43.25),
    Offset(59.25, 40.5048094716167),
  ],
  'R:bean': <Offset>[
    Offset(63, 45.6),
    Offset(64.7, 46.0555136271329),
    Offset(65.9444863728671, 47.3),
    Offset(66.4, 49),
    Offset(65.9444863728671, 50.7),
    Offset(64.7, 51.9444863728671),
    Offset(63, 52.4),
    Offset(61.3, 51.9444863728671),
    Offset(60.0555136271329, 50.7),
    Offset(59.6, 49),
    Offset(60.0555136271329, 47.3),
    Offset(61.3, 46.0555136271329),
  ],
  'R:tiny': <Offset>[
    Offset(63, 46.5),
    Offset(63.75, 46.7009618943233),
    Offset(64.2990381056767, 47.25),
    Offset(64.5, 48),
    Offset(64.2990381056767, 48.75),
    Offset(63.75, 49.2990381056767),
    Offset(63, 49.5),
    Offset(62.25, 49.2990381056767),
    Offset(61.7009618943233, 48.75),
    Offset(61.5, 48),
    Offset(61.7009618943233, 47.25),
    Offset(62.25, 46.7009618943233),
  ],
  'R:line': <Offset>[
    Offset(63, 46.7),
    Offset(65.6042771838761, 46.7),
    Offset(68.1765422299815, 46.9176058795072),
    Offset(69.5, 49),
    Offset(68.1765422299815, 51.0823941204928),
    Offset(65.6042771838761, 51.3),
    Offset(63, 51.3),
    Offset(60.3957228161239, 51.3),
    Offset(57.8234577700185, 51.0823941204928),
    Offset(56.5, 49),
    Offset(57.8234577700185, 46.9176058795072),
    Offset(60.3957228161239, 46.7),
  ],
  'R:flat': <Offset>[
    Offset(63, 48),
    Offset(65.5707963267949, 48),
    Offset(67.9642781177792, 48.7324878223008),
    Offset(69, 51),
    Offset(67.9642781177792, 53.2675121776992),
    Offset(65.5707963267949, 54),
    Offset(63, 54),
    Offset(60.4292036732051, 54),
    Offset(58.0357218822208, 53.2675121776992),
    Offset(57, 51),
    Offset(58.0357218822208, 48.7324878223009),
    Offset(60.4292036732051, 48),
  ],
  'R:small': <Offset>[
    Offset(63, 44.49),
    Offset(64.9732765355277, 45.4976177982292),
    Offset(65.436, 47.6998467159759),
    Offset(65.436, 50),
    Offset(65.436, 52.3001532840241),
    Offset(64.9732765355277, 54.5023822017708),
    Offset(63, 55.51),
    Offset(61.0267234644722, 54.5023822017708),
    Offset(60.564, 52.3001532840241),
    Offset(60.564, 50),
    Offset(60.564, 47.6998467159759),
    Offset(61.0267234644722, 45.4976177982292),
  ],
  'R:big': <Offset>[
    Offset(63, 35.55),
    Offset(66.7424210156561, 37.4609992725037),
    Offset(67.62, 41.6376403234025),
    Offset(67.62, 46),
    Offset(67.62, 50.3623596765975),
    Offset(66.7424210156561, 54.5390007274963),
    Offset(63, 56.45),
    Offset(59.2575789843439, 54.5390007274963),
    Offset(58.38, 50.3623596765975),
    Offset(58.38, 46),
    Offset(58.38, 41.6376403234025),
    Offset(59.2575789843439, 37.4609992725037),
  ],
  'R:happy': <Offset>[
    Offset(63, 42.4),
    Offset(68.1795937573991, 44.7616689376822),
    Offset(71.8249131953383, 49.9703721782049),
    Offset(71.1296278217951, 53.7249131953383),
    Offset(67.3750868046617, 53.0296278217951),
    Offset(64.4204062426009, 48.6383310623179),
    Offset(63, 47.8),
    Offset(61.5795937573991, 48.6383310623179),
    Offset(58.6249131953383, 53.0296278217951),
    Offset(54.8703721782049, 53.7249131953383),
    Offset(54.1750868046617, 49.9703721782049),
    Offset(57.8204062426009, 44.7616689376822),
  ],
  'R:chev': <Offset>[
    Offset(66.241200488747, 40.1957207005374),
    Offset(69.3042792994626, 40.741200488747),
    Offset(68.758799511253, 43.8042792994626),
    Offset(64.4203404316955, 46.8305106475433),
    Offset(60.7, 48),
    Offset(64.4203404316955, 49.1694893524567),
    Offset(68.758799511253, 52.1957207005374),
    Offset(69.3042792994626, 55.258799511253),
    Offset(66.241200488747, 55.8042792994626),
    Offset(61.9796595683045, 52.8305106475433),
    Offset(56.3, 48),
    Offset(61.9796595683045, 43.1694893524567),
  ],
  'R:heart': <Offset>[
    Offset(68.1961524227066, 43.75),
    Offset(71, 47.5),
    Offset(68.1961524227066, 52.25),
    Offset(64, 56.1291651245988),
    Offset(63, 58),
    Offset(62, 56.1291651245989),
    Offset(57.8038475772934, 52.25),
    Offset(55, 47.5),
    Offset(57.8038475772934, 43.75),
    Offset(62, 44.8708348754011),
    Offset(63, 47),
    Offset(64, 44.8708348754012),
  ],
  'R:star': <Offset>[
    Offset(63, 38.5),
    Offset(64.6328125, 45.1718857907664),
    Offset(65.8281142092336, 46.3671875),
    Offset(72.5, 48),
    Offset(65.8281142092336, 49.6328125),
    Offset(64.6328125, 50.8281142092336),
    Offset(63, 57.5),
    Offset(61.3671875, 50.8281142092336),
    Offset(60.1718857907664, 49.6328125),
    Offset(53.5, 48),
    Offset(60.1718857907664, 46.3671875),
    Offset(61.3671875, 45.1718857907664),
  ],
};

Path _referencePath(List<Offset> points) {
  final path = Path();
  final count = points.length;
  path.moveTo(points[0].dx, points[0].dy);
  for (var i = 0; i < count; i++) {
    final p0 = points[(i - 1 + count) % count];
    final p1 = points[i];
    final p2 = points[(i + 1) % count];
    final p3 = points[(i + 2) % count];
    path.cubicTo(
      p1.dx + (p2.dx - p0.dx) / 6,
      p1.dy + (p2.dy - p0.dy) / 6,
      p2.dx - (p3.dx - p1.dx) / 6,
      p2.dy - (p3.dy - p1.dy) / 6,
      p2.dx,
      p2.dy,
    );
  }
  path.close();
  return path;
}

double _pathLength(Path path) =>
    path.computeMetrics().fold(0, (sum, metric) => sum + metric.length);

Offset _pointAt(Path path, double fraction) {
  final metric = path.computeMetrics().single;
  return metric.getTangentForOffset(metric.length * fraction)!.position;
}

void main() {
  test('long capsule base eye matches the §3.3 12-point vector', () {
    final points = PotEyes.points('base', left: true);
    expect(points, hasLength(12));
    const vector = <Offset>[
      Offset(37, 38.5),
      Offset(40.4, 40.24),
      Offset(41.2, 44.03),
      Offset(41.2, 48),
      Offset(41.2, 51.97),
      Offset(40.4, 55.76),
      Offset(37, 57.5),
      Offset(33.6, 55.76),
      Offset(32.8, 51.97),
      Offset(32.8, 48),
      Offset(32.8, 44.03),
      Offset(33.6, 40.24),
    ];
    for (var i = 0; i < points.length; i++) {
      expect(points[i].dx, closeTo(vector[i].dx, 0.005));
      expect(points[i].dy, closeTo(vector[i].dy, 0.005));
    }
  });

  test(
    'only the ring form has a visible hole, and it opens from the middle',
    () {
      for (final left in [true, false]) {
        final hole = PotEyes.hole('ring', left: left);
        final expected = _ringHole[left ? 'L:ring' : 'R:ring']!;
        for (var i = 0; i < 12; i++) {
          expect((hole[i] - expected[i]).distance, lessThan(1e-8));
        }
        final center = Offset(left ? 37 : 63, 47);
        Path ring(List<Offset> hole) =>
            PotEyes.path(PotEyes.points('ring', left: left), hole: hole);
        expect(ring(hole).contains(center), isFalse);
        expect(ring(hole).contains(center + const Offset(6, 0)), isTrue);

        for (final form in _forms.where((form) => form != 'ring')) {
          final points = PotEyes.points(form, left: left);
          final hole = PotEyes.hole(form, left: left);
          expect(hole, hasLength(12), reason: form);
          expect(hole.toSet(), hasLength(1), reason: form);
          expect(
            PotEyes.path(points, hole: hole).computeMetrics(),
            hasLength(1),
            reason: form,
          );
        }
      }
    },
  );

  test('all forms and both sides match the prototype vectors', () {
    for (final form in _forms) {
      for (final left in [true, false]) {
        final key = '${left ? 'L' : 'R'}:$form';
        final actual = PotEyes.points(form, left: left);
        final expected = _reference[key]!;
        expect(actual, hasLength(12), reason: key);
        for (var i = 0; i < 12; i++) {
          expect(
            actual[i].dx,
            closeTo(expected[i].dx, 1e-8),
            reason: '$key[$i]',
          );
          expect(
            actual[i].dy,
            closeTo(expected[i].dy, 1e-8),
            reason: '$key[$i]',
          );
        }
      }
    }
  });

  test('points are immutable and normalized clockwise from the top', () {
    for (final form in _forms) {
      for (final left in [true, false]) {
        final points = PotEyes.points(form, left: left);
        expect(points, hasLength(12));
        expect(() => points.add(Offset.zero), throwsUnsupportedError);
        expect(() => points[0] = Offset.zero, throwsUnsupportedError);
        var area = 0.0;
        for (var i = 0; i < points.length; i++) {
          final p = points[i];
          final q = points[(i + 1) % points.length];
          area += p.dx * q.dy - q.dx * p.dy;
          expect(p.dx.isFinite, isTrue);
          expect(p.dy.isFinite, isTrue);
        }
        expect(area, greaterThan(0), reason: '$left $form');
        for (var i = 1; i < points.length; i++) {
          expect(points[i].dy, greaterThanOrEqualTo(points[0].dy - 1e-6));
        }
      }
    }
  });

  test('unknown forms fall back to base', () {
    final base = PotEyes.points('base', left: true);
    final unknown = PotEyes.points('not-a-form', left: true);
    expect(unknown, base);
  });

  test('path builds the closed Catmull-Rom outline for every form', () {
    for (final form in _forms) {
      for (final left in [true, false]) {
        final points = PotEyes.points(form, left: left);
        final path = PotEyes.path(points);
        final expected = _referencePath(points);
        final metrics = path.computeMetrics().toList();
        expect(metrics, hasLength(1), reason: '$left $form');
        expect(metrics.single.isClosed, isTrue);
        expect(metrics.single.length, greaterThan(1));
        expect(
          _pathLength(path),
          closeTo(_pathLength(expected), 1e-6),
          reason: '$left $form',
        );
        final bounds = path.getBounds();
        final expectedBounds = expected.getBounds();
        expect(bounds.left, closeTo(expectedBounds.left, 1e-6));
        expect(bounds.top, closeTo(expectedBounds.top, 1e-6));
        expect(bounds.right, closeTo(expectedBounds.right, 1e-6));
        expect(bounds.bottom, closeTo(expectedBounds.bottom, 1e-6));
        for (final fraction in [0.0, 0.25, 0.5, 0.75]) {
          final p = _pointAt(path, fraction);
          final q = _pointAt(expected, fraction);
          expect(p.dx, closeTo(q.dx, 1e-5));
          expect(p.dy, closeTo(q.dy, 1e-5));
        }
      }
    }
  });

  test('path keeps a morph midpoint continuous without reordering', () {
    final base = PotEyes.points('base', left: true);
    final heart = PotEyes.points('heart', left: true);
    final mid = <Offset>[
      for (var i = 0; i < 12; i++) Offset.lerp(base[i], heart[i], 0.5)!,
    ];
    final path = PotEyes.path(mid);
    expect(path.computeMetrics().toList(), hasLength(1));
    expect(path.getBounds().width, greaterThan(0));
    expect(PotEyes.path(const <Offset>[]).computeMetrics(), isEmpty);
  });
}
