import 'package:flutter/material.dart';
import 'package:pirc_ui/pirc_ui.dart';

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
