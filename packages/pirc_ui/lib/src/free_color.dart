import 'dart:math' as math;

import 'package:flutter/painting.dart';

import 'components/pot_painter.dart' show potContrastRatio;
import 'tokens.g.dart';

/// The contrast a letter or an eye keeps against the colour it is on.
const double pircInkContrast = 3;

/// Below this contrast a shape is given a thin line, so that it does not
/// disappear into the page behind it. Every given colour is above it.
const double pircShapeContrast = 1.25;

/// The colour of a code typed, pasted or read from the Gateway: six
/// hexadecimal digits, with or without `#` and spaces around. Null for
/// anything else.
Color? parsePircColor(String? code) {
  final digits = code?.trim().replaceFirst('#', '') ?? '';
  if (!RegExp(r'^[0-9a-fA-F]{6}$').hasMatch(digits)) return null;
  return Color(0xFF000000 | int.parse(digits, radix: 16));
}

/// [color] as the Gateway stores it, `#RRGGBB` in capitals.
String pircColorCode(Color color) {
  final rgb = color.toARGB32() & 0xFFFFFF;
  return '#${rgb.toRadixString(16).padLeft(6, '0').toUpperCase()}';
}

/// The one of [inks] to draw on [background]: [preferred] while it keeps
/// [pircInkContrast], else the other.
Color pircInkOn(
  Color background, {
  required Color preferred,
  required Color other,
}) =>
    potContrastRatio(preferred, background) >= pircInkContrast ||
        potContrastRatio(preferred, background) >=
            potContrastRatio(other, background)
    ? preferred
    : other;

/// The place in [given] of the colour that looks most like [color] (OKLab
/// distance): what an app without free colours shows for it.
int nearestPircColor(Color color, List<Color> given) {
  final target = _oklab(color);
  var best = 0;
  var least = double.infinity;
  for (var i = 0; i < given.length; i++) {
    final lab = _oklab(given[i]);
    final distance =
        math.pow(lab.$1 - target.$1, 2) +
        math.pow(lab.$2 - target.$2, 2) +
        math.pow(lab.$3 - target.$3, 2).toDouble();
    if (distance < least) {
      least = distance.toDouble();
      best = i;
    }
  }
  return best;
}

(double, double, double) _oklab(Color color) {
  double linear(double c) =>
      c <= 0.04045 ? c / 12.92 : math.pow((c + 0.055) / 1.055, 2.4).toDouble();
  final r = linear(color.r);
  final g = linear(color.g);
  final b = linear(color.b);
  double root(double v) => math.pow(v, 1 / 3).toDouble();
  final l = root(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b);
  final m = root(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b);
  final s = root(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b);
  return (
    0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
    1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
    0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s,
  );
}

/// The dark and light ink of pots, used for letters on a free colour too.
const Color pircInkDark = PircPot.eyeDark;
const Color pircInkLight = Color(0xFFFFFFFF);
