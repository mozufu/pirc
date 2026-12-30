import 'dart:convert';
import 'dart:io';

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../tool/generate_tokens.dart';

Map<String, dynamic> _geometry() =>
    jsonDecode(File(geometryPath).readAsStringSync()) as Map<String, dynamic>;

void main() {
  test('pot_geometry.g.dart is generated from pot-avatar.json', () {
    String compact(String source) => source
        .replaceAll(RegExp(r'\s+'), '')
        .replaceAllMapped(RegExp(r',([)\]}])'), (m) => m[1]!);
    final source = File(geometryPath).readAsStringSync();
    expect(
      compact(File('lib/src/pot_geometry.g.dart').readAsStringSync()),
      compact(generateGeometry(source)),
      reason: 'Run `dart run tool/generate_tokens.dart` in packages/pirc_ui.',
    );
    expect(generateGeometry(source), generateGeometry(source));
  });

  test('shapes and badge anchors match the F geometry', () {
    expect(PircPotGeometry.viewBox, const Size(100, 100));
    expect(PircPotGeometry.shapes.length, 20);
    expect(
      PircPotGeometry.shapes
          .where((shape) => shape.kind == PircPotShapeKind.basic)
          .length,
      12,
    );
    expect(
      PircPotGeometry.shapes
          .where((shape) => shape.kind == PircPotShapeKind.special)
          .length,
      8,
    );
    expect(PircPotGeometry.shapes.map((shape) => shape.id).toList(), const [
      'blob',
      'circle',
      'round',
      'pill',
      'cloud',
      'flower',
      'scallop',
      'star4',
      'hexagon',
      'triangle',
      'drop',
      'tilt',
      'pot',
      'pudding',
      'slime',
      'ghost',
      'sprout',
      'apple',
      'gummy',
      'cat',
    ]);
    expect(PircPotGeometry.shapesById.keys.toList(), [
      for (final shape in PircPotGeometry.shapes) shape.id,
    ]);
    for (final shape in PircPotGeometry.shapes) {
      expect(PircPotGeometry.shapesById[shape.id], same(shape));
      expect(shape.label, isNotEmpty);
      expect(shape.bodyPath, matches(RegExp(r'^[Mm]')));
      expect(shape.eyeScale, greaterThan(0));
      expect(shape.badgeAnchor.dx, inInclusiveRange(0, 100));
      expect(shape.badgeAnchor.dy, inInclusiveRange(0, 100));
      final partIds = <String>{};
      for (final part in shape.parts) {
        expect(part.id, isNotEmpty);
        expect(partIds.add(part.id), isTrue);
        expect(part.path, matches(RegExp(r'^[Mm]')));
      }
    }

    final blob = PircPotGeometry.shapesById['blob']!;
    expect(blob.bodyPath, startsWith('M52 7C75 8 93 24 92 49'));
    expect(blob.eyeDy, 0);
    expect(blob.eyeScale, 1);
    expect(blob.badgeAnchor, const Offset(83, 83));
    expect(blob.parts, isEmpty);
    expect(blob.exclusiveAnim, isNull);

    final pill = PircPotGeometry.shapesById['pill']!;
    expect(pill.badgeAnchor, const Offset(87, 74));
    expect(pill.eyeDy, 2);
    expect(pill.eyeScale, 0.9);

    final triangle = PircPotGeometry.shapesById['triangle']!;
    expect(triangle.badgeAnchor, const Offset(82, 86));
    expect(triangle.eyeDy, 13);
    expect(triangle.eyeScale, 0.8);

    final sprout = PircPotGeometry.shapesById['sprout']!;
    expect(sprout.parts.length, 2);
    expect(sprout.parts[0].pivot, const Offset(50, 35));
    expect(sprout.parts[1].pivot, const Offset(50, 35));
    expect(sprout.exclusiveAnim, contains('3.6s'));

    final cat = PircPotGeometry.shapesById['cat']!;
    expect(cat.parts.map((part) => part.pivot).toList(), const [
      Offset(22, 48),
      Offset(78, 48),
    ]);
    expect(cat.exclusiveAnim, isNotNull);
  });

  test('eye geometry, forms, moods and expressions are complete', () {
    expect(PircPotGeometry.eyeLeftCenter, const Offset(37, 48));
    expect(PircPotGeometry.eyeRightCenter, const Offset(63, 48));
    expect(PircPotGeometry.eyePointsPerEye, 12);
    expect(PircPotGeometry.eyeSmallMaxPx, 32);
    expect(PircPotGeometry.eyeSmallFactor, 1.3);
    expect(PircPotGeometry.eyeTypes.keys.toList(), [
      'dot',
      'short',
      'long',
      'line',
      'tilt',
    ]);
    final long = PircPotGeometry.eyeTypes['long']!;
    expect(long.width, 8.4);
    expect(long.height, 19);
    expect(long.tilt, isNull);
    final tilt = PircPotGeometry.eyeTypes['tilt']!;
    expect(tilt.width, 8.4);
    expect(tilt.height, 19);
    expect(tilt.tilt!.left.center, const Offset(34, 48));
    expect(tilt.tilt!.left.widthScale, 0.86);
    expect(tilt.tilt!.left.heightScale, 0.93);
    expect(tilt.tilt!.left.formScale, 0.9);
    expect(tilt.tilt!.right.center, const Offset(57, 48));
    expect(tilt.tilt!.right.widthScale, 1);
    expect(tilt.tilt!.right.heightScale, 1);
    expect(tilt.tilt!.right.formScale, 1);
    expect(tilt.tilt!.roll.degrees, 8);
    expect(tilt.tilt!.roll.origin, const Offset(44, 48));

    final forms = PircPotGeometry.eyeForms.keys.toList();
    expect(forms, const [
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
    ]);
    expect(PircPotGeometry.eyeForms['heart'], contains('sin³u'));

    expect(PircPotGeometry.moodToEyes.keys.toList(), const [
      'idle',
      'received',
      'thinking',
      'replying',
      'working',
      'waiting',
      'done',
      'paused',
      'off',
    ]);
    expect(PircPotGeometry.moodToEyes['done'], ['happy', 'happy']);
    expect(PircPotGeometry.moodToEyes['paused'], ['line', 'line']);
    expect(PircPotGeometry.moodToEyes['off'], ['line', 'line']);
    for (final pair in PircPotGeometry.moodToEyes.values) {
      expect(pair.length, 2);
      expect(PircPotGeometry.eyeForms.containsKey(pair[0]), isTrue);
      expect(PircPotGeometry.eyeForms.containsKey(pair[1]), isTrue);
    }

    expect(
      PircPotGeometry.expressionToEyes.keys.toSet(),
      PircPotGeometry.expressions.keys.toSet(),
    );
    expect(PircPotGeometry.expressions.length, 15);
    expect(PircPotGeometry.expressionToEyes['hollow'], ['ring', 'ring']);
    expect(PircPotGeometry.expressionToEyes['soft'], ['thin', 'thin']);
    expect(PircPotGeometry.expressionToEyes['puzzled'], ['small', 'big']);
    expect(PircPotGeometry.expressionToEyes['strain'], ['chev', 'chev']);
    expect(PircPotGeometry.expressionToEyes['wink'], ['happy', 'base']);
    for (final pair in PircPotGeometry.expressionToEyes.values) {
      expect(pair.length, 2);
      expect(PircPotGeometry.eyeForms.containsKey(pair[0]), isTrue);
      expect(PircPotGeometry.eyeForms.containsKey(pair[1]), isTrue);
    }
    final question = PircPotGeometry.expressions['question']!;
    expect(question.label, '問號');
    expect(question.eyesOffset, const Offset(3, -3));
    expect(question.defaultTrigger, 'event:asksYou');
    final exclaim = PircPotGeometry.expressions['exclaim']!;
    expect(exclaim.defaultTrigger, 'event:failedNeedsYou');
    expect(exclaim.eyesOffset, isNull);
    expect(PircPotGeometry.expressions['sleep']!.defaultTrigger, 'none');
    expect(PircPotGeometry.expressions['sweat']!.defaultTrigger, 'none');
    expect(PircPotGeometry.expressions['meh']!.eyesOffset, const Offset(5, 0));

    expect(PircPotGeometry.triggerOptions.length, 9);
    expect(PircPotGeometry.triggerOptions, contains('none（不使用）'));
    expect(
      PircPotGeometry.triggerOptions,
      contains('event:handoffReceived（收到交接）'),
    );
  });

  test('badges, overlays, palettes and motion styles are generated', () {
    expect(PircPotGeometry.badgePriority, const [
      'off',
      'quota',
      'waiting',
      'typing',
      'working',
      'paused',
      'lead',
    ]);
    expect(
      PircPotGeometry.badgeLabels.keys.toSet(),
      PircPotGeometry.badgePriority.toSet(),
    );
    expect(
      PircPotGeometry.badgeLooks.keys.toSet(),
      PircPotGeometry.badgePriority.toSet(),
    );
    expect(PircPotGeometry.badgeDefaults.keys.toSet(), const {
      'default',
      'mono',
      'image',
    });
    expect(PircPotGeometry.badgeLabels['lead'], '群組主理人（只在群組）');
    expect(PircPotGeometry.badgeLooks['typing'], contains('surface.subtle'));

    final overlays = PircPotGeometry.overlays;
    expect(overlays.spiralLeft, startsWith('M37.6 48.0'));
    expect(overlays.spiralRight, startsWith('M62.4 48.0'));
    expect(overlays.sweatDropPath, startsWith('M18 16'));
    expect(overlays.sweatDropColor, const Color(0xFF7DB6F0));
    expect(overlays.question.text, '?');
    expect(overlays.question.at, const Offset(86, 20));
    expect(overlays.question.size, 30);
    expect(overlays.question.weight, 800);
    expect(overlays.exclaim.text, '!');
    expect(overlays.exclaim.at, const Offset(86, 20));
    expect(overlays.sleep.length, 2);
    expect(overlays.sleep[0].text, 'z');
    expect(overlays.sleep[0].at, const Offset(82, 22));
    expect(overlays.sleep[0].size, 20);
    expect(overlays.sleep[1].at, const Offset(92, 10));

    expect(PircPotGeometry.motionStyleCalm, 1.45);
    expect(PircPotGeometry.motionStyleNatural, 1);
    expect(PircPotGeometry.motionStyleLively, 0.7);
    expect(PircPotGeometry.motionStyleStatic, 0);
    expect(PircPotGeometry.paletteDefault.length, 8);
    expect(PircPotGeometry.paletteDefault.first, const Color(0xFFA9BCDD));
    expect(PircPotGeometry.paletteMono.length, 5);
    expect(PircPotGeometry.paletteMono.first, const Color(0xFF5A6E93));
  });

  test('invalid geometry is rejected before overwriting outputs', () {
    final dir = Directory.systemTemp.createTempSync('pirc_pot_geometry_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final tokenOutput = File('${dir.path}/tokens.g.dart')
      ..writeAsStringSync('existing tokens output');
    final geometryOutput = File('${dir.path}/pot_geometry.g.dart')
      ..writeAsStringSync('existing geometry output');
    final bad = _geometry();
    bad['shapes']['blob']['body'] = 'M 1 2 C 3';
    expect(
      () => writeGeneratedOutputs(
        tokensSource: File(tokensPath).readAsStringSync(),
        geometrySource: jsonEncode(bad),
        tokenOutputPath: tokenOutput.path,
        geometryOutputPath: geometryOutput.path,
        formatOutputs: false,
      ),
      throwsA(isA<FormatException>()),
    );
    expect(tokenOutput.readAsStringSync(), 'existing tokens output');
    expect(geometryOutput.readAsStringSync(), 'existing geometry output');
  });

  test('malformed geometry fails validation', () {
    final source = File(geometryPath).readAsStringSync();

    final invalidPath = _geometry();
    invalidPath['shapes']['blob']['body'] = 'M 1 2 C 3';
    expect(
      () => generateGeometry(jsonEncode(invalidPath)),
      throwsA(isA<FormatException>()),
    );

    final invalidCommand = _geometry();
    invalidCommand['shapes']['sprout']['parts'][0]['d'] = 'not a path';
    expect(
      () => generateGeometry(jsonEncode(invalidCommand)),
      throwsA(isA<FormatException>()),
    );

    final duplicateKey = source.replaceFirst(
      '"shapes": {',
      '"shapes": { "blob": {},',
    );
    expect(duplicateKey, isNot(source));
    expect(
      () => generateGeometry(duplicateKey),
      throwsA(isA<FormatException>()),
    );

    final duplicatePart = _geometry();
    duplicatePart['shapes']['sprout']['parts'][1]['id'] = 'p1';
    expect(
      () => generateGeometry(jsonEncode(duplicatePart)),
      throwsA(isA<FormatException>()),
    );

    final duplicatePriority = _geometry();
    (duplicatePriority['badges']['priority'] as List).add('off');
    expect(
      () => generateGeometry(jsonEncode(duplicatePriority)),
      throwsA(isA<FormatException>()),
    );

    final undefinedMoodForm = _geometry();
    undefinedMoodForm['moodToEyes']['idle'] = ['missing', 'base'];
    expect(
      () => generateGeometry(jsonEncode(undefinedMoodForm)),
      throwsA(isA<FormatException>()),
    );

    final undefinedExpressionForm = _geometry();
    undefinedExpressionForm['expressionToEyes']['question'] = ['base', 'nope'];
    expect(
      () => generateGeometry(jsonEncode(undefinedExpressionForm)),
      throwsA(isA<FormatException>()),
    );

    final invalidColor = _geometry();
    invalidColor['palette']['default'][0] = 'not-a-color';
    expect(
      () => generateGeometry(jsonEncode(invalidColor)),
      throwsA(isA<FormatException>()),
    );

    final invalidAnchor = _geometry();
    invalidAnchor['shapes']['blob']['badge'] = [140, 83];
    expect(
      () => generateGeometry(jsonEncode(invalidAnchor)),
      throwsA(isA<FormatException>()),
    );

    final invalidKind = _geometry();
    invalidKind['shapes']['blob']['kind'] = 'mystery';
    expect(
      () => generateGeometry(jsonEncode(invalidKind)),
      throwsA(isA<FormatException>()),
    );
  });
}
