import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../format.dart';
import 'calendar_data.dart';

/// The weeks of the month view. A drag up or down moves them without end and
/// they come to rest on whole weeks.
class CalendarWeeks extends StatefulWidget {
  const CalendarWeeks({
    super.key,
    required this.top,
    required this.rowHeight,
    required this.movable,
    required this.onMoving,
    required this.onRest,
    required this.week,
  });

  /// The first day shown.
  final DateTime top;
  final double rowHeight;

  /// Off where the grid would leave no room to drag the page itself.
  final bool movable;

  /// The month that most days belong to, whenever it changes on the way.
  final ValueChanged<DateTime> onMoving;

  /// The first day shown once the weeks stand still.
  final ValueChanged<DateTime> onRest;

  /// Builds the week that starts on `first`, in the grid of `month`.
  final Widget Function(DateTime first, DateTime month) week;

  @override
  State<CalendarWeeks> createState() => _CalendarWeeksState();
}

/// A Sunday before any calendar entry; weeks are counted from here.
final _firstWeek = DateTime(1900, 1, 7);

int _weekIndex(DateTime day) =>
    DateTime.utc(day.year, day.month, day.day)
        .difference(
          DateTime.utc(_firstWeek.year, _firstWeek.month, _firstWeek.day),
        )
        .inDays ~/
    7;

class _CalendarWeeksState extends State<CalendarWeeks> {
  late final ScrollController _scroll = ScrollController(
    initialScrollOffset: _row * widget.rowHeight,
  );
  late int _row = _weekIndex(widget.top);
  late DateTime _month = monthOfWeeks(widget.top);

  /// The first day of week [row], on the weekday the grid starts with.
  DateTime _day(int row) =>
      addDays(widget.top, (row - _weekIndex(widget.top)) * 7);

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_moved);
  }

  @override
  void didUpdateWidget(CalendarWeeks oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.rowHeight != widget.rowHeight && _scroll.hasClients) {
      _scroll.position.correctPixels(_row * widget.rowHeight);
    }
    final row = _weekIndex(widget.top);
    if (oldWidget.top != widget.top && row != _row) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _goTo(row));
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _goTo(int row) {
    if (!mounted || !_scroll.hasClients) return;
    final policy = PircMotionPolicy.of(context);
    final offset = row * widget.rowHeight;
    // Further than the grid is high there is nothing to follow with the eye.
    if (!policy.moves || (row - _row).abs() > monthWeeks) {
      _scroll.jumpTo(offset);
    } else {
      _scroll.animateTo(
        offset,
        duration: policy.transition(PircMotion.standard),
        curve: policy.transitionCurve(PircMotion.ease),
      );
    }
  }

  void _moved() {
    final row = (_scroll.offset / widget.rowHeight).round();
    if (row == _row) return;
    _row = row;
    final month = monthOfWeeks(_day(row));
    if (month == _month) return;
    setState(() => _month = month);
    widget.onMoving(month);
  }

  bool _ended(ScrollEndNotification _) {
    final off = _scroll.offset - _row * widget.rowHeight;
    if (off.abs() > 0.5) {
      // A mouse wheel stops anywhere.
      final row = _row;
      WidgetsBinding.instance.addPostFrameCallback((_) => _goTo(row));
    } else {
      widget.onRest(_day(_row));
    }
    return true;
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    height: monthWeeks * widget.rowHeight,
    child: NotificationListener<ScrollEndNotification>(
      onNotification: _ended,
      child: ScrollConfiguration(
        behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
        child: ListView.builder(
          key: const ValueKey('calendar-weeks'),
          controller: _scroll,
          padding: EdgeInsets.zero,
          itemExtent: widget.rowHeight,
          physics: widget.movable
              ? _WeekPhysics(widget.rowHeight)
              : const NeverScrollableScrollPhysics(),
          itemBuilder: (context, row) => widget.week(_day(row), _month),
        ),
      ),
    ),
  );
}

/// Scrolling that ends on a whole row.
class _WeekPhysics extends ScrollPhysics {
  const _WeekPhysics(this.rowHeight, {super.parent});

  final double rowHeight;

  @override
  _WeekPhysics applyTo(ScrollPhysics? ancestor) =>
      _WeekPhysics(rowHeight, parent: buildParent(ancestor));

  @override
  Simulation? createBallisticSimulation(
    ScrollMetrics position,
    double velocity,
  ) {
    final free = super.createBallisticSimulation(position, velocity);
    final end = free?.x(double.infinity) ?? position.pixels;
    final target = math.max(0.0, (end / rowHeight).round() * rowHeight);
    final tolerance = toleranceFor(position);
    if ((target - position.pixels).abs() < tolerance.distance) return null;
    return ScrollSpringSimulation(
      spring,
      position.pixels,
      target,
      velocity,
      tolerance: tolerance,
    );
  }

  @override
  bool get allowImplicitScrolling => false;
}
