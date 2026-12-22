import 'dart:math' as math;
import 'dart:ui' show PathMetric;

import 'package:flutter/material.dart';

import '../motion.dart';
import '../theme.dart';
import '../tokens.g.dart';

/// The 24-grid geometry of F §5.7: a circle of radius 9 around (12, 12) and
/// the check that continues from the circle's end point.
abstract final class PircProgressRingGeometry {
  /// The grid viewBox is 24 x 24 units; all painter values are in the grid.
  static const double grid = 24;
  static const double center = 12;
  static const double radius = 9;
  static const double strokeWidth = 2.4;
  static const double compactStrokeWidth = 3;

  /// Length of the running arc, in grid units.
  static const double arcLength = 14;

  /// The circle starts at (3, 12), goes clockwise, and ends at (3, 12).
  static final Path circlePath = Path()
    ..moveTo(3, 12)
    ..arcToPoint(
      const Offset(21, 12),
      radius: const Radius.circular(radius),
      clockwise: true,
    )
    ..arcToPoint(
      const Offset(3, 12),
      radius: const Radius.circular(radius),
      clockwise: true,
    );

  /// Circle followed by the check continuation to (10, 17) and (19, 7).
  static final Path combinedPath = Path()
    ..moveTo(3, 12)
    ..arcToPoint(
      const Offset(21, 12),
      radius: const Radius.circular(radius),
      clockwise: true,
    )
    ..arcToPoint(
      const Offset(3, 12),
      radius: const Radius.circular(radius),
      clockwise: true,
    )
    ..lineTo(10, 17)
    ..lineTo(19, 7);

  static final PathMetric circleMetric = circlePath.computeMetrics().first;
  static final PathMetric combinedMetric = combinedPath.computeMetrics().first;

  /// 56.55 units (2 pi r) rounded in the design specification.
  static final double circleLength = circleMetric.length;

  /// 22.05 units rounded in the design specification.
  static final double checkLength = combinedMetric.length - circleLength;

  /// The check-only path spans x = 3..19 on the 24 grid, one unit left of the
  /// optical center (12). Nudge it right by one grid unit when it is drawn
  /// alone so the small inline check sits centered in its box.
  static const double checkOpticalShiftX = 1;
}

/// Sizes of the shared progress ring. The compact activity ring uses the
/// prototype's heavier 3-unit stroke in the 24 grid.
enum ProgressRingSize {
  compact(12, PircProgressRingGeometry.compactStrokeWidth),
  inline(16, PircProgressRingGeometry.strokeWidth),
  standard(24, PircProgressRingGeometry.strokeWidth);

  const ProgressRingSize(this.dimension, this.strokeWidth);

  /// Logical px in the 24 grid.
  final double dimension;

  /// Stroke width in grid units; the painter scales it with [dimension].
  final double strokeWidth;
}

/// The two states of the shared [ProgressRing].
enum ProgressRingStatus {
  /// A running loop: a 14-unit arc advances one lap per second.
  running,

  /// A confirmed success: finish the current lap, then close into a check.
  completed,
}

/// F §5.7 progress ring: a running 14-unit arc on a 24 grid that closes into
/// a check once a confirmed success is received.
///
/// Give each work and round its own widget identity (a key containing both
/// IDs) so two works and a retried round never share progress. With the same
/// identity, changing [status] from [ProgressRingStatus.running] to
/// [ProgressRingStatus.completed] waits for the current lap to finish and then
/// closes the arc over 650 ms. A ring first built completed, scrolled back to,
/// or under reduced motion draws the terminal check directly without replay.
/// The caller updates the result text and control state immediately; the
/// indicator never gates them.
class ProgressRing extends StatefulWidget {
  const ProgressRing({
    super.key,
    this.status = ProgressRingStatus.running,
    this.size = ProgressRingSize.standard,
    this.semanticLabel,
  });

  final ProgressRingStatus status;
  final ProgressRingSize size;

  /// Status text for screen readers, for example "Running" or "Completed".
  /// Pass null when nearby result text carries the state.
  final String? semanticLabel;

  @override
  State<ProgressRing> createState() => _ProgressRingState();
}

enum _RingPhase { running, waitingLap, closing, complete }

