import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_ui/pirc_ui.dart';
import 'package:pirc_ui/src/components/pot_eyes.dart';
import 'package:pirc_ui/src/components/pot_pose.dart';

PotFrameDriver _driver({
  PotPresentation presentation = const PotPresentation(),
  PotSurface surface = PotSurface.dm,
  String shapeId = 'blob',
  double diameter = 48,
  int phaseSeed = 0,
  bool motion = true,
  bool naturalIdle = true,
  PotMode mode = PotMode.creature,
}) {
  return PotFrameDriver()..update(
    presentation: presentation,
    surface: surface,
    shapeId: shapeId,
    diameter: diameter,
    phaseSeed: phaseSeed,
    motion: motion,
    naturalIdle: naturalIdle,
    mode: mode,
  );
}

void _expectPoint(List<Offset> actual, List<Offset> expected) {
  expect(actual.length, expected.length);
  for (var i = 0; i < expected.length; i++) {
    expect(actual[i].dx, closeTo(expected[i].dx, 1e-6), reason: 'x at $i');
    expect(actual[i].dy, closeTo(expected[i].dy, 1e-6), reason: 'y at $i');
  }
}

void _expectIdentityBody(PotPose pose) {
  expect(pose.bodyOffset, Offset.zero);
  expect(pose.bodyScaleX, 1);
  expect(pose.bodyScaleY, 1);
  expect(pose.bodyRotation, 0);
  expect(pose.bodySkewX, 0);
}

