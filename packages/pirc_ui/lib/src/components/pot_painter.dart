import 'dart:collection';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:path_parsing/path_parsing.dart';

import '../free_color.dart';
import '../theme.dart';
import '../tokens.g.dart';
import 'pot_eyes.dart';
import 'pot_paths.dart';
import 'pot_pose.dart';
import 'pot_state.dart';

/// First-round contrast thresholds for the automatic display adjustment on a
/// dark surrounding background. The stored color is never changed.
const double _potDarkBackgroundLuminance = 0.5;
const double _potMinVisibleContrast = 2.0;
const double _potMaxBrightnessLift = 0.18;
const double _potBrightnessLiftStep = 0.02;

/// The only shape whose 1.3 small-eye enlargement comes closer than one
/// logical pixel to the body edge at 20 px, in the received pose (180 ms, eye
/// group up and scaled 1.2). This checked cap keeps the pixel; every other
/// shape keeps 1.3.
const double _star4SmallEyeFactor = 1.1;

/// Resolved display colors for a pot body. [body] may be slightly lightened on
/// a dark background; [eye] and [letter] follow the automatic contrast rules;
/// [thinOutlineColor] is only present when even the slight lift is not enough.
@immutable
class PotColorResolution {
  const PotColorResolution({
    required this.body,
    required this.eye,
    required this.letter,
    required this.thinOutlineColor,
    required this.adjusted,
  });

  final Color body;
  final Color eye;
  final Color letter;
  final Color? thinOutlineColor;
  final bool adjusted;

  @override
  String toString() =>
      'PotColorResolution(body: $body, eye: $eye, letter: $letter, '
      'thinOutlineColor: $thinOutlineColor, adjusted: $adjusted)';
}

/// The simple sRGB-weighted luminance used by the eye and letter thresholds
/// (`0.299 R + 0.587 G + 0.114 B`, 0–1).
double potSrgbLuminance(Color color) =>
    0.299 * color.r + 0.587 * color.g + 0.114 * color.b;

