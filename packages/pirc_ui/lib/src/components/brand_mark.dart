import 'package:flutter/material.dart';

/// The static pirc app mark, drawn from `docs/design/brand/app-icon-light.svg`
/// and `app-icon-dark.svg`.
///
/// It has no animation, ticker or state: the first-run surfaces use this
/// static visual until the shared F avatar painter replaces it later. It is
/// reusable wherever the brand mark is needed (welcome, pairing, previews).
class PircBrandMark extends StatelessWidget {
  const PircBrandMark({
    super.key,
    this.size = 88,
    this.brightness,
    this.semanticLabel,
  });

  /// Square logical size of the mark.
  final double size;

  /// Which app icon variant to draw. Null follows the ambient theme brightness.
  final Brightness? brightness;

  /// When non-null, exposes the mark as an image with this label. Otherwise
  /// the mark is decorative and hidden from semantics.
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final mode = brightness ?? Theme.of(context).brightness;
    final mark = RepaintBoundary(
      child: CustomPaint(
        size: Size.square(size),
        painter: PircBrandMarkPainter(mode),
      ),
    );
    final sized = SizedBox.square(dimension: size, child: mark);
    if (semanticLabel == null) return ExcludeSemantics(child: sized);
    return Semantics(image: true, label: semanticLabel, child: sized);
  }
}

/// Paints [PircBrandMark] in the 160-unit coordinates of the brand SVG.
class PircBrandMarkPainter extends CustomPainter {
  const PircBrandMarkPainter(this.brightness);

  final Brightness brightness;

  /// The brand SVG's view box.
  static const double viewBox = 160;

  /// The app icon's rounded-square corner radius in view-box units.
  static const double cornerRadius = 36;

  /// Brand colors from `docs/design/brand/app-icon-{light,dark}.svg`.
  static const Color lightBackground = Color(0xFFEEEAF8);
  static const Color lightStroke = Color(0xFF6E57C8);
  static const Color lightDot = Color(0xFF4D3C91);
  static const Color darkBackground = Color(0xFF23232B);
  static const Color darkStroke = Color(0xFF9A8CF4);
  static const Color darkDot = Color(0xFFF7F4FF);

  @override
  void paint(Canvas canvas, Size size) {
    final side = size.shortestSide;
    if (side <= 0) return;
    final scale = side / viewBox;
    final dark = brightness == Brightness.dark;

    canvas.save();
    canvas.translate(
      (size.width - viewBox * scale) / 2,
      (size.height - viewBox * scale) / 2,
    );
    canvas.scale(scale);

    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(0, 0, viewBox, viewBox),
        const Radius.circular(cornerRadius),
      ),
      Paint()..color = dark ? darkBackground : lightBackground,
    );

    final glyph = Path()
      ..moveTo(35, 44)
      ..lineTo(83, 44)
      ..cubicTo(132, 44, 132, 107, 83, 107)
      ..lineTo(59, 107)
      ..moveTo(81, 107)
      ..quadraticBezierTo(102, 116, 121, 128);
    canvas.drawPath(
      glyph,
      Paint()
        ..color = dark ? darkStroke : lightStroke
        ..style = PaintingStyle.stroke
        ..strokeWidth = 20
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
    canvas.drawCircle(
      const Offset(35, 119),
      10,
      Paint()..color = dark ? darkDot : lightDot,
    );

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant PircBrandMarkPainter oldDelegate) =>
      oldDelegate.brightness != brightness;
}
