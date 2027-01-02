import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_ui/pirc_ui.dart';
import 'package:pirc_ui/src/components/pot_painter.dart';

/// Colours over the whole range: 24 hues, and every mix of 8 steps of
/// saturation and brightness, greys, black and white included.
Iterable<Color> _range() sync* {
  for (var hue = 0; hue < 360; hue += 15) {
    for (var s = 0; s <= 7; s++) {
      for (var v = 0; v <= 7; v++) {
        yield HSVColor.fromAHSV(1, hue.toDouble(), s / 7, v / 7).toColor();
      }
    }
  }
}

const _light = Color(0xFFFFFFFF);
const _dark = Color(0xFF151517);

void main() {
  test('a code is read with or without # and spaces, in either case', () {
    const color = Color(0xFF12AB9F);
    for (final code in ['#12AB9F', '12ab9f', '  #12Ab9f\n']) {
      expect(parsePircColor(code), color, reason: code);
    }
    expect(pircColorCode(color), '#12AB9F');
    expect(pircColorCode(const Color(0xFF00000A)), '#00000A');
  });

  test('anything else is no colour', () {
    for (final code in [
      null,
      '',
      '#',
      '#12AB9',
      '#12AB9F0',
      '#12AB9G',
      '#1AF',
      '##12AB9F',
      'red',
      '12 AB 9F',
      'rgb(1,2,3)',
    ]) {
      expect(parsePircColor(code), isNull, reason: '$code');
    }
  });

  test('the nearest given colour is the one that looks most alike', () {
    const given = PircPot.paletteDefault;
    for (var i = 0; i < given.length; i++) {
      expect(nearestPircColor(given[i], given), i);
    }
    expect(nearestPircColor(const Color(0xFF000000), given), 7, reason: 'ink');
    const basic = [Color(0xFFFF0000), Color(0xFF00FF00), Color(0xFF0000FF)];
    expect(nearestPircColor(const Color(0xFFB03030), basic), 0);
    expect(nearestPircColor(const Color(0xFF90E090), basic), 1);
    expect(nearestPircColor(const Color(0xFF3040A0), basic), 2);
  });

  test('eyes and letters keep 3:1 on every colour, in both themes', () {
    for (final background in [_light, _dark]) {
      for (final color in _range()) {
        final pot = resolvePotColors(color: color, background: background);
        final name = '${pircColorCode(color)} on ${pircColorCode(background)}';
        expect(
          potContrastRatio(pot.eye, pot.body),
          greaterThanOrEqualTo(3),
          reason: 'eye: $name',
        );
        expect(
          potContrastRatio(pot.letter, pot.body),
          greaterThanOrEqualTo(3),
          reason: 'letter: $name',
        );
        // Or it has a line around it.
        expect(
          potContrastRatio(pot.body, background) >= pircShapeContrast ||
              pot.thinOutlineColor != null,
          isTrue,
          reason: 'edge: $name',
        );
      }
    }
  });

  test('the given colours look as before', () {
    for (final color in [...PircPot.paletteDefault, ...PircPot.paletteMono]) {
      final pot = resolvePotColors(color: color, background: _light);
      final luma = potSrgbLuminance(color);
      expect(pot.body, color);
      expect(
        pot.eye,
        luma < PircPot.eyeLuminanceThreshold
            ? PircPot.eyeLight
            : PircPot.eyeDark,
        reason: pircColorCode(color),
      );
      expect(
        pot.letter,
        luma < PircPot.letterLuminanceThreshold ? _light : PircPot.eyeDark,
        reason: pircColorCode(color),
      );
      expect(pot.thinOutlineColor, isNull, reason: pircColorCode(color));
    }
  });

  testWidgets('the letter of an avatar keeps 3:1 on every colour', (
    tester,
  ) async {
    for (final color in _range()) {
      await tester.pumpWidget(
        MaterialApp(
          theme: PircTheme.of(Brightness.light),
          home: Avatar(name: 'Ice', customColor: color),
        ),
      );
      final ink = tester.widget<Text>(find.text('I')).style!.color!;
      expect(
        potContrastRatio(ink, color),
        greaterThanOrEqualTo(3),
        reason: pircColorCode(color),
      );
    }
  });
}