/// Relative luminance for contrast ratios (WCAG linearized channels).
double potRelativeLuminance(Color color) {
  double linear(double channel) => channel <= 0.03928
      ? channel / 12.92
      : math.pow((channel + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * linear(color.r) +
      0.7152 * linear(color.g) +
      0.0722 * linear(color.b);
}

/// Contrast ratio between two opaque-ish colors, 1 (same) upwards.
double potContrastRatio(Color a, Color b) {
  final la = potRelativeLuminance(a);
  final lb = potRelativeLuminance(b);
  final hi = math.max(la, lb);
  final lo = math.min(la, lb);
  return (hi + 0.05) / (lo + 0.05);
}

const double _grayLumR = 0.2126;
const double _grayLumG = 0.7152;
const double _grayLumB = 0.0722;

/// CSS `grayscale(1)` equivalent applied inside paints, never via a layer.
Color potGrayscale(Color color) {
  final v = _grayLumR * color.r + _grayLumG * color.g + _grayLumB * color.b;
  return Color.from(alpha: color.a, red: v, green: v, blue: v);
}

List<double> _grayAlphaMatrix(double alpha) => <double>[
  _grayLumR,
  _grayLumG,
  _grayLumB,
  0,
  0,
  _grayLumR,
  _grayLumG,
  _grayLumB,
  0,
  0,
  _grayLumR,
  _grayLumG,
  _grayLumB,
  0,
  0,
  0,
  0,
  0,
  alpha,
  0,
];

/// Resolves automatic eye/letter contrast and subtle dark-background visibility
/// adjustment for the displayed (not stored) body color.
PotColorResolution resolvePotColors({
  required Color color,
  required Color background,
  Color white = const Color(0xFFFFFFFF),
}) {
  var body = color;
  var adjusted = false;
  Color? thinOutline;

  if (potSrgbLuminance(background) < _potDarkBackgroundLuminance &&
      potContrastRatio(color, background) < _potMinVisibleContrast) {
    final hsv = HSVColor.fromColor(color);
    var value = hsv.value;
    final limit = 1.0;
    for (
      var lift = _potBrightnessLiftStep;
      lift <= _potMaxBrightnessLift + 1e-9;
      lift += _potBrightnessLiftStep
    ) {
      final next = math.min(limit, value + _potBrightnessLiftStep);
      final candidate = hsv.withValue(next).toColor();
      if (candidate != color) {
        body = candidate;
        adjusted = true;
      }
      if (potContrastRatio(candidate, background) >= _potMinVisibleContrast) {
        break;
      }
      if (next <= value) break;
      value = next;
    }
    if (potContrastRatio(body, background) < _potMinVisibleContrast) {
      thinOutline = Color.lerp(body, white, 0.45);
    }
  } else if (potContrastRatio(color, background) < pircShapeContrast) {
    // A free colour as light as the page (P100).
    thinOutline = Color.lerp(color, PircPot.eyeDark, 0.2);
  }

  // The thresholds choose for the given colours; on a free colour the other
  // ink takes over where theirs would be too faint.
  final eyeLuma = potSrgbLuminance(body);
  final eyeIsLight = eyeLuma < PircPot.eyeLuminanceThreshold;
  final eye = pircInkOn(
    body,
    preferred: eyeIsLight ? PircPot.eyeLight : PircPot.eyeDark,
    other: eyeIsLight ? PircPot.eyeDark : PircPot.eyeLight,
  );
  final letterIsLight = eyeLuma < PircPot.letterLuminanceThreshold;
  final letter = pircInkOn(
    body,
    preferred: letterIsLight ? white : PircPot.eyeDark,
    other: letterIsLight ? PircPot.eyeDark : white,
  );
  return PotColorResolution(
    body: body,
    eye: eye,
    letter: letter,
    thinOutlineColor: thinOutline,
    adjusted: adjusted,
  );
}

/// CustomPainter for the F pot creature, solid color and image sources.
///
/// It reads the pure pose from [driver] and repaints through `repaint:
/// driver`. Geometry is cached by [PotPaths] and drawn in the 100x100 grid
/// scaled to the avatar box. It never calls `saveLayer`.
class PotPainter extends CustomPainter {
  PotPainter({
    required this.driver,
    required this.shapeId,
    required this.seed,
    required this.color,
    required this.background,
    required this.colors,
    required this.mode,
    required this.presentation,
    required this.surface,
    required this.initial,
    this.image,
    this.ring = false,
    this.fontFamily,
    List<String> fontFamilyFallback = const <String>[],
    this.locale,
  }) : fontFamilyFallback = List<String>.unmodifiable(fontFamilyFallback),
       super(repaint: driver);

  final PotFrameDriver driver;
  final String shapeId;
  final int seed;
  final Color color;
  final Color background;
  final PircColorTokens colors;
  final PotMode mode;
  final PotPresentation presentation;
  final PotSurface surface;
  final String initial;
  final ui.Image? image;

  /// Draw the merged body-and-parts outline in [background] for stacked
  /// avatars. The outline follows the body transform and animated parts.
  final bool ring;

  /// Resolved type style for letters and symbols: the Theme font family,
  /// web/locale fallback list and locale. Null uses the engine default.
  final String? fontFamily;
  final List<String> fontFamilyFallback;
  final Locale? locale;

  static final Path _spiralLeft = _parseOverlayPath(
    PircPotGeometry.overlays.spiralLeft,
  );
  static final Path _spiralRight = _parseOverlayPath(
    PircPotGeometry.overlays.spiralRight,
  );
  static final Path _sweatDrop = _parseOverlayPath(
    PircPotGeometry.overlays.sweatDropPath,
  );
  static final Rect _spiralLeftBounds = _spiralLeft.getBounds();
  static final Rect _spiralRightBounds = _spiralRight.getBounds();
  static final Rect _spiralBounds = _spiralLeftBounds.expandToInclude(
    _spiralRightBounds,
  );

  /// Maximum number of laid-out glyphs kept across painters.
  static const int maxGlyphCacheSize = 64;

  static final LinkedHashMap<_GlyphKey, TextPainter> _glyphCache =
      LinkedHashMap<_GlyphKey, TextPainter>();

  /// Number of shaped glyphs currently cached.
  @visibleForTesting
  static int get glyphCacheSize => _glyphCache.length;

  /// Disposes and clears cached glyphs; intended for tests.
  @visibleForTesting
  static void clearGlyphCache() {
    for (final painter in _glyphCache.values) {
      painter.dispose();
    }
    _glyphCache.clear();
  }

  @override
  void paint(Canvas canvas, Size size) {
    final diameter = size.shortestSide;
    if (diameter <= 0) return;
    final pose = driver.pose;
    final paths = PotPaths.resolve(shapeId, seed: seed);
    final shape = paths.shape;
    final resolved = resolvePotColors(
      color: color,
      background: background,
      white: colors['pot.badgeOnColor'],
    );
    final grayscale = pose.grayscale;
    final opacity = pose.opacity;
    final creature = mode == PotMode.creature;

    canvas.save();
    canvas.scale(diameter / 100.0);

    // Effective parts and the merged silhouette used by the outline and
    // grayscale body. Image mode intentionally omits extra parts.
    final partPaths = <Path>[];
    if (mode != PotMode.image) {
      for (var i = 0; i < paths.parts.length; i++) {
        final part = paths.parts[i];
        final partPose = i < pose.partPoses.length
            ? pose.partPoses[i]
            : PotPartPose.identity;
        if (partPose.rotation == 0 && partPose.translation == Offset.zero) {
          partPaths.add(part);
        } else {
          final pivot = shape.parts[i].pivot ?? _boundsCenter(part.getBounds());
          final matrix = Matrix4.identity()
            ..translateByDouble(
              partPose.translation.dx,
              partPose.translation.dy,
              0,
              1,
            )
            ..translateByDouble(pivot.dx, pivot.dy, 0, 1)
            ..rotateZ(partPose.rotation)
            ..translateByDouble(-pivot.dx, -pivot.dy, 0, 1);
          partPaths.add(_transformPath(part, matrix));
        }
      }
    }

    Canvas? bodyCanvas = canvas;
    if (creature) {
      final bodyBounds = _silhouetteBounds(
        body: paths.body,
        parts: paths.parts,
      );
      final origin = pose.bodyOriginBottom
          ? Offset(bodyBounds.center.dx, bodyBounds.bottom)
          : bodyBounds.center;
      bodyCanvas.save();
      bodyCanvas.translate(pose.bodyOffset.dx, pose.bodyOffset.dy);
      bodyCanvas.translate(origin.dx, origin.dy);
      if (pose.bodySkewX != 0) {
        bodyCanvas.transform(Matrix4.skewX(pose.bodySkewX).storage);
      }
      bodyCanvas.scale(pose.bodyScaleX, pose.bodyScaleY);
      if (pose.bodyRotation != 0) {
        bodyCanvas.rotate(pose.bodyRotation);
      }
      bodyCanvas.translate(-origin.dx, -origin.dy);
    }
    final body = bodyCanvas;

    Path? silhouette;
    Path silhouettePath() {
      return silhouette ??= paths.union(partPaths);
    }

    // 1. Stacked outline: merged body and transformed parts, filled and
    // stroked with the actual background color.
    if (ring) {
      final merged = silhouettePath();
      body.drawPath(merged, Paint()..color = background);
      body.drawPath(
        merged,
        Paint()
          ..color = background
          ..style = PaintingStyle.stroke
          ..strokeWidth = _outlineStrokeWidth(diameter)
          ..strokeJoin = StrokeJoin.round,
      );
    }

    // 2–5. Body, parts and image.
    if (mode == PotMode.image) {
      final plate = colors['surface.subtle'];
      final hasImage = image != null;
      if (!grayscale || !hasImage) {
        final platePaint = Paint()
          ..color = grayscale
              ? potGrayscale(plate).withValues(alpha: plate.a * opacity)
              : plate;
        body.drawPath(paths.body, platePaint);
      }
      if (hasImage) {
        body.save();
        body.clipPath(paths.body);
        final imagePaint = Paint()
          ..filterQuality = FilterQuality.medium
          ..isAntiAlias = true;
        if (grayscale) {
          imagePaint.colorFilter = ColorFilter.matrix(
            _grayAlphaMatrix(opacity),
          );
        }
        _drawImageCover(body, image!, imagePaint);
        body.restore();
      }
    } else if (grayscale) {
      final merged = silhouettePath();
      body.drawPath(
        merged,
        Paint()
          ..color = potGrayscale(
            resolved.body,
          ).withValues(alpha: resolved.body.a * opacity),
      );
    } else {
      final bodyPaint = Paint()..color = resolved.body;
      body.drawPath(paths.body, bodyPaint);
      for (final part in partPaths) {
        body.drawPath(part, bodyPaint);
      }
    }

    final thinOutline = resolved.thinOutlineColor;
    if (thinOutline != null && mode != PotMode.image) {
      final outlineColor = grayscale
          ? potGrayscale(thinOutline).withValues(alpha: thinOutline.a * opacity)
          : thinOutline;
      body.drawPath(
        silhouettePath(),
        Paint()
          ..color = outlineColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = PircSize.strokeBorder * 100.0 / diameter
          ..strokeJoin = StrokeJoin.round,
      );
    }

    // 5. Highlight and eyes (creature only). Both sit on the body, so they
    // stay inside its transform and follow every squash, hop and tilt.
    if (creature) {
      final highlight = shape.highlight;
      if (highlight != null) {
        body.drawPath(
          paths.highlight!,
          Paint()
            ..color = highlight.color.withValues(
              alpha: highlight.color.a * (grayscale ? opacity : 1),
            ),
        );
      }
      _paintEyes(body, pose, shape, diameter, resolved, colors);
      body.restore();
    }

    // 6. Expression symbols (creature only; list and history resolve null).
    if (creature && pose.expression != null) {
      _paintSymbols(
        canvas,
        pose,
        grayscale: grayscale,
        opacity: opacity,
        colors: colors,
      );
    }

    // 7. First letter (solid color only).
    if (mode == PotMode.solid && initial.isNotEmpty) {
      _paintLetter(
        canvas,
        diameter: diameter,
        letter: initial,
        resolved: resolved,
        colors: colors,
        grayscale: grayscale,
        opacity: opacity,
      );
    }

    canvas.restore();
  }

  void _paintEyes(
    Canvas canvas,
    PotPose pose,
    PircPotShape shape,
    double diameter,
    PotColorResolution resolved,
    PircColorTokens colors,
  ) {
    final smallFactor = diameter <= PircPot.smallEyeMaxSize
        ? (shape.id == 'star4' ? _star4SmallEyeFactor : PircPot.smallEyeFactor)
        : 1.0;
    final leftPoints = _scalePoints(
      pose.leftEyePoints,
      PircPotGeometry.eyeLeftCenter,
      smallFactor,
    );
    final rightPoints = _scalePoints(
      pose.rightEyePoints,
      PircPotGeometry.eyeRightCenter,
      smallFactor,
    );
    final leftHole = _scalePoints(
      pose.leftEyeHole,
      PircPotGeometry.eyeLeftCenter,
      smallFactor,
    );
    final rightHole = _scalePoints(
      pose.rightEyeHole,
      PircPotGeometry.eyeRightCenter,
      smallFactor,
    );
    final groupOrigin = _pointsBounds(<Offset>[
      ...leftPoints,
      ...rightPoints,
    ]).center;

    var eyeColor = resolved.eye;
    if (pose.grayscale) {
      eyeColor = potGrayscale(
        eyeColor,
      ).withValues(alpha: eyeColor.a * pose.opacity);
    }
    final fill = Paint()..color = eyeColor;

    canvas.save();
    // Shape placement transform from data/pot-avatar.json.
    canvas.translate(50, 48 + shape.eyeDy);
    canvas.scale(shape.eyeScale);
    canvas.translate(-50, -48);

    // Eye-group static/state transform around the combined eye bbox center.
    canvas.translate(groupOrigin.dx, groupOrigin.dy);
    canvas.translate(pose.eyeGroupOffset.dx, pose.eyeGroupOffset.dy);
    canvas.scale(pose.eyeGroupScale);
    canvas.translate(-groupOrigin.dx, -groupOrigin.dy);

    _drawEye(canvas, leftPoints, leftHole, pose.leftEye, fill);
    _drawEye(canvas, rightPoints, rightHole, pose.rightEye, fill);

    // Dizzy spirals replace the tiny eyes as a separate stroke overlay.
    if (pose.expression == 'dizzy' && pose.spiralOpacity > 0) {
      canvas.save();
      final spiralOrigin = _spiralBounds.center;
      canvas.translate(spiralOrigin.dx, spiralOrigin.dy);
      canvas.scale(pose.spiralScale);
      canvas.translate(-spiralOrigin.dx, -spiralOrigin.dy);
      final stroke = Paint()
        ..color = eyeColor.withValues(alpha: eyeColor.a * pose.spiralOpacity)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.8
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;
      _drawSpiral(
        canvas,
        _spiralLeft,
        _spiralLeftBounds.center,
        pose.spiralLeftRotation,
        stroke,
      );
      _drawSpiral(
        canvas,
        _spiralRight,
        _spiralRightBounds.center,
        pose.spiralRightRotation,
        stroke,
      );
      canvas.restore();
    }
    canvas.restore();
  }

  void _drawEye(
    Canvas canvas,
    List<Offset> points,
    List<Offset> hole,
    PotEyePose transform,
    Paint fill,
  ) {
    if (points.isEmpty) return;
    final origin = _pointsBounds(points).center;
    canvas.save();
    canvas.translate(origin.dx, origin.dy);
    canvas.scale(transform.scaleX, transform.scaleY);
    if (transform.rotation != 0) canvas.rotate(transform.rotation);
    canvas.translate(-origin.dx, -origin.dy);
    canvas.drawPath(PotEyes.path(points, hole: hole), fill);
    canvas.restore();
  }

  void _drawSpiral(
    Canvas canvas,
    Path path,
    Offset origin,
    double rotation,
    Paint paint,
  ) {
    canvas.save();
    canvas.translate(origin.dx, origin.dy);
    canvas.rotate(rotation);
    canvas.translate(-origin.dx, -origin.dy);
    canvas.drawPath(path, paint);
    canvas.restore();
  }

  void _paintSymbols(
    Canvas canvas,
    PotPose pose, {
    required bool grayscale,
    required double opacity,
    required PircColorTokens colors,
  }) {
    final expression = pose.expression;
    if (expression == null) return;
    final animated = pose.animated;
    final ms = pose.expressionSeconds * 1000.0;
    final fade = animated
        ? (ms / PircMotion.fast.inMilliseconds).clamp(0.0, 1.0)
        : 1.0;

    var ink = colors['text.primary'];
    if (grayscale) {
      ink = potGrayscale(ink).withValues(alpha: ink.a * opacity);
    }

    switch (expression) {
      case 'question':
        final glyph = PircPotGeometry.overlays.question;
        var y = 0.0;
        if (animated) {
          final p = _positiveMod(ms, 1800) / 1800.0;
          y = _track(
            const <double>[0, .5, 1],
            const <double>[0, -4, 0],
            p,
            Curves.easeInOut,
          );
        }
        _paintGlyph(
          canvas,
          glyph.text,
          at: glyph.at + Offset(0, y),
          size: glyph.size,
          weight: glyph.weight ?? 800,
          color: ink.withValues(alpha: ink.a * fade),
        );
      case 'exclaim':
        final glyph = PircPotGeometry.overlays.exclaim;
        if (!animated) {
          _paintGlyph(
            canvas,
            glyph.text,
            at: glyph.at,
            size: glyph.size,
            weight: glyph.weight ?? 800,
            color: ink,
          );
        } else {
          final p = _positiveMod(ms, 1800) / 1800.0;
          final scale = _track(
            const <double>[0, .12, .22, 1],
            const <double>[.3, 1.15, 1, 1],
            p,
            PircMotion.springCurve,
          );
          final alpha = _track(
            const <double>[0, .12, .22, 1],
            const <double>[0, 1, 1, 1],
            p,
            PircMotion.springCurve,
          );
          _paintGlyph(
            canvas,
            glyph.text,
            at: glyph.at,
            size: glyph.size,
            weight: glyph.weight ?? 800,
            color: ink.withValues(alpha: ink.a * alpha),
            scale: scale,
          );
        }
      case 'sleep':
        final glyphs = PircPotGeometry.overlays.sleep;
        for (var i = 0; i < glyphs.length; i++) {
          final glyph = glyphs[i];
          if (!animated) {
            _paintGlyph(
              canvas,
              glyph.text,
              at: glyph.at,
              size: glyph.size,
              weight: 800,
              color: ink,
            );
            continue;
          }
          final local = ms - i * 800.0;
          if (local < 0) continue;
          final p = _positiveMod(local, 2400) / 2400.0;
          final u = Curves.easeOut.transform(p);
          final dx = 6.0 * u;
          final dy = 6.0 - 16.0 * u;
          final alpha = p < .3
              ? Curves.easeOut.transform(p / .3)
              : 1 - Curves.easeOut.transform((p - .3) / .7);
          _paintGlyph(
            canvas,
            glyph.text,
            at: glyph.at + Offset(dx, dy),
            size: glyph.size,
            weight: 800,
            color: ink.withValues(alpha: ink.a * alpha * fade),
          );
        }
      case 'sweat':
        var dropColor = PircPotGeometry.overlays.sweatDropColor;
        if (grayscale) {
          dropColor = potGrayscale(
            dropColor,
          ).withValues(alpha: dropColor.a * opacity);
        }
        var dy = 0.0;
        var alpha = 1.0;
        if (animated) {
          final p = _positiveMod(ms, 2000) / 2000.0;
          dy = _track(
            const <double>[0, .20, .80, 1],
            const <double>[-4, 0, 8, 12],
            p,
            PircMotion.exitCurve,
          );
          alpha = _track(
            const <double>[0, .20, .80, 1],
            const <double>[0, 1, 1, 0],
            p,
            PircMotion.exitCurve,
          );
          alpha *= fade;
        }
        if (alpha <= 0) return;
        canvas.save();
        canvas.translate(0, dy);
        canvas.drawPath(
          _sweatDrop,
          Paint()..color = dropColor.withValues(alpha: dropColor.a * alpha),
        );
        canvas.restore();
    }
  }

  void _paintLetter(
    Canvas canvas, {
    required double diameter,
    required String letter,
    required PotColorResolution resolved,
    required PircColorTokens colors,
    required bool grayscale,
    required double opacity,
  }) {
    final logicalSize = (diameter * PircPot.letterSizeRatio).roundToDouble();
    final gridSize = logicalSize * 100.0 / diameter;
    var ink = resolved.letter;
    if (grayscale) {
      ink = potGrayscale(ink).withValues(alpha: ink.a * opacity);
    }
    final painter = _glyphPainter(letter, gridSize, FontWeight.w600, ink);
    painter.paint(
      canvas,
      Offset(50 - painter.width / 2, 50 - painter.height / 2),
    );
  }

  void _paintGlyph(
    Canvas canvas,
    String text, {
    required Offset at,
    required double size,
    required int weight,
    required Color color,
    double opacity = 1,
    double scale = 1,
  }) {
    if (opacity <= 0 && color.a == 0) return;
    final effective = color.withValues(alpha: color.a * opacity);
    if (effective.a <= 0) return;
    final painter = _glyphPainter(
      text,
      size,
      FontWeight.values[(weight ~/ 100 - 1).clamp(0, 8)],
      effective,
    );
    final baseline = painter.computeDistanceToActualBaseline(
      TextBaseline.alphabetic,
    );
    final left = at.dx - painter.width / 2;
    final top = at.dy - baseline;
    if (scale != 1) {
      final center = Offset(at.dx, at.dy - size * 0.35);
      canvas.save();
      canvas.translate(center.dx, center.dy);
      canvas.scale(scale);
      canvas.translate(-center.dx, -center.dy);
      painter.paint(canvas, Offset(left, top));
      canvas.restore();
    } else {
      painter.paint(canvas, Offset(left, top));
    }
  }

  TextPainter _glyphPainter(
    String text,
    double size,
    FontWeight weight,
    Color color,
  ) {
    final key = _GlyphKey(
      text: text,
      size: size,
      weight: weight,
      color: color,
      fontFamily: fontFamily,
      fontFamilyFallback: fontFamilyFallback,
      locale: locale,
    );
    final cached = _glyphCache.remove(key);
    if (cached != null) {
      // Reinsert to keep recently painted glyphs at the MRU end.
      _glyphCache[key] = cached;
      return cached;
    }
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          fontFamily: fontFamily,
          fontFamilyFallback: fontFamilyFallback.isEmpty
              ? null
              : fontFamilyFallback,
          fontSize: size,
          fontWeight: weight,
          height: 1,
          color: color,
        ),
      ),
      textDirection: TextDirection.ltr,
      textScaler: TextScaler.noScaling,
      locale: locale,
    )..layout();
    _glyphCache[key] = painter;
    while (_glyphCache.length > maxGlyphCacheSize) {
      final oldest = _glyphCache.keys.first;
      _glyphCache.remove(oldest)?.dispose();
    }
    return painter;
  }

  @override
  bool shouldRepaint(covariant PotPainter oldDelegate) {
    return oldDelegate.driver != driver ||
        oldDelegate.shapeId != shapeId ||
        oldDelegate.seed != seed ||
        oldDelegate.color != color ||
        oldDelegate.background != background ||
        oldDelegate.colors != colors ||
        oldDelegate.mode != mode ||
        oldDelegate.presentation.mood != presentation.mood ||
        oldDelegate.presentation.badge != presentation.badge ||
        oldDelegate.presentation.expression != presentation.expression ||
        oldDelegate.presentation.animate != presentation.animate ||
        oldDelegate.surface != surface ||
        oldDelegate.initial != initial ||
        oldDelegate.image != image ||
        oldDelegate.ring != ring ||
        oldDelegate.fontFamily != fontFamily ||
        !_sameStrings(oldDelegate.fontFamilyFallback, fontFamilyFallback) ||
        oldDelegate.locale != locale;
  }
}

