import 'dart:math' as math;
import 'dart:ui' show SemanticsRole;

import 'package:flutter/material.dart';

import '../motion.dart';
import '../theme.dart';
import '../tokens.g.dart';

/// Shared progress sizes: 12 in compact titles, 16 inline and 20 for blocks.
enum PircProgressSize {
  compact(PircSize.progressCompact),
  inline(PircSize.progressInline),
  block(PircSize.progressBlock);

  const PircProgressSize(this.dimension);

  final double dimension;

  double get strokeWidth => PircSize.progressStrokeWidth;
}

/// The unified spinner at the selected [size].
///
/// While the unified motion policy allows loops it draws a rotating
/// 270-degree arc. Under reduced motion and when motion is off it is a
/// complete static circle (no rotation). Screen readers get the loading
/// spinner role and [semanticLabel] when the context has one. The outer
/// [SizedBox] or constraints can still limit the drawn size.
class PircProgress extends StatefulWidget {
  const PircProgress({
    super.key,
    this.size = PircProgressSize.inline,
    this.color,
    this.semanticLabel,
  });

  final PircProgressSize size;
  final Color? color;
  final String? semanticLabel;

  @override
  State<PircProgress> createState() => _PircProgressState();
}

class _PircProgressState extends State<PircProgress>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: PircMotion.ringLap,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final policy = PircMotionPolicy.of(context);
    if (policy.allowsLoops) {
      if (!_controller.isAnimating) _controller.repeat();
    } else {
      _controller.stop();
      _controller.value = 0;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final color = widget.color ?? colors['accent.default'];
    final dimension = widget.size.dimension;
    return Semantics(
      label: widget.semanticLabel,
      role: SemanticsRole.loadingSpinner,
      child: RepaintBoundary(
        child: SizedBox.square(
          dimension: dimension,
          child: AnimatedBuilder(
            animation: _controller,
            builder: (context, _) => CustomPaint(
              size: Size.square(dimension),
              painter: PircProgressPainter(
                turn: _controller.value,
                color: color,
                strokeWidth: widget.size.strokeWidth,
                fullCircle: !PircMotionPolicy.of(context).allowsLoops,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Paints the shared progress mark; exposed so tests can read its state.
class PircProgressPainter extends CustomPainter {
  const PircProgressPainter({
    required this.turn,
    required this.color,
    required this.strokeWidth,
    this.fullCircle = false,
  });

  /// Fraction of one full rotation, 0..1.
  final double turn;
  final Color color;
  final double strokeWidth;

  /// Draws the complete static circle used under reduced motion and off.
  final bool fullCircle;

  @override
  void paint(Canvas canvas, Size size) {
    final radius = math.max(0.0, (size.shortestSide - strokeWidth) / 2);
    if (radius <= 0) return;
    final rect = Rect.fromCircle(
      center: size.center(Offset.zero),
      radius: radius,
    );
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;
    final start = -math.pi / 2 + (fullCircle ? 0 : turn * 2 * math.pi);
    final sweep = fullCircle ? math.pi * 2 : math.pi * 1.5;
    canvas.drawArc(rect, start, sweep, false, paint);
  }

  @override
  bool shouldRepaint(covariant PircProgressPainter oldDelegate) =>
      oldDelegate.turn != turn ||
      oldDelegate.color != color ||
      oldDelegate.strokeWidth != strokeWidth ||
      oldDelegate.fullCircle != fullCircle;
}

/// Convenience alias for a [PircProgress] spinner.
typedef PircSpinner = PircProgress;
