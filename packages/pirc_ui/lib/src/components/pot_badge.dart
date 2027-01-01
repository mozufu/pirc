import 'dart:math' as math;

import 'package:flutter/animation.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';

import '../theme.dart';
import '../tokens.g.dart';
import 'pot_paths.dart';
import 'pot_pose.dart';
import 'pot_state.dart';

/// Paints the single bottom-right pot badge over an avatar of the same box.
///
/// The badge is never painted for creature or history avatars. Its position
/// follows the resolved shape's badge anchor, its size is
/// `max(14, round(diameter * 0.34))`, and the typing badge is a capsule
/// 1.55 times wider. The ring is 2 logical px of the surrounding [background].
///
/// Place a `CustomPaint(painter: PotBadgePainter(...))` over the painter in
/// the same square bounds. It repaints from [driver] and needs no widget
/// rebuild per frame.
class PotBadgePainter extends CustomPainter {
  PotBadgePainter({
    required this.driver,
    required this.shapeId,
    required this.seed,
    required this.diameter,
    required this.background,
    required this.colors,
    this.badge,
  }) : super(repaint: driver);

  final PotFrameDriver driver;
  final String shapeId;
  final int seed;
  final double diameter;
  final Color background;
  final PircColorTokens colors;

  /// Explicit badge override; null uses the driver's resolved visible badge.
  final PotBadge? badge;

