import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme.dart';
import 'progress_ring.dart';

export 'progress_ring.dart'
    show
        PircProgressRingGeometry,
        ProgressRing,
        ProgressRingSize,
        ProgressRingStatus;

/// The real work results of plan UX-07, plus the running and stopping states
/// that lead to them.
enum ResultStatus {
  /// Work is running: the ring advances one lap per second.
  running,

  /// A confirmed successful result: the ring finishes its lap and closes into
  /// a check. The success color is used only for this status.
  completed,

  /// The run ended but tests failed or it only partially completed: a neutral
  /// completion mark, with the actual breakdown supplied beside it.
  partial,

  /// The run failed: a static error symbol, with the reason and handling entry
  /// supplied beside it.
  failed,

  /// A stop was requested and waits for the host to confirm; keep showing the
  /// running mark and prevent repeated presses until [cancelled] arrives.
  stopping,

  /// The host confirmed the stop: a static abort symbol.
  cancelled,

  /// Approval or an answer is needed: a static waiting symbol, with the
  /// actionable card beside it.
  needsInput,

  /// The result is unknown: a static pending-confirmation symbol, with a
  /// query entry beside it. Never resend automatically.
  unknown,
}

/// The shared result indicator of plan UX-07 (F §5.7).
///
/// [ResultStatus.running] and [ResultStatus.completed] use [ProgressRing];
/// every non-success result uses a static symbol and never passes through the
/// success check or the success color. The indicator is the mark only: the
/// caller keeps the result text, breakdown, reason and handling entry outside
/// it, updates them immediately, and gives each work and round its own key.
class ResultIndicator extends StatelessWidget {
  const ResultIndicator({
    super.key,
    required this.status,
    this.size = ProgressRingSize.standard,
    this.semanticLabel,
    this.liveRegion = false,
  });

  final ResultStatus status;
  final ProgressRingSize size;

  /// Status text for screen readers. It updates immediately with [status],
  /// even while a completion animation finishes.
  final String? semanticLabel;

  /// Whether the status change is announced as a live-region update.
  final bool liveRegion;

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final Widget mark = switch (status) {
      ResultStatus.running || ResultStatus.stopping => ProgressRing(
        status: ProgressRingStatus.running,
        size: size,
      ),
      ResultStatus.completed => ProgressRing(
        status: ProgressRingStatus.completed,
        size: size,
      ),
      ResultStatus.needsInput => _ResultMark(
        status: status,
        size: size,
        color: colors['text.warning'],
      ),
      ResultStatus.failed => _ResultMark(
        status: status,
        size: size,
        color: colors['status.danger'],
      ),
      ResultStatus.partial ||
      ResultStatus.cancelled ||
      ResultStatus.unknown => _ResultMark(
        status: status,
        size: size,
        color: colors['text.secondary'],
      ),
    };
    return Semantics(
      label: semanticLabel,
      liveRegion: liveRegion,
      child: ExcludeSemantics(child: mark),
    );
  }
}

class _ResultMark extends StatelessWidget {
  const _ResultMark({
    required this.status,
    required this.size,
    required this.color,
  });

  final ResultStatus status;
  final ProgressRingSize size;
  final Color color;

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: SizedBox.square(
      dimension: size.dimension,
      child: CustomPaint(
        size: Size.square(size.dimension),
        painter: PircResultMarkPainter(
          status: status,
          color: color,
          strokeWidth: size.strokeWidth,
        ),
      ),
    ),
  );
}

/// Paints the static non-success result symbols on the 24-grid; exposed so
/// tests can read their state. The running and completed statuses use
/// [PircProgressRingPainter] instead.
class PircResultMarkPainter extends CustomPainter {
  const PircResultMarkPainter({
    required this.status,
    required this.color,
    required this.strokeWidth,
  });

  final ResultStatus status;
  final Color color;

  /// Stroke width in 24-grid units.
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final side = size.shortestSide;
    if (side <= 0) return;
    final scale = side / PircProgressRingGeometry.grid;
    canvas.save();
    canvas.translate((size.width - side) / 2, (size.height - side) / 2);
    canvas.scale(scale);

    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    switch (status) {
      case ResultStatus.partial:
        // Neutral completion: a circle with a dash, never the success check.
        canvas.drawCircle(
          const Offset(
            PircProgressRingGeometry.center,
            PircProgressRingGeometry.center,
          ),
          PircProgressRingGeometry.radius,
          paint,
        );
        _line(canvas, paint, 8, 12, 16, 12);
      case ResultStatus.failed:
        // Error cross.
        _line(canvas, paint, 6, 6, 18, 18);
        _line(canvas, paint, 18, 6, 6, 18);
      case ResultStatus.cancelled:
        // Abort: a circle crossed by a diagonal bar.
        canvas.drawCircle(
          const Offset(
            PircProgressRingGeometry.center,
            PircProgressRingGeometry.center,
          ),
          PircProgressRingGeometry.radius,
          paint,
        );
        const edge =
            PircProgressRingGeometry.center -
            PircProgressRingGeometry.radius / math.sqrt2;
        _line(canvas, paint, edge, edge, 24 - edge, 24 - edge);
      case ResultStatus.needsInput:
        // Waiting: two upright bars, as in the F work row waiting symbol.
        _line(canvas, paint, 9, 7, 9, 17);
        _line(canvas, paint, 15, 7, 15, 17);
      case ResultStatus.unknown:
        // Pending confirmation: a static clock.
        canvas.drawCircle(
          const Offset(
            PircProgressRingGeometry.center,
            PircProgressRingGeometry.center,
          ),
          PircProgressRingGeometry.radius,
          paint,
        );
        final hands = Path()
          ..moveTo(12, 7)
          ..lineTo(12, 12)
          ..lineTo(15, 14);
        canvas.drawPath(hands, paint);
      case ResultStatus.running ||
          ResultStatus.completed ||
          ResultStatus.stopping:
        break;
    }
    canvas.restore();
  }

  void _line(
    Canvas canvas,
    Paint paint,
    double x1,
    double y1,
    double x2,
    double y2,
  ) {
    canvas.drawLine(Offset(x1, y1), Offset(x2, y2), paint);
  }

  @override
  bool shouldRepaint(covariant PircResultMarkPainter oldDelegate) =>
      oldDelegate.status != status ||
      oldDelegate.color != color ||
      oldDelegate.strokeWidth != strokeWidth;
}
