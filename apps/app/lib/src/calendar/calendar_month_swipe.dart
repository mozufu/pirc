import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:pirc_ui/pirc_ui.dart';

/// Detects left and right month swipes inside the calendar content, leaving
/// the left and right edge bands to the drawer and system back gestures.
class CalendarMonthSwipe extends StatefulWidget {
  const CalendarMonthSwipe({
    super.key,
    required this.enabled,
    required this.onSwipe,
    required this.child,
  });

  final bool enabled;

  /// Called with +1 for the next month (a left swipe) and -1 for the previous
  /// month (a right swipe).
  final ValueChanged<int> onSwipe;
  final Widget child;

  @override
  State<CalendarMonthSwipe> createState() => _CalendarMonthSwipeState();
}

class _CalendarMonthSwipeState extends State<CalendarMonthSwipe> {
  double _leftGuard = 0;
  double _rightGuard = double.infinity;
  double _dx = 0;

  bool _acceptPointer(PointerDownEvent event) {
    if (!widget.enabled) return false;
    final x = event.localPosition.dx;
    return x >= _leftGuard && x <= _rightGuard;
  }

  void _onStart(DragStartDetails details) => _dx = 0;

  void _onUpdate(DragUpdateDetails details) => _dx += details.primaryDelta ?? 0;

  void _onEnd(DragEndDetails details) {
    if (!widget.enabled) {
      _dx = 0;
      return;
    }
    final velocity = details.primaryVelocity ?? 0;
    final distance = _dx;
    _dx = 0;
    final int delta;
    if (velocity.abs() >= PircThresholds.gestureFling) {
      delta = velocity < 0 ? 1 : -1;
    } else if (distance.abs() >= PircSize.touchTargetPreferred) {
      delta = distance < 0 ? 1 : -1;
    } else {
      return;
    }
    widget.onSwipe(delta);
  }

  void _onCancel() => _dx = 0;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final edge = PircThresholds.gestureEdge;
        _leftGuard = edge;
        _rightGuard = constraints.maxWidth - edge;
        return RawGestureDetector(
          behavior: HitTestBehavior.opaque,
          gestures: <Type, GestureRecognizerFactory>{
            _CalendarMonthDragGestureRecognizer:
                GestureRecognizerFactoryWithHandlers<
                  _CalendarMonthDragGestureRecognizer
                >(() => _CalendarMonthDragGestureRecognizer(debugOwner: this), (
                  recognizer,
                ) {
                  recognizer
                    ..acceptPointer = _acceptPointer
                    ..dragStartBehavior = DragStartBehavior.start
                    ..onStart = _onStart
                    ..onUpdate = _onUpdate
                    ..onEnd = _onEnd
                    ..onCancel = _onCancel;
                }),
          },
          child: widget.child,
        );
      },
    );
  }
}

class _CalendarMonthDragGestureRecognizer
    extends HorizontalDragGestureRecognizer {
  _CalendarMonthDragGestureRecognizer({super.debugOwner});

  bool Function(PointerDownEvent event) acceptPointer = (_) => true;

  @override
  bool isPointerAllowed(PointerEvent event) {
    if (event is PointerDownEvent) {
      if (!acceptPointer(event)) return false;
    }
    return super.isPointerAllowed(event);
  }

  /// Trackpad pan/zoom stays with the content under the pointer.
  @override
  bool isPointerPanZoomAllowed(PointerPanZoomStartEvent event) => false;
}

/// Fades and slides the calendar body when the shown month changes, following
/// [PircMotionPolicy]: slide + fade when full, a linear fade only when
/// reduced, and no transition when off.
class CalendarMonthPage extends StatefulWidget {
  const CalendarMonthPage({
    super.key,
    required this.month,
    required this.child,
  });

  final DateTime month;
  final Widget child;

  @override
  State<CalendarMonthPage> createState() => _CalendarMonthPageState();
}

class _CalendarMonthPageState extends State<CalendarMonthPage> {
  int _direction = 1;

  @override
  void didUpdateWidget(CalendarMonthPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldIndex = oldWidget.month.year * 12 + oldWidget.month.month;
    final newIndex = widget.month.year * 12 + widget.month.month;
    if (newIndex != oldIndex) {
      _direction = newIndex > oldIndex ? 1 : -1;
    }
  }

  @override
  Widget build(BuildContext context) {
    final policy = PircMotionPolicy.of(context);
    if (policy.isOff) return widget.child;
    final month = widget.month;
    final direction = _direction;
    return TweenAnimationBuilder<double>(
      key: ValueKey<String>('calendar-month-anim-${month.year}-${month.month}'),
      tween: Tween<double>(begin: 0, end: 1),
      duration: policy.transition(PircMotion.standard),
      curve: policy.transitionCurve(PircMotion.ease),
      builder: (context, progress, child) {
        final fade = Opacity(
          key: const ValueKey('calendar-month-fade'),
          opacity: progress.clamp(0.0, 1.0),
          child: policy.moves
              ? Transform.translate(
                  key: const ValueKey('calendar-month-slide'),
                  offset: Offset(
                    direction * (1 - progress) * PircSpacing.stackXl,
                    0,
                  ),
                  child: child,
                )
              : child,
        );
        return fade;
      },
      child: widget.child,
    );
  }
}