class _ProgressRingState extends State<ProgressRing>
    with TickerProviderStateMixin {
  late final AnimationController _lap = AnimationController(
    vsync: this,
    duration: PircMotion.ringLap,
  );
  late final AnimationController _finish = AnimationController(
    vsync: this,
    duration: PircMotion.ringDone,
  );

  var _phase = _RingPhase.running;
  var _initialized = false;
  late PircMotionPolicy _policy;
  var _tickerEnabled = true;

  @override
  void initState() {
    super.initState();
    _lap.addStatusListener(_onLapStatus);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final policy = PircMotionPolicy.of(context);
    final tickerEnabled = TickerMode.valuesOf(context).enabled;
    if (!_initialized) {
      _initialized = true;
      _policy = policy;
      _tickerEnabled = tickerEnabled;
      _startInitial();
      return;
    }
    final changed = policy != _policy || tickerEnabled != _tickerEnabled;
    _policy = policy;
    _tickerEnabled = tickerEnabled;
    if (changed) _sync();
  }

  @override
  void didUpdateWidget(covariant ProgressRing oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.status == widget.status) return;
    if (widget.status == ProgressRingStatus.completed) {
      if (oldWidget.status == ProgressRingStatus.running &&
          _policy.allowsLoops &&
          _tickerEnabled &&
          _phase == _RingPhase.running) {
        _beginWaitingLap();
      } else {
        _settleTerminal();
      }
    } else {
      _restartRunning();
    }
  }

  void _startInitial() {
    if (widget.status == ProgressRingStatus.completed) {
      _settleTerminal();
      return;
    }
    _phase = _RingPhase.running;
    if (_policy.allowsLoops && _tickerEnabled) {
      _lap.value = 0;
      _lap.repeat();
    }
  }

  void _settleTerminal() {
    _phase = _RingPhase.complete;
    _lap.stop();
    _finish.stop();
    _lap.value = 0;
    _finish.value = 0;
  }

  void _restartRunning() {
    _phase = _RingPhase.running;
    _lap.stop();
    _finish.stop();
    _finish.value = 0;
    _lap.value = 0;
    if (_policy.allowsLoops && _tickerEnabled) _lap.repeat();
  }

  /// Drive only the remaining fraction of the current lap to 1, once. This
  /// keeps the boundary exact even when one frame spans a whole lap, unlike
  /// watching the repeating controller for a wrap.
  void _beginWaitingLap() {
    _phase = _RingPhase.waitingLap;
    _lap.stop();
    if (_lap.value >= 1.0 - 1e-9) {
      _beginClosing();
    } else {
      _lap.forward();
    }
  }

  void _onLapStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed &&
        _phase == _RingPhase.waitingLap &&
        _tickerEnabled &&
        _policy.allowsLoops) {
      _beginClosing();
    }
  }

  void _beginClosing() {
    _lap.stop();
    _phase = _RingPhase.closing;
    _finish.forward(from: 0);
  }

  /// Reconciles controllers after the motion policy or TickerMode changes.
  void _sync() {
    if (widget.status == ProgressRingStatus.completed) {
      if (!_policy.allowsLoops || !_tickerEnabled) {
        // Hidden tabs and reduced motion go straight to the terminal check;
        // a later reveal never resumes waiting or replays a stale completion.
        if (_phase != _RingPhase.complete) _settleTerminal();
      }
      return;
    }
    if (!_policy.allowsLoops || !_tickerEnabled) {
      _lap.stop();
      _finish.stop();
      _finish.value = 0;
      _lap.value = 0;
      _phase = _RingPhase.running;
      return;
    }
    if (_phase != _RingPhase.running) {
      _restartRunning();
    } else if (!_lap.isAnimating) {
      _lap.value = 0;
      _lap.repeat();
    }
  }

  @override
  void dispose() {
    _lap.removeStatusListener(_onLapStatus);
    _lap.dispose();
    _finish.dispose();
    super.dispose();
  }

  PircProgressRingPainter _painterFor(
    PircMotionPolicy policy,
    Color accent,
    Color success,
  ) {
    final strokeWidth = widget.size.strokeWidth;
    if (widget.status == ProgressRingStatus.running) {
      if (!policy.allowsLoops) {
        return PircProgressRingPainter(
          start: 0,
          length: 0,
          color: accent,
          strokeWidth: strokeWidth,
          fullCircle: true,
        );
      }
      return PircProgressRingPainter(
        start: _lap.value * PircProgressRingGeometry.circleLength,
        length: PircProgressRingGeometry.arcLength,
        color: accent,
        strokeWidth: strokeWidth,
        circleOnly: true,
      );
    }

    if (_phase == _RingPhase.complete || !policy.allowsLoops) {
      return PircProgressRingPainter(
        start: PircProgressRingGeometry.circleLength,
        length: PircProgressRingGeometry.checkLength,
        color: success,
        strokeWidth: strokeWidth,
      );
    }
    if (_phase == _RingPhase.waitingLap || _phase == _RingPhase.running) {
      return PircProgressRingPainter(
        start: _lap.value * PircProgressRingGeometry.circleLength,
        length: PircProgressRingGeometry.arcLength,
        color: accent,
        strokeWidth: strokeWidth,
        circleOnly: true,
      );
    }

    final raw = _finish.value;
    final pathT = PircMotion.enterCurve.transform(raw);
    final colorT =
        (raw *
                PircMotion.ringDone.inMicroseconds /
                PircMotion.standard.inMicroseconds)
            .clamp(0.0, 1.0);
    final length =
        PircProgressRingGeometry.arcLength +
        (PircProgressRingGeometry.checkLength -
                PircProgressRingGeometry.arcLength) *
            pathT;
    return PircProgressRingPainter(
      start: pathT * PircProgressRingGeometry.circleLength,
      length: length,
      color: Color.lerp(accent, success, colorT)!,
      strokeWidth: strokeWidth,
    );
  }

  @override
  Widget build(BuildContext context) {
    final policy = PircMotionPolicy.of(context);
    final colors = PircColorTokens.of(context);
    final accent = colors['accent.default'];
    final success = colors['text.success'];
    final dimension = widget.size.dimension;
    return Semantics(
      label: widget.semanticLabel,
      child: RepaintBoundary(
        child: SizedBox.square(
          dimension: dimension,
          child: AnimatedBuilder(
            animation: Listenable.merge([_lap, _finish]),
            builder: (context, _) => CustomPaint(
              size: Size.square(dimension),
              painter: _painterFor(policy, accent, success),
            ),
          ),
        ),
      ),
    );
  }
}