  PotBadge? _visibleBadge() {
    final surface = driver.surface;
    final mode = driver.mode;
    if (mode == PotMode.creature || surface == PotSurface.history) return null;
    final resolved =
        badge ??
        driver.badge ??
        resolvePotBadge(
          presentation: driver.presentation,
          surface: surface,
          mode: mode,
        );
    if (resolved == PotBadge.lead && surface != PotSurface.group) return null;
    return resolved;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final visible = _visibleBadge();
    if (visible == null || diameter <= 0) return;
    final shape = PotPaths.resolve(shapeId, seed: seed).shape;
    final anchor = shape.badgeAnchor;

    // Draw in the 100-grid like PotPainter so the anchor is directly shared.
    final pxToGrid = 100.0 / diameter;
    final bs = math.max(
      PircPot.badgeMinSize,
      (diameter * PircPot.badgeSizeRatio).roundToDouble(),
    );
    final bw = visible == PotBadge.typing
        ? (bs * PircPot.badgePillRatio).roundToDouble()
        : bs;
    final width = bw * pxToGrid;
    final height = bs * pxToGrid;
    final radius = height / 2;
    final ring = PircPot.badgeRing * pxToGrid;
    final rect = Rect.fromCenter(center: anchor, width: width, height: height);

    canvas.save();
    canvas.scale(diameter / 100.0);

    // Ring: 2 logical px of the actual surrounding background.
    final outer = Rect.fromCenter(
      center: anchor,
      width: width + ring * 2,
      height: height + ring * 2,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(outer, Radius.circular(radius + ring)),
      Paint()..color = background,
    );

    final fill = switch (visible) {
      PotBadge.typing => colors['surface.subtle'],
      PotBadge.working => colors['status.success'],
      PotBadge.waiting => colors['status.warning'],
      PotBadge.lead => colors['pot.badgeLead'],
      PotBadge.quota => colors['status.danger'],
      PotBadge.off => colors['text.faint'],
      PotBadge.paused => colors['text.muted'],
    };
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, Radius.circular(radius)),
      Paint()..color = fill,
    );

    switch (visible) {
      case PotBadge.typing:
        _paintDots(
          canvas,
          anchor: anchor,
          bs: bs,
          pxToGrid: pxToGrid,
          color: colors['text.secondary'],
          rise: PircSize.typingDotRise * pxToGrid,
        );
      case PotBadge.working:
        _paintIcon(
          canvas,
          rect: rect,
          bs: bs,
          pxToGrid: pxToGrid,
          ratio: PircPot.badgeCrownRatio,
          icon: _BadgeIcon.working,
          color: colors['pot.badgeWorkingIcon'],
        );
      case PotBadge.waiting:
        // Plain solid dot; the ring separates it from the avatar.
        break;
      case PotBadge.lead:
        _paintIcon(
          canvas,
          rect: rect,
          bs: bs,
          pxToGrid: pxToGrid,
          ratio: PircPot.badgeCrownRatio,
          icon: _BadgeIcon.lead,
          color: colors['pot.badgeOnColor'],
        );
      case PotBadge.quota:
        _paintIcon(
          canvas,
          rect: rect,
          bs: bs,
          pxToGrid: pxToGrid,
          ratio: PircPot.badgeIconRatio,
          icon: _BadgeIcon.quota,
          color: colors['pot.badgeOnColor'],
        );
      case PotBadge.off:
        _paintIcon(
          canvas,
          rect: rect,
          bs: bs,
          pxToGrid: pxToGrid,
          ratio: PircPot.badgeIconRatio,
          icon: _BadgeIcon.off,
          color: colors['pot.badgeOnColor'],
        );
      case PotBadge.paused:
        _paintIcon(
          canvas,
          rect: rect,
          bs: bs,
          pxToGrid: pxToGrid,
          ratio: PircPot.badgeIconRatio,
          icon: _BadgeIcon.paused,
          color: colors['pot.badgeOnColor'],
        );
    }
    canvas.restore();
  }

  void _paintDots(
    Canvas canvas, {
    required Offset anchor,
    required double bs,
    required double pxToGrid,
    required Color color,
    required double rise,
  }) {
    final dot = bs * PircPot.badgeDotRatio * pxToGrid;
    final gap = bs * PircPot.badgeDotGapRatio * pxToGrid;
    final total = dot * 3 + gap * 2;
    final paint = Paint()..color = color;
    final elapsedUs = driver.elapsed.inMicroseconds;
    final periodUs = PircMotion.typingDots.inMicroseconds;
    final staggerUs = PircMotion.typingDotStagger.inMicroseconds;
    for (var i = 0; i < 3; i++) {
      final x = anchor.dx - total / 2 + dot / 2 + i * (dot + gap);
      var y = anchor.dy;
      var opacity = 1.0;
      if (driver.isAnimated) {
        final local = elapsedUs - i * staggerUs;
        if (local >= 0) {
          final p = (local % periodUs) / periodUs;
          if (p < .3) {
            final u = Curves.easeInOut.transform(p / .3);
            y -= rise * u;
            opacity = .45 + .55 * u;
          } else if (p < .6) {
            final u = Curves.easeInOut.transform((p - .3) / .3);
            y -= rise * (1 - u);
            opacity = 1 - .55 * u;
          } else {
            opacity = .45;
          }
        }
      }
      paint.color = color.withValues(alpha: color.a * opacity);
      canvas.drawCircle(Offset(x, y), dot / 2, paint);
    }
  }

  void _paintIcon(
    Canvas canvas, {
    required Rect rect,
    required double bs,
    required double pxToGrid,
    required double ratio,
    required _BadgeIcon icon,
    required Color color,
  }) {
    final content = bs * ratio * pxToGrid;
    final scale = content / 24.0;
    final left = rect.center.dx - content / 2;
    final top = rect.center.dy - content / 2;

    canvas.save();
    canvas.translate(left, top);
    canvas.scale(scale);

    final fill = Paint()
      ..color = color
      ..style = PaintingStyle.fill;
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.6
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    switch (icon) {
      case _BadgeIcon.lead:
        final crown = Path()
          ..moveTo(3.5, 8.2)
          ..lineTo(8.1, 11.8)
          ..lineTo(12, 5)
          ..lineTo(15.9, 11.8)
          ..lineTo(20.5, 8.2)
          ..lineTo(18.8, 17.5)
          ..lineTo(5.2, 17.5)
          ..close();
        canvas.drawPath(crown, fill);
        canvas.drawPath(
          crown,
          Paint()
            ..color = color
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.6
            ..strokeJoin = StrokeJoin.round,
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            const Rect.fromLTRB(5.2, 18.6, 18.8, 20.8),
            const Radius.circular(1.1),
          ),
          fill,
        );
      case _BadgeIcon.working:
        // A gear: a ring with six teeth.
        const center = Offset(12, 12);
        canvas.drawCircle(center, 5.4, stroke..strokeWidth = 3.8);
        final tooth = Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 4.4;
        for (var i = 0; i < 6; i++) {
          final out = Offset.fromDirection(i * math.pi / 3 + math.pi / 6);
          canvas.drawLine(center + out * 6.5, center + out * 10.6, tooth);
        }
      case _BadgeIcon.quota:
        final arc = Path()
          ..addArc(
            Rect.fromCircle(center: const Offset(12, 16), radius: 7),
            math.pi,
            math.pi,
          );
        canvas.drawPath(arc, stroke);
        canvas.drawLine(const Offset(12, 16), const Offset(8.5, 12), stroke);
      case _BadgeIcon.off:
        canvas.drawLine(const Offset(12, 4), const Offset(12, 11), stroke);
        final arc = Path()
          ..addArc(
            Rect.fromCircle(center: const Offset(12, 12), radius: 6.5),
            -3 * math.pi / 4,
            -3 * math.pi / 2,
          );
        canvas.drawPath(arc, stroke);
      case _BadgeIcon.paused:
        for (final x in const <double>[7, 13.5]) {
          canvas.drawRRect(
            RRect.fromRectAndRadius(
              Rect.fromLTWH(x, 6, 3.5, 12),
              const Radius.circular(1.2),
            ),
            fill,
          );
        }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant PotBadgePainter oldDelegate) {
    return oldDelegate.driver != driver ||
        oldDelegate.shapeId != shapeId ||
        oldDelegate.seed != seed ||
        oldDelegate.diameter != diameter ||
        oldDelegate.background != background ||
        oldDelegate.colors != colors ||
        oldDelegate.badge != badge;
  }
}

enum _BadgeIcon { lead, working, quota, off, paused }

@visibleForTesting
double potBadgeSize(double diameter) => math.max(
  PircPot.badgeMinSize,
  (diameter * PircPot.badgeSizeRatio).roundToDouble(),
);

@visibleForTesting
double potBadgeWidth(double diameter, PotBadge badge) {
  final bs = potBadgeSize(diameter);
  return badge == PotBadge.typing
      ? (bs * PircPot.badgePillRatio).roundToDouble()
      : bs;
}
