import 'dart:math' as math;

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

/// The unified spinner: a 270-degree round arc at the selected [size].
///
/// It loops while the unified motion policy allows loops and is static at a
/// fixed arc under reduced motion and when motion is off. The outer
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
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Paints the shared spinner arc; exposed so tests can read its state.
class PircProgressPainter extends CustomPainter {
  const PircProgressPainter({
    required this.turn,
    required this.color,
    required this.strokeWidth,
  });

  /// Fraction of one full rotation, 0..1.
  final double turn;
  final Color color;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final radius = math.max(0.0, (size.shortestSide - strokeWidth) / 2);
    if (radius <= 0) return;
    final rect =
        Offset(size.width / 2, size.height / 2) & Size.square(radius * 2);
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;
    final start = -math.pi / 2 + turn * 2 * math.pi;
    canvas.drawArc(rect, start, math.pi * 1.5, false, paint);
  }

  @override
  bool shouldRepaint(covariant PircProgressPainter oldDelegate) =>
      oldDelegate.turn != turn ||
      oldDelegate.color != color ||
      oldDelegate.strokeWidth != strokeWidth;
}

/// Convenience alias for a [PircProgress] spinner.
typedef PircSpinner = PircProgress;