/// Paints the [ProgressRing] from grid values; exposed so tests can read the
/// current arc and completion path.
class PircProgressRingPainter extends CustomPainter {
  const PircProgressRingPainter({
    required this.start,
    required this.length,
    required this.color,
    required this.strokeWidth,
    this.circleOnly = false,
    this.fullCircle = false,
  });

  /// Path distance along the circle (in 24-grid units) where the drawn path
  /// starts. During completion it moves from 0 to the full circle length.
  final double start;

  /// Drawn path length in 24-grid units.
  final double length;

  final Color color;

  /// Stroke width in 24-grid units.
  final double strokeWidth;

  /// Keeps the running arc on the circle so it wraps across the seam and
  /// never extends onto the check.
  final bool circleOnly;

  /// Reduced motion and motion off draw the complete static circle.
  final bool fullCircle;

  /// Whether the settled check is being drawn without the ring.
  bool get drawsCheckOnly =>
      !circleOnly &&
      !fullCircle &&
      (start - PircProgressRingGeometry.circleLength).abs() <= 0.01 &&
      (length - PircProgressRingGeometry.checkLength).abs() <= 0.01;

  /// Optical alignment nudge for the glyph, in 24-grid units.
  Offset get opticalOffset => drawsCheckOnly
      ? const Offset(PircProgressRingGeometry.checkOpticalShiftX, 0)
      : Offset.zero;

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

    if (fullCircle) {
      canvas.drawPath(PircProgressRingGeometry.circlePath, paint);
    } else if (circleOnly) {
      final arc = Path()
        ..addArc(
          Rect.fromLTWH(
            PircProgressRingGeometry.center - PircProgressRingGeometry.radius,
            PircProgressRingGeometry.center - PircProgressRingGeometry.radius,
            PircProgressRingGeometry.radius * 2,
            PircProgressRingGeometry.radius * 2,
          ),
          math.pi + start / PircProgressRingGeometry.radius,
          length / PircProgressRingGeometry.radius,
        );
      canvas.drawPath(arc, paint);
    } else {
      final metric = PircProgressRingGeometry.combinedMetric;
      final end = math.min(start + length, metric.length);
      final optical = opticalOffset;
      if (optical != Offset.zero) canvas.translate(optical.dx, optical.dy);
      if (end > start) canvas.drawPath(metric.extractPath(start, end), paint);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant PircProgressRingPainter oldDelegate) =>
      oldDelegate.start != start ||
      oldDelegate.length != length ||
      oldDelegate.color != color ||
      oldDelegate.strokeWidth != strokeWidth ||
      oldDelegate.circleOnly != circleOnly ||
      oldDelegate.fullCircle != fullCircle;
}