bool _sameStrings(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

class _GlyphKey {
  const _GlyphKey({
    required this.text,
    required this.size,
    required this.weight,
    required this.color,
    required this.fontFamily,
    required this.fontFamilyFallback,
    required this.locale,
  });

  final String text;
  final double size;
  final FontWeight weight;
  final Color color;
  final String? fontFamily;
  final List<String> fontFamilyFallback;
  final Locale? locale;

  @override
  bool operator ==(Object other) =>
      other is _GlyphKey &&
      other.text == text &&
      other.size == size &&
      other.weight == weight &&
      other.color == color &&
      other.fontFamily == fontFamily &&
      _sameStrings(other.fontFamilyFallback, fontFamilyFallback) &&
      other.locale == locale;

  @override
  int get hashCode => Object.hash(
    text,
    size,
    weight,
    color,
    fontFamily,
    Object.hashAll(fontFamilyFallback),
    locale,
  );
}

double _outlineStrokeWidth(double diameter) {
  return math.min(
    PircPot.outlineMaxUnits,
    2 * PircPot.outlineWidth * 100.0 / diameter,
  );
}

List<Offset> _scalePoints(List<Offset> points, Offset center, double factor) {
  if (factor == 1) return points;
  return <Offset>[
    for (final p in points)
      Offset(
        center.dx + (p.dx - center.dx) * factor,
        center.dy + (p.dy - center.dy) * factor,
      ),
  ];
}

Rect _pointsBounds(List<Offset> points) {
  if (points.isEmpty) return Rect.zero;
  var minX = points.first.dx;
  var maxX = points.first.dx;
  var minY = points.first.dy;
  var maxY = points.first.dy;
  for (final p in points.skip(1)) {
    minX = math.min(minX, p.dx);
    maxX = math.max(maxX, p.dx);
    minY = math.min(minY, p.dy);
    maxY = math.max(maxY, p.dy);
  }
  return Rect.fromLTRB(minX, minY, maxX, maxY);
}

Offset _boundsCenter(Rect rect) => rect.center;

Rect _silhouetteBounds({required Path body, required List<Path> parts}) {
  var bounds = body.getBounds();
  for (final part in parts) {
    bounds = bounds.expandToInclude(part.getBounds());
  }
  return bounds;
}

Path _transformPath(Path path, Matrix4 matrix) {
  return path.transform(Float64List.fromList(matrix.storage));
}

void _drawImageCover(Canvas canvas, ui.Image image, Paint paint) {
  final width = image.width.toDouble();
  final height = image.height.toDouble();
  if (width <= 0 || height <= 0) return;
  final scale = math.max(100.0 / width, 100.0 / height);
  final destination = Rect.fromCenter(
    center: const Offset(50, 50),
    width: width * scale,
    height: height * scale,
  );
  canvas.drawImageRect(
    image,
    Rect.fromLTWH(0, 0, width, height),
    destination,
    paint,
  );
}

double _positiveMod(double value, double modulus) {
  final result = value % modulus;
  return result < 0 ? result + modulus : result;
}

double _track(List<double> times, List<double> values, double t, Curve curve) {
  if (t <= times.first) return values.first;
  if (t >= times.last) return values.last;
  for (var i = 0; i < times.length - 1; i++) {
    if (t <= times[i + 1]) {
      final span = times[i + 1] - times[i];
      final local = span <= 0 ? 1.0 : (t - times[i]) / span;
      final u = curve.transform(local.clamp(0.0, 1.0));
      return values[i] + (values[i + 1] - values[i]) * u;
    }
  }
  return values.last;
}

Path _parseOverlayPath(String source) {
  final proxy = _OverlayPathProxy();
  writeSvgPathDataToPath(source, proxy);
  return proxy.path;
}

class _OverlayPathProxy extends PathProxy {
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