void main() {
  group('pure resolution', () {
    test('mood is idle only on the static history surface', () {
      for (final mood in PotMood.values) {
        expect(
          resolvePotMood(
            presentation: PotPresentation(mood: mood),
            surface: PotSurface.dm,
          ),
          mood,
        );
        expect(
          resolvePotMood(
            presentation: PotPresentation(mood: mood),
            surface: PotSurface.history,
          ),
          PotMood.idle,
        );
      }
    });

    test('expressions are limited to the 15 whitelisted ids', () {
      expect(potExpressions.length, 15);
      expect(potExpressions, PircPotGeometry.expressions.keys.toSet());
      for (final id in potExpressions) {
        expect(sanitizePotExpression(id), id);
      }
      expect(sanitizePotExpression(''), isNull);
      expect(sanitizePotExpression('unknown'), isNull);
      expect(sanitizePotExpression(null), isNull);
    });

    test(
      'badges are never shown on creature or history, lead only in groups',
      () {
        final presentation = const PotPresentation(
          mood: PotMood.working,
          badge: PotBadge.working,
        );
        expect(
          resolvePotBadge(
            presentation: presentation,
            surface: PotSurface.dm,
            mode: PotMode.creature,
          ),
          isNull,
        );
        expect(
          resolvePotBadge(
            presentation: presentation,
            surface: PotSurface.history,
            mode: PotMode.solid,
          ),
          isNull,
        );
        expect(
          resolvePotBadge(
            presentation: presentation,
            surface: PotSurface.dm,
            mode: PotMode.solid,
          ),
          PotBadge.working,
        );
        const noBadge = PotPresentation(mood: PotMood.working);
        expect(
          resolvePotBadge(
            presentation: noBadge,
            surface: PotSurface.dm,
            mode: PotMode.image,
          ),
          isNull,
        );
        const lead = PotPresentation(mood: PotMood.idle, badge: PotBadge.lead);
        expect(
          resolvePotBadge(
            presentation: lead,
            surface: PotSurface.dm,
            mode: PotMode.solid,
          ),
          isNull,
        );
        expect(
          resolvePotBadge(
            presentation: lead,
            surface: PotSurface.group,
            mode: PotMode.solid,
          ),
          PotBadge.lead,
        );
      },
    );
  });

  group('static reduced poses', () {
    test('all nine states keep their documented still look', () {
      final cases =
          <
            PotMood,
            ({
              Offset group,
              double scale,
              String left,
              String right,
              double eyeY,
              bool gray,
            })
          >{
            PotMood.idle: (
              group: Offset.zero,
              scale: 1,
              left: 'base',
              right: 'base',
              eyeY: 1,
              gray: false,
            ),
            PotMood.received: (
              group: const Offset(0, -3),
              scale: 1.14,
              left: 'base',
              right: 'base',
              eyeY: 1,
              gray: false,
            ),
            PotMood.thinking: (
              group: const Offset(-5, -3),
              scale: 1,
              left: 'base',
              right: 'base',
              eyeY: .78,
              gray: false,
            ),
            PotMood.replying: (
              group: Offset.zero,
              scale: 1,
              left: 'base',
              right: 'base',
              eyeY: .55,
              gray: false,
            ),
            PotMood.working: (
              group: const Offset(0, 3),
              scale: 1,
              left: 'base',
              right: 'base',
              eyeY: .82,
              gray: false,
            ),
            PotMood.waiting: (
              group: const Offset(0, -7),
              scale: 1,
              left: 'base',
              right: 'base',
              eyeY: 1,
              gray: false,
            ),
            PotMood.done: (
              group: Offset.zero,
              scale: 1,
              left: 'happy',
              right: 'happy',
              eyeY: 1,
              gray: false,
            ),
            PotMood.paused: (
              group: const Offset(0, 2),
              scale: 1,
              left: 'line',
              right: 'line',
              eyeY: 1,
              gray: false,
            ),
            PotMood.off: (
              group: const Offset(0, 3),
              scale: 1,
              left: 'line',
              right: 'line',
              eyeY: 1,
              gray: true,
            ),
          };
      for (final entry in cases.entries) {
        final driver = _driver(
          presentation: PotPresentation(mood: entry.key),
          surface: PotSurface.dm,
          diameter: 88,
          motion: false,
        );
        final pose = driver.pose;
        final expected = entry.value;
        expect(driver.needsTicker, isFalse, reason: entry.key.name);
        expect(driver.nextWake, isNull, reason: entry.key.name);
        expect(pose.eyeGroupOffset, expected.group, reason: entry.key.name);
        expect(pose.eyeGroupScale, closeTo(expected.scale, 1e-9));
        expect(pose.leftForm, expected.left);
        expect(pose.rightForm, expected.right);
        expect(pose.leftEye.scaleY, closeTo(expected.eyeY, 1e-9));
        expect(pose.rightEye.scaleY, closeTo(expected.eyeY, 1e-9));
        expect(pose.grayscale, expected.gray);
        expect(pose.opacity, expected.gray ? .5 : 1);
        _expectIdentityBody(pose);
        _expectPoint(
          pose.leftEyePoints,
          PotEyes.points(expected.left, left: true),
        );
        _expectPoint(
          pose.rightEyePoints,
          PotEyes.points(expected.right, left: false),
        );
      }
    });

    test('animate false gives the same static state looks with motion on', () {
      for (final mood in PotMood.values) {
        final driver = _driver(
          presentation: PotPresentation(mood: mood, animate: false),
          motion: true,
          diameter: 48,
        );
        expect(driver.needsTicker, isFalse);
        expect(driver.nextWake, isNull);
        final staticDriver = _driver(
          presentation: PotPresentation(mood: mood),
          motion: false,
          diameter: 48,
        );
        final a = driver.pose;
        final b = staticDriver.pose;
        expect(a.eyeGroupOffset, b.eyeGroupOffset);
        expect(a.eyeGroupScale, closeTo(b.eyeGroupScale, 1e-9));
        expect(a.leftEye.scaleY, closeTo(b.leftEye.scaleY, 1e-9));
        expect(a.grayscale, b.grayscale);
      }
    });

    test('static expressions keep their offsets and base tilt', () {
      final baseRotation = <String, double>{
        'question': -7,
        'puzzled': -9,
        'wink': 5,
      };
      for (final expression in potExpressions) {
        final driver = _driver(
          presentation: PotPresentation(expression: expression),
          motion: false,
        );
        final pose = driver.pose;
        expect(pose.expression, expression);
        expect(pose.leftForm, PircPotGeometry.expressionToEyes[expression]![0]);
        expect(
          pose.rightForm,
          PircPotGeometry.expressionToEyes[expression]![1],
        );
        expect(
          pose.eyeGroupOffset,
          PircPotGeometry.expressions[expression]!.eyesOffset ?? Offset.zero,
        );
        expect(
          pose.bodyRotation,
          closeTo((baseRotation[expression] ?? 0) * math.pi / 180, 1e-9),
        );
        expect(driver.needsTicker, isFalse);
        expect(pose.spiralOpacity, expression == 'dizzy' ? 1 : 0);
        expect(pose.spiralScale, expression == 'dizzy' ? 1 : 0);
      }
    });
  });

  group('received and state animation', () {
    test('received reaches eye 60% keyframe at 270 ms and holds', () {
      final driver = _driver(
        presentation: const PotPresentation(mood: PotMood.received),
        diameter: 88,
      );
      expect(driver.needsTicker, isTrue);
      driver.seek(const Duration(milliseconds: 180));
      var pose = driver.pose;
      expect(pose.bodyOffset.dy, closeTo(-5, 1e-9));
      expect(pose.bodyScaleX, closeTo(1.03, 1e-9));
      expect(pose.bodyScaleY, closeTo(.97, 1e-9));

      driver.seek(const Duration(milliseconds: 270));
      pose = driver.pose;
      expect(pose.eyeGroupOffset.dx, closeTo(0, 1e-9));
      expect(pose.eyeGroupOffset.dy, closeTo(-4, 1e-9));
      expect(pose.eyeGroupScale, closeTo(1.2, 1e-9));
      expect(driver.needsTicker, isTrue);

      driver.seek(const Duration(milliseconds: 450));
      pose = driver.pose;
      expect(pose.eyeGroupOffset, const Offset(0, -3));
      expect(pose.eyeGroupScale, closeTo(1.14, 1e-9));
      expect(pose.bodyOffset, Offset.zero);
      expect(pose.bodyScaleX, 1);
      expect(driver.needsTicker, isFalse);
      expect(driver.nextWake, isNull);
    });

    test('thinking loops through four gaze stops on a 4 s cycle', () {
      final driver = _driver(
        presentation: const PotPresentation(mood: PotMood.thinking),
      );
      expect(driver.needsTicker, isTrue);
      expect(driver.pose.eyeGroupOffset, const Offset(-5, -3));
      expect(driver.pose.leftEye.scaleY, closeTo(.78, 1e-9));
      driver.seek(const Duration(milliseconds: 1040));
      expect(driver.pose.eyeGroupOffset.dx, closeTo(5, 1e-9));
      expect(driver.pose.eyeGroupOffset.dy, closeTo(-4, 1e-9));
      driver.seek(const Duration(milliseconds: 2040));
      expect(driver.pose.eyeGroupOffset.dx, closeTo(4, 1e-9));
      expect(driver.pose.eyeGroupOffset.dy, closeTo(3, 1e-9));
      driver.seek(const Duration(milliseconds: 3040));
      expect(driver.pose.eyeGroupOffset.dx, closeTo(-4, 1e-9));
      expect(driver.pose.eyeGroupOffset.dy, closeTo(2, 1e-9));
      driver.seek(const Duration(milliseconds: 4000));
      expect(driver.pose.eyeGroupOffset.dx, closeTo(-5, 1e-9));
      expect(driver.pose.eyeGroupOffset.dy, closeTo(-3, 1e-9));
    });

    test('replying stretches each eye with the 90 ms right-eye offset', () {
      final driver = _driver(
        presentation: const PotPresentation(mood: PotMood.replying),
      );
      expect(driver.needsTicker, isTrue);
      driver.seek(const Duration(milliseconds: 450));
      expect(driver.pose.leftEye.scaleY, closeTo(.55, 1e-9));
      expect(driver.pose.rightEye.scaleY, greaterThan(.55));
      driver.seek(const Duration(milliseconds: 540));
      expect(driver.pose.rightEye.scaleY, closeTo(.55, 1e-9));
      expect(driver.pose.leftEye.scaleY, greaterThan(.55));
    });

    test('working breathes and blinks at 6.4 s', () {
      final driver = _driver(
        presentation: const PotPresentation(mood: PotMood.working),
        surface: PotSurface.list,
      );
      expect(driver.needsTicker, isTrue);
      expect(driver.pose.leftEye.scaleY, closeTo(.82, 1e-9));
      driver.seek(const Duration(milliseconds: 1200));
      expect(driver.pose.bodyScaleX, closeTo(1.045, 1e-9));
      expect(driver.pose.bodyScaleY, closeTo(1.035, 1e-9));
      driver.seek(const Duration(milliseconds: 6144));
      expect(driver.pose.leftEye.scaleY, closeTo(.08, 1e-9));
      expect(driver.pose.rightEye.scaleY, closeTo(.08, 1e-9));
      driver.seek(const Duration(milliseconds: 6400));
      expect(driver.pose.leftEye.scaleY, closeTo(.82, 1e-9));
    });

    test('waiting nudges only outside the quiet list', () {
      final driver = _driver(
        presentation: const PotPresentation(mood: PotMood.waiting),
      );
      expect(driver.needsTicker, isTrue);
      driver.seek(const Duration(milliseconds: 2752));
      expect(driver.pose.bodyOffset.dy, closeTo(-3, 1e-9));
      driver.seek(const Duration(milliseconds: 2944));
      expect(driver.pose.bodyOffset.dy, closeTo(0, 1e-9));

      final list = _driver(
        presentation: const PotPresentation(
          mood: PotMood.waiting,
          animate: true,
        ),
        surface: PotSurface.list,
      );
      expect(list.needsTicker, isFalse);
      expect(list.nextWake, isNull);
      list.seek(const Duration(milliseconds: 2752));
      expect(list.pose.bodyOffset, Offset.zero);
      expect(list.pose.eyeGroupOffset, const Offset(0, -7));
    });

    test('group idle members stay still and only the speaker animates', () {
      final idle = _driver(
        presentation: const PotPresentation(mood: PotMood.idle, animate: true),
        surface: PotSurface.group,
      );
      expect(idle.needsTicker, isFalse);
      expect(idle.nextWake, isNull);
      idle.seek(const Duration(milliseconds: 5376));
      expect(idle.pose.leftEye.scaleY, 1);

      final speaker = _driver(
        presentation: const PotPresentation(
          mood: PotMood.replying,
          animate: true,
        ),
        surface: PotSurface.group,
      );
      expect(speaker.needsTicker, isTrue);
      speaker.seek(const Duration(milliseconds: 450));
      expect(speaker.pose.leftEye.scaleY, closeTo(.55, 1e-9));
    });

    test('group transition interpolates from the visible previous pose', () {
      final driver = _driver(
        presentation: const PotPresentation(mood: PotMood.working),
        motion: true,
      );
      expect(driver.pose.eyeGroupOffset, const Offset(0, 3));
      driver.update(
        presentation: const PotPresentation(mood: PotMood.waiting),
        surface: PotSurface.dm,
        shapeId: 'blob',
        diameter: 48,
        phaseSeed: 0,
        motion: true,
        naturalIdle: true,
      );
      expect(driver.pose.eyeGroupOffset.dy, closeTo(3, 1e-9));
      driver.seek(const Duration(milliseconds: 160));
      final eased = PircMotion.eyeMorphCurve.transform(.5);
      expect(
        driver.pose.eyeGroupOffset.dy,
        closeTo(3 + (-7 - 3) * eased, 1e-9),
      );
      driver.seek(const Duration(milliseconds: 320));
      expect(driver.pose.eyeGroupOffset.dy, closeTo(-7, 1e-9));
    });

    test('midway motion changes show latest facts without replay', () {
      final driver = _driver(
        presentation: const PotPresentation(mood: PotMood.received),
        motion: false,
      );
      expect(driver.pose.eyeGroupOffset, const Offset(0, -3));
      expect(driver.pose.eyeGroupScale, closeTo(1.14, 1e-9));
      driver.seek(const Duration(seconds: 1));
      driver.update(
        presentation: const PotPresentation(mood: PotMood.received),
        surface: PotSurface.dm,
        shapeId: 'blob',
        diameter: 48,
        phaseSeed: 0,
        motion: true,
        naturalIdle: true,
      );
      final pose = driver.pose;
      expect(pose.eyeGroupOffset, const Offset(0, -3));
      expect(pose.eyeGroupScale, closeTo(1.14, 1e-9));
      expect(driver.needsTicker, isFalse);
      driver.seek(const Duration(milliseconds: 1270));
      expect(driver.pose.eyeGroupScale, closeTo(1.14, 1e-9));
      expect(driver.pose.eyeGroupOffset, const Offset(0, -3));
    });

    test('done morphs to crescent and stops ticking after its held pose', () {
      final driver = _driver(
        presentation: const PotPresentation(mood: PotMood.idle),
        motion: true,
      );
      driver.update(
        presentation: const PotPresentation(mood: PotMood.done),
        surface: PotSurface.dm,
        shapeId: 'blob',
        diameter: 48,
        phaseSeed: 0,
        motion: true,
        naturalIdle: true,
      );
      expect(driver.pose.leftForm, 'happy');
      expect(driver.needsTicker, isTrue);
      driver.seek(const Duration(milliseconds: 320));
      expect(driver.needsTicker, isFalse);
      expect(driver.nextWake, isNull);
      driver.seek(const Duration(seconds: 10));
      expect(driver.pose.leftForm, 'happy');
    });
  });

  group('eye morphs', () {
    test('linear point interpolation is pure and per point', () {
      final a = PotEyes.points('base', left: true);
      final b = PotEyes.points('heart', left: true);
      final middle = lerpPotEyePoints(a, b, .5);
      for (var i = 0; i < a.length; i++) {
        expect(middle[i].dx, closeTo((a[i].dx + b[i].dx) / 2, 1e-9));
        expect(middle[i].dy, closeTo((a[i].dy + b[i].dy) / 2, 1e-9));
      }
    });

    test('morph retargets from the current visible points without a jump', () {
      final driver = _driver(
        presentation: const PotPresentation(mood: PotMood.idle),
      );
      final base = PotEyes.points('base', left: true);
      driver.update(
        presentation: const PotPresentation(
          mood: PotMood.idle,
          expression: 'puzzled',
        ),
        surface: PotSurface.dm,
        shapeId: 'blob',
        diameter: 48,
        phaseSeed: 0,
        motion: true,
        naturalIdle: true,
      );
      expect(driver.pose.leftForm, 'small');
      expect(driver.pose.rightForm, 'big');
      driver.seek(const Duration(milliseconds: 160));
      final small = PotEyes.points('small', left: true);
      final eased = PircMotion.eyeMorphCurve.transform(.5);
      final expectedMiddle = lerpPotEyePoints(base, small, eased);
      _expectPoint(driver.eyePoints(left: true), expectedMiddle);

      // Change target midway: the new start point is the visible midpoint.
      driver.update(
        presentation: const PotPresentation(
          mood: PotMood.idle,
          expression: 'heart',
        ),
        surface: PotSurface.dm,
        shapeId: 'blob',
        diameter: 48,
        phaseSeed: 0,
        motion: true,
        naturalIdle: true,
      );
      _expectPoint(driver.eyePoints(left: true), expectedMiddle);
      driver.seek(const Duration(milliseconds: 320));
      final heart = PotEyes.points('heart', left: true);
      final quarter = PircMotion.eyeMorphCurve.transform(.5);
      _expectPoint(
        driver.eyePoints(left: true),
        lerpPotEyePoints(expectedMiddle, heart, quarter),
      );
      driver.seek(const Duration(milliseconds: 480));
      _expectPoint(driver.eyePoints(left: true), heart);
    });

    test('reduced motion jumps eyes directly', () {
      final driver = _driver(
        presentation: const PotPresentation(mood: PotMood.idle),
        motion: true,
      );
      driver.update(
        presentation: const PotPresentation(
          mood: PotMood.idle,
          expression: 'heart',
        ),
        surface: PotSurface.dm,
        shapeId: 'blob',
        diameter: 48,
        phaseSeed: 0,
        motion: false,
        naturalIdle: true,
      );
      _expectPoint(
        driver.eyePoints(left: true),
        PotEyes.points('heart', left: true),
      );
      expect(driver.needsTicker, isFalse);
    });
  });

  group('idle rhythm and sparse wake-ups', () {
    test('idle list sleeps until the 93 % blink window', () {
      final driver = _driver(
        presentation: const PotPresentation(mood: PotMood.idle),
        surface: PotSurface.list,
        phaseSeed: 0,
        diameter: 48,
      );
      expect(driver.needsTicker, isFalse);
      final wake = driver.nextWake;
      expect(wake, isNotNull);
      expect(wake!.inMilliseconds, closeTo((5600 * .93).round(), 2));
      driver.seek(const Duration(milliseconds: 5208));
      expect(driver.needsTicker, isTrue);
      expect(driver.pose.leftEye.scaleY, closeTo(1, 1e-9));
      driver.seek(const Duration(milliseconds: 5376));
      expect(driver.pose.leftEye.scaleY, closeTo(.08, 1e-9));
      expect(driver.pose.rightEye.scaleY, closeTo(.08, 1e-9));
      driver.seek(const Duration(milliseconds: 5600));
      expect(driver.needsTicker, isFalse);
      expect(driver.nextWake, isNotNull);
      expect(driver.nextWake!.inMilliseconds, greaterThan(5000));
    });

    test('natural idle off removes blinking and its wake timer', () {
      final driver = _driver(
        presentation: const PotPresentation(mood: PotMood.idle),
        surface: PotSurface.list,
        naturalIdle: false,
      );
      expect(driver.needsTicker, isFalse);
      expect(driver.nextWake, isNull);
      driver.seek(const Duration(milliseconds: 5376));
      expect(driver.pose.leftEye.scaleY, 1);
    });

    test('phase seed varies staggered idle wake timing deterministically', () {
      Duration? wakeFor(int seed) =>
          _driver(surface: PotSurface.list, phaseSeed: seed).nextWake;
      final a1 = wakeFor(1);
      final a2 = wakeFor(2);
      expect(a1, isNotNull);
      expect(a2, isNotNull);
      expect(a1, isNot(equals(a2)));
      expect(wakeFor(1), a1);
    });

    test('pudding idle wakes for its 75-95 % jiggle window', () {
      final driver = _driver(
        surface: PotSurface.profile,
        shapeId: 'pudding',
        diameter: 48,
        phaseSeed: 0,
      );
      expect(driver.needsTicker, isFalse);
      expect(driver.nextWake!.inMilliseconds, closeTo(3000, 2));
      driver.seek(const Duration(milliseconds: 3200));
      expect(driver.needsTicker, isTrue);
      expect(driver.pose.bodySkewX, closeTo(-5 * math.pi / 180, 1e-9));
      expect(driver.pose.bodyOriginBottom, isTrue);
      driver.seek(const Duration(milliseconds: 4000));
      expect(driver.needsTicker, isFalse);
      expect(driver.nextWake, isNotNull);
    });
  });

  group('quiet list and received reactions', () {
    test('quiet list received has no hop for ordinary shapes', () {
      final driver = _driver(
        presentation: const PotPresentation(
          mood: PotMood.received,
          animate: true,
        ),
        surface: PotSurface.list,
        diameter: 48,
      );
      expect(driver.needsTicker, isFalse);
      expect(driver.nextWake, isNull);
      expect(driver.pose.eyeGroupOffset, const Offset(0, -3));
      expect(driver.pose.eyeGroupScale, closeTo(1.14, 1e-9));
      expect(driver.pose.bodyOffset, Offset.zero);
      driver.seek(const Duration(milliseconds: 270));
      expect(driver.pose.eyeGroupScale, closeTo(1.14, 1e-9));
    });

    test(
      'quiet list received allows only cat, sprout and pudding reactions',
      () {
        final cat = _driver(
          presentation: const PotPresentation(
            mood: PotMood.received,
            animate: true,
          ),
          surface: PotSurface.list,
          shapeId: 'cat',
          diameter: 48,
        );
        expect(cat.needsTicker, isTrue);
        cat.seek(const Duration(milliseconds: 180));
        expect(cat.pose.partPoses[0].translation.dy, closeTo(-4, 1e-9));
        expect(cat.pose.partPoses[1].translation.dy, closeTo(-4, 1e-9));
        expect(cat.pose.bodyOffset, Offset.zero);
        cat.seek(const Duration(milliseconds: 450));
        expect(cat.needsTicker, isFalse);
        expect(cat.pose.partPoses[0].translation, Offset.zero);

        final sprout = _driver(
          presentation: const PotPresentation(
            mood: PotMood.received,
            animate: true,
          ),
          surface: PotSurface.list,
          shapeId: 'sprout',
          diameter: 28,
        );
        expect(sprout.needsTicker, isTrue);
        sprout.seek(const Duration(milliseconds: 180));
        expect(sprout.pose.partPoses[1].translation.dy, closeTo(-4, 1e-9));

        final pudding = _driver(
          presentation: const PotPresentation(
            mood: PotMood.received,
            animate: true,
          ),
          surface: PotSurface.list,
          shapeId: 'pudding',
          diameter: 48,
        );
        expect(pudding.needsTicker, isTrue);
        pudding.seek(const Duration(milliseconds: 120));
        expect(pudding.pose.bodySkewX, closeTo(-6 * math.pi / 180, 1e-6));
        expect(pudding.pose.bodyOriginBottom, isTrue);
        pudding.seek(const Duration(milliseconds: 600));
        expect(pudding.needsTicker, isFalse);
        expect(pudding.pose.bodySkewX, 0);

        final smallCat = _driver(
          presentation: const PotPresentation(
            mood: PotMood.received,
            animate: true,
          ),
          surface: PotSurface.list,
          shapeId: 'cat',
          diameter: 20,
        );
        expect(smallCat.needsTicker, isFalse);
        smallCat.seek(const Duration(milliseconds: 180));
        expect(smallCat.pose.partPoses[1].translation, Offset.zero);
      },
    );
  });

  group('special shape actions', () {
    test('idle loops use the prototype keyframes', () {
      final ghost = _driver(
        surface: PotSurface.profile,
        shapeId: 'ghost',
        diameter: 88,
      );
      expect(ghost.needsTicker, isTrue);
      ghost.seek(const Duration(milliseconds: 1600));
      expect(ghost.pose.bodyOffset.dy, closeTo(-4, 1e-9));

      final gummy = _driver(
        surface: PotSurface.profile,
        shapeId: 'gummy',
        diameter: 88,
      );
      gummy.seek(const Duration(milliseconds: 1500));
      expect(gummy.pose.bodyScaleX, closeTo(1.04, 1e-9));
      expect(gummy.pose.bodyScaleY, closeTo(.96, 1e-9));
      expect(gummy.pose.bodyRotation, closeTo(2 * math.pi / 180, 1e-9));

      final slime = _driver(
        surface: PotSurface.profile,
        shapeId: 'slime',
        diameter: 88,
      );
      slime.seek(const Duration(milliseconds: 2880));
      expect(slime.pose.bodyScaleX, closeTo(1.07, 1e-9));
      expect(slime.pose.bodyScaleY, closeTo(.92, 1e-9));
      expect(slime.pose.bodyOriginBottom, isTrue);

      final sprout = _driver(
        surface: PotSurface.profile,
        shapeId: 'sprout',
        diameter: 88,
      );
      sprout.seek(const Duration(milliseconds: 1800));
      expect(
        sprout.pose.partPoses[0].rotation,
        closeTo(-9 * math.pi / 180, 1e-9),
      );
      expect(
        sprout.pose.partPoses[1].rotation,
        closeTo(9 * math.pi / 180, 1e-9),
      );

      final apple = _driver(
        surface: PotSurface.profile,
        shapeId: 'apple',
        diameter: 88,
      );
      apple.seek(const Duration(milliseconds: 1500));
      expect(
        apple.pose.partPoses[1].rotation,
        closeTo(9 * math.pi / 180, 1e-9),
      );
      expect(apple.pose.partPoses[0].rotation, 0);

      final cat = _driver(
        surface: PotSurface.profile,
        shapeId: 'cat',
        diameter: 88,
      );
      cat.seek(const Duration(milliseconds: 3738));
      expect(
        cat.pose.partPoses[1].rotation,
        closeTo(-16 * math.pi / 180, 1e-6),
      );
      cat.seek(const Duration(milliseconds: 3990));
      expect(
        cat.pose.partPoses[1].rotation,
        closeTo(-10 * math.pi / 180, 1e-6),
      );
      expect(cat.pose.partPoses[0].rotation, 0);

      final pot = _driver(
        surface: PotSurface.profile,
        shapeId: 'pot',
        diameter: 88,
      );
      pot.seek(const Duration(seconds: 2));
      _expectIdentityBody(pot.pose);
    });

    test(
      'idle actions stay off in quiet lists, off natural idle and below 28 px',
      () {
        for (final driver in <PotFrameDriver>[
          _driver(surface: PotSurface.list, shapeId: 'ghost', diameter: 88),
          _driver(
            surface: PotSurface.profile,
            shapeId: 'ghost',
            diameter: 88,
            naturalIdle: false,
          ),
          _driver(surface: PotSurface.profile, shapeId: 'ghost', diameter: 20),
          _driver(surface: PotSurface.profile, shapeId: 'cat', diameter: 20),
          _driver(surface: PotSurface.group, shapeId: 'cat', diameter: 88),
        ]) {
          driver.seek(const Duration(seconds: 2));
          _expectIdentityBody(driver.pose);
          for (final part in driver.pose.partPoses) {
            expect(part.rotation, 0);
            expect(part.translation, Offset.zero);
          }
        }
      },
    );
  });

  group('expressions', () {
    test('all 13 forms resolve, ticker and eye animation match', () {
      for (final expression in potExpressions) {
        final driver = _driver(
          presentation: PotPresentation(expression: expression),
          diameter: 88,
        );
        expect(driver.pose.expression, expression);
        expect(driver.eyePoints(left: true).length, 12);
        expect(driver.eyePoints(left: false).length, 12);
        expect(
          driver.pose.leftForm,
          PircPotGeometry.expressionToEyes[expression]![0],
        );
        expect(
          driver.pose.rightForm,
          PircPotGeometry.expressionToEyes[expression]![1],
        );
        final hasLoop = !const {'wink', 'hollow', 'meh'}.contains(expression);
        expect(driver.needsTicker, hasLoop, reason: expression);
      }
    });

    test('question, puzzled, exclaim, dizzy and happy keyframes', () {
      final question = _driver(
        presentation: const PotPresentation(expression: 'question'),
      );
      expect(question.pose.eyeGroupOffset, const Offset(3, -3));
      expect(question.pose.bodyRotation, closeTo(-7 * math.pi / 180, 1e-9));
      question.seek(const Duration(milliseconds: 900));
      expect(question.pose.bodyRotation, closeTo(-3 * math.pi / 180, 1e-9));

      final puzzled = _driver(
        presentation: const PotPresentation(expression: 'puzzled'),
      );
      expect(puzzled.pose.eyeGroupOffset, const Offset(2, 0));
      puzzled.seek(const Duration(milliseconds: 1200));
      expect(puzzled.pose.bodyRotation, closeTo(-5 * math.pi / 180, 1e-9));

      final exclaim = _driver(
        presentation: const PotPresentation(expression: 'exclaim'),
      );
      exclaim.seek(const Duration(milliseconds: 180));
      expect(exclaim.pose.bodyOffset.dy, closeTo(-6, 1e-9));
      expect(exclaim.pose.bodyScaleX, closeTo(1.03, 1e-9));
      expect(exclaim.pose.bodyScaleY, closeTo(.97, 1e-9));

      final dizzy = _driver(
        presentation: const PotPresentation(expression: 'dizzy'),
      );
      expect(dizzy.pose.spiralOpacity, 0);
      expect(dizzy.pose.spiralScale, closeTo(.2, 1e-9));
      expect(dizzy.pose.spiralLeftRotation, 0);
      expect(dizzy.pose.bodyRotation, closeTo(-6 * math.pi / 180, 1e-6));
      dizzy.seek(const Duration(milliseconds: 320));
      expect(dizzy.pose.spiralOpacity, 1);
      expect(dizzy.pose.spiralScale, closeTo(1, 1e-9));
      expect(
        dizzy.pose.spiralLeftRotation,
        closeTo(320 / 1100 * math.pi * 2, 1e-9),
      );
      dizzy.seek(const Duration(milliseconds: 700));
      expect(dizzy.pose.bodyRotation, closeTo(6 * math.pi / 180, 1e-6));

      final happy = _driver(
        presentation: const PotPresentation(expression: 'happy'),
      );
      happy.seek(const Duration(milliseconds: 350));
      expect(happy.pose.bodyOffset.dy, closeTo(-2, 1e-9));
    });

    test('bean, heart, star, sleep, strain, sweat, wink and meh keyframes', () {
      final bean = _driver(
        presentation: const PotPresentation(expression: 'bean'),
      );
      bean.seek(const Duration(milliseconds: 2880));
      expect(bean.pose.leftEye.scaleY, closeTo(.08, 1e-9));

      final heart = _driver(
        presentation: const PotPresentation(expression: 'heart'),
      );
      heart.seek(const Duration(milliseconds: 360));
      expect(heart.pose.leftEye.scaleX, closeTo(1.22, 1e-9));
      expect(heart.pose.leftEye.scaleY, closeTo(1.22, 1e-9));

      final star = _driver(
        presentation: const PotPresentation(expression: 'star'),
      );
      expect(star.pose.leftEye.scaleX, 1);
      expect(star.pose.rightEye.scaleX, 1);
      star.seek(const Duration(milliseconds: 800));
      expect(star.pose.leftEye.scaleX, closeTo(.7, 1e-9));
      expect(star.pose.leftEye.rotation, closeTo(45 * math.pi / 180, 1e-9));
      expect(star.pose.rightEye.scaleX, greaterThan(.7));
      star.seek(const Duration(milliseconds: 1000));
      expect(star.pose.rightEye.scaleX, closeTo(.7, 1e-9));

      final sleep = _driver(
        presentation: const PotPresentation(expression: 'sleep'),
      );
      expect(sleep.pose.eyeGroupOffset, const Offset(0, 3));
      sleep.seek(const Duration(milliseconds: 1800));
      expect(sleep.pose.bodyScaleX, closeTo(1.045, 1e-9));
      expect(sleep.pose.bodyScaleY, closeTo(1.035, 1e-9));

      final soft = _driver(
        presentation: const PotPresentation(expression: 'soft'),
      );
      expect(soft.pose.eyeGroupOffset, const Offset(0, 2));
      soft.seek(const Duration(milliseconds: 1800));
      expect(soft.pose.bodyScaleX, closeTo(1.045, 1e-9));
      expect(soft.pose.bodyScaleY, closeTo(1.035, 1e-9));

      final hollow = _driver(
        presentation: const PotPresentation(expression: 'hollow'),
      );
      expect(hollow.pose.eyeGroupOffset, const Offset(0, -1));
      expect(hollow.pose.leftForm, 'ring');

      final strain = _driver(
        presentation: const PotPresentation(expression: 'strain'),
      );
      strain.seek(const Duration(milliseconds: 250));
      expect(strain.pose.bodyScaleX, closeTo(1.05, 1e-9));
      expect(strain.pose.bodyScaleY, closeTo(.93, 1e-9));

      final sweat = _driver(
        presentation: const PotPresentation(expression: 'sweat'),
      );
      expect(sweat.pose.eyeGroupOffset, const Offset(-3, 3));
      expect(sweat.needsTicker, isTrue);

      final wink = _driver(
        presentation: const PotPresentation(expression: 'wink'),
      );
      expect(wink.pose.bodyRotation, closeTo(5 * math.pi / 180, 1e-9));
      expect(wink.needsTicker, isFalse);
      expect(wink.pose.leftForm, 'happy');
      expect(wink.pose.rightForm, 'base');

      final meh = _driver(
        presentation: const PotPresentation(expression: 'meh'),
      );
      expect(meh.pose.eyeGroupOffset, const Offset(5, 0));
      expect(meh.needsTicker, isFalse);
    });

    test('unknown expressions are ignored', () {
      final driver = _driver(
        presentation: const PotPresentation(
          mood: PotMood.working,
          expression: 'not-real',
        ),
      );
      expect(driver.pose.expression, isNull);
      expect(driver.pose.eyeGroupOffset, const Offset(0, 3));
    });
  });

  group('natural rhythm variation', () {
    test('seed 0 keeps exact zero-phase prototype periods', () {
      for (var cycle = 0; cycle < 40; cycle++) {
        expect(potIdlePeriodMs(0, cycle), 5600);
        expect(potWorkingBreathPeriodMs(0, cycle), 2400);
        expect(potGazePeriodMs(0, cycle), 4000);
        expect(potDoubleBlinkAtCycle(0, cycle), isFalse);
      }
      expect(
        potLoopPeriodForCycle(
          phaseSeed: 0,
          channel: 77,
          baseMs: 4200,
          variation: 0.1,
          cycleNumber: 7,
        ),
        4200,
      );
    });

    test('double blink chance is seeded per cycle and per pot', () {
      var hits = 0;
      var total = 0;
      final mixedPots = <String>{};
      final signatures = <String>{};
      for (var seed = 1; seed <= 16; seed++) {
        final bits = StringBuffer();
        var sawTrue = false;
        var sawFalse = false;
        for (var cycle = 0; cycle < 128; cycle++) {
          final flag = potDoubleBlinkAtCycle(seed, cycle);
          // Deterministic on repeat and independent of cycle probe order.
          expect(potDoubleBlinkAtCycle(seed, cycle), flag);
          bits.write(flag ? '1' : '0');
          if (flag) {
            hits++;
            sawTrue = true;
          } else {
            sawFalse = true;
          }
          total++;
        }
        final signature = bits.toString();
        signatures.add(signature);
        if (sawTrue && sawFalse) mixedPots.add(signature);
        expect(potDoubleBlinkAtCycle(seed, 0), signature.startsWith('1'));
      }
      // Very low chance, but no pot is permanently a double-blinker or never.
      expect(hits, greaterThan(0));
      expect(hits, lessThan(total));
      expect(hits / total, inInclusiveRange(0.015, 0.11));
      expect(mixedPots.length, greaterThan(1));
      expect(signatures.length, greaterThan(1));
      // Large cycle numbers are a constant-time hash, not a loop over cycles.
      expect(
        potDoubleBlinkAtCycle(7, 1 << 40),
        potDoubleBlinkAtCycle(7, 1 << 40),
      );
    });

    test('idle periods vary per cycle within the 4-9 s token bounds', () {
      for (final seed in const <int>[1, 2, 3, 7, 42]) {
        final periods = <double>[
          for (var cycle = 0; cycle < 24; cycle++) potIdlePeriodMs(seed, cycle),
        ];
        expect(periods.toSet().length, greaterThan(2), reason: 'seed $seed');
        for (final period in periods) {
          expect(period, inInclusiveRange(3999.99, 9000.01));
        }
        final firstBlock = periods.sublist(0, 8);
        final secondBlock = periods.sublist(8, 16);
        expect(firstBlock, isNot(equals(secondBlock)));
        expect(
          periods.fold<double>(0, (sum, value) => sum + value),
          inInclusiveRange(24 * 4000.0, 24 * 9000.0),
        );
      }
      expect(potIdlePeriodMs(3, 0), potIdlePeriodMs(3, 0));
      expect(potIdlePeriodMs(3, 0), isNot(potIdlePeriodMs(4, 0)));
    });

    test('working breathing and gaze dwell vary per cycle and seed', () {
      for (final (name, valueAt, base, variation)
          in <(String, double Function(int, int), double, double)>[
            (
              'breathing',
              potWorkingBreathPeriodMs,
              PircMotion.breathe.inMilliseconds.toDouble(),
              PircMotion.breatheVariation,
            ),
            (
              'gaze',
              potGazePeriodMs,
              PircMotion.think.inMilliseconds.toDouble(),
              PircMotion.gazeVariation,
            ),
          ]) {
        final low = base * (1 - variation) - 1e-6;
        final high = base * (1 + variation) + 1e-6;
        final periods = <double>[
          for (var cycle = 0; cycle < 24; cycle++) valueAt(5, cycle),
        ];
        expect(periods.toSet().length, greaterThan(2), reason: name);
        for (final period in periods) {
          expect(period, inInclusiveRange(low, high), reason: name);
        }
        expect(
          periods.fold<double>(0, (sum, value) => sum + value),
          closeTo(3 * 8 * base, 1e-6),
        );
        expect(
          periods.sublist(0, 8),
          isNot(equals(periods.sublist(8, 16))),
          reason: name,
        );
        expect(valueAt(5, 0), isNot(valueAt(6, 0)), reason: name);
      }
    });

    test('working pots start staggered and seek independently of path', () {
      final starts = <String>[
        for (var seed = 1; seed <= 5; seed++)
          _driver(
            presentation: const PotPresentation(mood: PotMood.working),
            phaseSeed: seed,
            diameter: 88,
          ).pose.bodyScaleX.toStringAsFixed(5),
      ];
      expect(starts.toSet().length, greaterThanOrEqualTo(3));

      final direct = _driver(
        presentation: const PotPresentation(mood: PotMood.working),
        phaseSeed: 5,
        diameter: 88,
      )..seek(const Duration(milliseconds: 90000));
      final stepped = _driver(
        presentation: const PotPresentation(mood: PotMood.working),
        phaseSeed: 5,
        diameter: 88,
      );
      for (var ms = 137; ms < 90000; ms += 997) {
        stepped.seek(Duration(milliseconds: ms));
      }
      stepped.seek(const Duration(milliseconds: 90000));
      expect(direct.pose.bodyScaleX, closeTo(stepped.pose.bodyScaleX, 1e-9));
      expect(direct.pose.bodyScaleY, closeTo(stepped.pose.bodyScaleY, 1e-9));
      expect(
        direct.pose.leftEye.scaleY,
        closeTo(stepped.pose.leftEye.scaleY, 1e-9),
      );

      // A huge forward seek stays constant-time and stays inside the pose.
      direct.seek(const Duration(hours: 5));
      expect(direct.pose.bodyScaleX, inInclusiveRange(1.0, 1.0450001));
      expect(direct.pose.bodyScaleY, inInclusiveRange(1.0, 1.0350001));
    });

    test('thinking gaze phase is per pot and stable at large seeks', () {
      final offsets = <String>[
        for (var seed = 1; seed <= 5; seed++)
          _driver(
            presentation: const PotPresentation(mood: PotMood.thinking),
            phaseSeed: seed,
          ).pose.eyeGroupOffset.toString(),
      ];
      expect(offsets.toSet().length, greaterThanOrEqualTo(2));

      final direct = _driver(
        presentation: const PotPresentation(mood: PotMood.thinking),
        phaseSeed: 9,
      )..seek(const Duration(hours: 2));
      final stepped = _driver(
        presentation: const PotPresentation(mood: PotMood.thinking),
        phaseSeed: 9,
      );
      for (var ms = 83; ms < 60000; ms += 811) {
        stepped.seek(Duration(milliseconds: ms));
      }
      stepped.seek(const Duration(hours: 2));
      expect(direct.pose.eyeGroupOffset, stepped.pose.eyeGroupOffset);
      expect(direct.pose.eyeGroupOffset.dx, inInclusiveRange(-5, 5));
      expect(direct.pose.eyeGroupOffset.dy, inInclusiveRange(-4, 3));
    });

    test('special action intervals vary per cycle and seeds', () {
      for (final (channel, base) in const <(int, double)>[
        (34, 4200),
        (37, 3600),
        (38, 4000),
        (35, 3200),
        (31, 3600),
      ]) {
        final periods = <double>[
          for (var cycle = 0; cycle < 24; cycle++)
            potLoopPeriodForCycle(
              phaseSeed: 5,
              channel: channel,
              baseMs: base,
              variation: PircMotion.specialVariation,
              cycleNumber: cycle,
            ),
        ];
        expect(periods.toSet().length, greaterThan(2), reason: '$channel');
        for (final period in periods) {
          expect(
            period,
            inInclusiveRange(
              base * (1 - PircMotion.specialVariation) - 1e-6,
              base * (1 + PircMotion.specialVariation) + 1e-6,
            ),
          );
        }
        expect(
          periods.fold<double>(0, (sum, value) => sum + value),
          closeTo(3 * 8 * base, 1e-6),
        );
      }

      final catA = _driver(
        surface: PotSurface.profile,
        shapeId: 'cat',
        phaseSeed: 1,
        diameter: 88,
      );
      final catB = _driver(
        surface: PotSurface.profile,
        shapeId: 'cat',
        phaseSeed: 2,
        diameter: 88,
      );
      var differs = false;
      for (final ms in const <int>[1500, 2500, 3500, 4500, 5500, 6500]) {
        catA.seek(Duration(milliseconds: ms));
        catB.seek(Duration(milliseconds: ms));
        if ((catA.pose.partPoses[1].rotation - catB.pose.partPoses[1].rotation)
                .abs() >
            1e-4) {
          differs = true;
          break;
        }
      }
      expect(differs, isTrue);
    });

    test('sparse special wake timers line up with varied periods', () {
      final driver = _driver(
        surface: PotSurface.profile,
        shapeId: 'cat',
        phaseSeed: 7,
        diameter: 88,
      );
      var now = Duration.zero;
      for (var cycle = 0; cycle < 4; cycle++) {
        final wake = driver.nextWake;
        expect(wake, isNotNull);
        expect(wake!, greaterThan(Duration.zero));
        final due = now + wake;
        if (wake > const Duration(milliseconds: 2)) {
          driver.seek(due - const Duration(milliseconds: 1));
          expect(driver.needsTicker, isFalse, reason: 'cycle $cycle before');
        }
        now = due;
        driver.seek(now);
        expect(driver.needsTicker, isTrue, reason: 'cycle $cycle at wake');
        var guard = 0;
        while (driver.needsTicker && guard < 1000) {
          now += const Duration(milliseconds: 10);
          driver.seek(now);
          guard++;
        }
        expect(driver.needsTicker, isFalse);
        expect(guard, lessThan(1000));
      }
    });

    test('idle wake windows follow varied periods without getting stuck', () {
      final driver = _driver(
        surface: PotSurface.list,
        phaseSeed: 3,
        diameter: 48,
      );
      var now = Duration.zero;
      final starts = <Duration>[];
      for (var cycle = 0; cycle < 5; cycle++) {
        final wake = driver.nextWake;
        expect(wake, isNotNull);
        expect(wake!, greaterThan(Duration.zero));
        now += wake;
        driver.seek(now);
        expect(driver.needsTicker, isTrue, reason: 'cycle $cycle');
        starts.add(now);
        var guard = 0;
        while (driver.needsTicker && guard < 2000) {
          now += const Duration(milliseconds: 10);
          driver.seek(now);
          guard++;
        }
        expect(driver.needsTicker, isFalse);
        expect(guard, lessThan(2000));
      }
      final intervals = <int>[
        for (var i = 1; i < starts.length; i++)
          (starts[i] - starts[i - 1]).inMilliseconds,
      ];
      expect(intervals.toSet().length, greaterThan(1));
      for (final interval in intervals) {
        expect(interval, inInclusiveRange(3980, 9020));
      }
      // A far-future seek on the same sparse schedule still stays bounded.
      driver.seek(const Duration(hours: 8));
      expect(driver.pose.leftEye.scaleY, inInclusiveRange(0.08, 1.0));
    });

    test(
      'identical updates do not reset and state/seed resets are deterministic',
      () {
        final fresh = _driver(
          presentation: const PotPresentation(mood: PotMood.working),
          phaseSeed: 3,
          diameter: 88,
        )..seek(const Duration(milliseconds: 600));
        final driver = _driver(
          presentation: const PotPresentation(mood: PotMood.working),
          phaseSeed: 3,
          diameter: 88,
        );
        driver.seek(const Duration(milliseconds: 600));
        expect(driver.pose.bodyScaleX, closeTo(fresh.pose.bodyScaleX, 1e-9));
        final before = driver.pose;
        driver.update(
          presentation: const PotPresentation(mood: PotMood.working),
          surface: PotSurface.dm,
          shapeId: 'blob',
          diameter: 88,
          phaseSeed: 3,
          motion: true,
          naturalIdle: true,
        );
        expect(driver.pose.bodyScaleX, closeTo(before.bodyScaleX, 1e-9));
        expect(driver.pose.bodyScaleY, closeTo(before.bodyScaleY, 1e-9));

        driver.seek(const Duration(milliseconds: 900));
        driver.update(
          presentation: const PotPresentation(mood: PotMood.paused),
          surface: PotSurface.dm,
          shapeId: 'blob',
          diameter: 88,
          phaseSeed: 3,
          motion: true,
          naturalIdle: true,
        );
        _expectIdentityBody(driver.pose);
        driver.update(
          presentation: const PotPresentation(mood: PotMood.working),
          surface: PotSurface.dm,
          shapeId: 'blob',
          diameter: 88,
          phaseSeed: 3,
          motion: true,
          naturalIdle: true,
        );
        final freshAtStart = _driver(
          presentation: const PotPresentation(mood: PotMood.working),
          phaseSeed: 3,
          diameter: 88,
        );
        expect(
          driver.pose.bodyScaleX,
          closeTo(freshAtStart.pose.bodyScaleX, 1e-9),
        );
        expect(
          driver.pose.bodyScaleY,
          closeTo(freshAtStart.pose.bodyScaleY, 1e-9),
        );

        // Changing the phase seed resets with the new deterministic phase.
        driver.update(
          presentation: const PotPresentation(mood: PotMood.working),
          surface: PotSurface.dm,
          shapeId: 'blob',
          diameter: 88,
          phaseSeed: 4,
          motion: true,
          naturalIdle: true,
        );
        final freshSeed4 = _driver(
          presentation: const PotPresentation(mood: PotMood.working),
          phaseSeed: 4,
          diameter: 88,
        );
        expect(
          driver.pose.bodyScaleX,
          closeTo(freshSeed4.pose.bodyScaleX, 1e-9),
        );

        // Natural idle off/on restarts the idle sparse schedule deterministically.
        final idleStart = _driver(
          surface: PotSurface.list,
          phaseSeed: 2,
          diameter: 48,
        );
        final initialWake = idleStart.nextWake;
        expect(initialWake, isNotNull);
        final idle = _driver(
          surface: PotSurface.list,
          phaseSeed: 2,
          diameter: 48,
        )..seek(const Duration(seconds: 2));
        idle.update(
          presentation: const PotPresentation(mood: PotMood.idle),
          surface: PotSurface.list,
          shapeId: 'blob',
          diameter: 48,
          phaseSeed: 2,
          motion: true,
          naturalIdle: false,
        );
        expect(idle.needsTicker, isFalse);
        expect(idle.nextWake, isNull);
        idle.update(
          presentation: const PotPresentation(mood: PotMood.idle),
          surface: PotSurface.list,
          shapeId: 'blob',
          diameter: 48,
          phaseSeed: 2,
          motion: true,
          naturalIdle: true,
        );
        expect(idle.nextWake, initialWake);
      },
    );

    test('appearance shape does not change shared loop rhythm', () {
      final blob = _driver(
        presentation: const PotPresentation(mood: PotMood.working),
        phaseSeed: 8,
        diameter: 88,
        shapeId: 'blob',
      );
      final circle = _driver(
        presentation: const PotPresentation(mood: PotMood.working),
        phaseSeed: 8,
        diameter: 88,
        shapeId: 'circle',
      );
      blob.seek(const Duration(milliseconds: 777));
      circle.seek(const Duration(milliseconds: 777));
      expect(blob.pose.bodyScaleX, closeTo(circle.pose.bodyScaleX, 1e-12));
      expect(blob.pose.bodyScaleY, closeTo(circle.pose.bodyScaleY, 1e-12));
      expect(
        blob.pose.leftEye.scaleY,
        closeTo(circle.pose.leftEye.scaleY, 1e-12),
      );
    });
  });

  group('mode and history', () {
    test('solid and image are static without a ticker or expressions', () {
      for (final mode in [PotMode.solid, PotMode.image]) {
        final driver = _driver(
          presentation: const PotPresentation(
            mood: PotMood.working,
            badge: PotBadge.working,
            expression: 'heart',
          ),
          mode: mode,
          diameter: 88,
        );
        expect(driver.needsTicker, isFalse);
        expect(driver.nextWake, isNull);
        expect(driver.pose.expression, isNull);
        expect(driver.pose.badge, PotBadge.working);
        _expectIdentityBody(driver.pose);
        expect(driver.pose.eyeGroupOffset, Offset.zero);
        expect(driver.pose.leftEye.scaleY, 1);
        driver.seek(const Duration(milliseconds: 360));
        _expectIdentityBody(driver.pose);
        expect(driver.pose.bodyOffset, Offset.zero);
      }
    });

    test('solid and image off states keep grayscale opacity', () {
      final driver = _driver(
        presentation: const PotPresentation(mood: PotMood.off),
        mode: PotMode.image,
        motion: false,
      );
      expect(driver.pose.grayscale, isTrue);
      expect(driver.pose.opacity, .5);
    });

    test('history is static identity without expressions or grayscale', () {
      final driver = _driver(
        presentation: const PotPresentation(
          mood: PotMood.off,
          badge: PotBadge.off,
          expression: 'question',
          animate: true,
        ),
        surface: PotSurface.history,
        motion: true,
      );
      expect(driver.needsTicker, isFalse);
      expect(driver.nextWake, isNull);
      expect(driver.pose.mood, PotMood.idle);
      expect(driver.pose.expression, isNull);
      expect(driver.pose.badge, isNull);
      expect(driver.pose.grayscale, isFalse);
      expect(driver.pose.opacity, 1);
      _expectIdentityBody(driver.pose);
      driver.seek(const Duration(milliseconds: 5376));
      expect(driver.pose.leftEye.scaleY, 1);
    });

    test('a badgeless solid/image presentation never invents a badge', () {
      final driver = _driver(
        presentation: const PotPresentation(mood: PotMood.working),
        mode: PotMode.solid,
      );
      expect(driver.pose.badge, isNull);
    });
  });
}
