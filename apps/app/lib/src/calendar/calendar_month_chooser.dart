import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';

/// Opens the pirc month chooser sheet and returns the picked month as a date
/// on the first day, or null when cancelled.
Future<DateTime?> showCalendarMonthChooser(
  BuildContext context, {
  required DateTime initial,
}) {
  final l10n = AppLocalizations.of(context);
  return showPircSheet<DateTime>(
    context,
    title: l10n.calendarChooseMonth,
    semanticLabel: l10n.calendarChooseMonth,
    builder: (sheetContext) => CalendarMonthChooser(initial: initial),
  );
}

/// Year and month scroll wheels on a shared centered band. The month wheel
/// loops from December to January and January to December without changing the
/// year; nothing is applied until Done is pressed.
class CalendarMonthChooser extends StatefulWidget {
  const CalendarMonthChooser({super.key, required this.initial});

  final DateTime initial;

  @override
  State<CalendarMonthChooser> createState() => _CalendarMonthChooserState();
}

class _CalendarMonthChooserState extends State<CalendarMonthChooser> {
  static const _minYear = 1;
  static const _maxYear = 9999;
  static const _yearJump = 10;
  static const _monthJump = 3;

  late final int _firstYear;
  late final int _yearCount;
  late int _year;
  late int _month;
  late final FixedExtentScrollController _yearController;
  late final FixedExtentScrollController _monthController;

  @override
  void initState() {
    super.initState();
    _year = widget.initial.year;
    _month = widget.initial.month;
    _firstYear = math.min(_minYear, _year);
    final lastYear = math.max(_maxYear, _year);
    _yearCount = lastYear - _firstYear + 1;
    _yearController = FixedExtentScrollController(
      initialItem: _year - _firstYear,
    );
    _monthController = FixedExtentScrollController(initialItem: _month - 1);
  }

  @override
  void dispose() {
    _yearController.dispose();
    _monthController.dispose();
    super.dispose();
  }

  void _onYearChanged(int index) {
    final year = _firstYear + index;
    if (year == _year) return;
    setState(() => _year = year);
  }

  void _onMonthChanged(int index) {
    final month = index + 1;
    if (month == _month) return;
    setState(() => _month = month);
  }

  void _moveYear(int delta) {
    if (!_yearController.hasClients) return;
    final current = _yearController.selectedItem;
    final target = (current + delta).clamp(0, _yearCount - 1);
    _moveWheel(_yearController, target);
  }

  void _moveMonth(int delta) {
    if (!_monthController.hasClients) return;
    _moveWheel(_monthController, _monthController.selectedItem + delta);
  }

  void _moveWheel(FixedExtentScrollController controller, int target) {
    if (!controller.hasClients || target == controller.selectedItem) return;
    final policy = PircMotionPolicy.of(context);
    final duration = policy.snap(PircMotion.fast);
    if (duration == Duration.zero) {
      controller.jumpToItem(target);
    } else {
      controller.animateToItem(
        target,
        duration: duration,
        curve: policy.snapCurve(PircMotion.ease),
      );
    }
  }

  void _confirm() => Navigator.of(context).pop(DateTime(_year, _month));

  void _cancel() => Navigator.of(context).pop();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final text = Theme.of(context).textTheme;
    final locale = Localizations.localeOf(context).toLanguageTag();
    final shortMonth = DateFormat.MMM(locale);
    final longMonth = DateFormat.MMMM(locale);
    String monthLabel(int month, {bool full = false}) =>
        (full ? longMonth : shortMonth).format(DateTime(2000, month));

    const maxWheelTextScale = 1.5;
    final wheelScaler = MediaQuery.textScalerOf(
      context,
    ).clamp(maxScaleFactor: maxWheelTextScale);
    final itemExtent = math.max(
      52.0,
      wheelScaler.scale(20) * 1.4 + PircSpacing.stackLg,
    );
    final wheelHeight = itemExtent * 5;
    final lastYear = _firstYear + _yearCount - 1;
    final canStepYearBack = _year > _firstYear;
    final canStepYearForward = _year < lastYear;
    final previousMonth = _month == 1 ? 12 : _month - 1;
    final nextMonth = _month == 12 ? 1 : _month + 1;

    return Padding(
      key: const ValueKey('calendar-month-chooser'),
      padding: const EdgeInsets.fromLTRB(
        PircSpacing.gutterPhone,
        0,
        PircSpacing.gutterPhone,
        PircSpacing.stackXl,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: PircSpacing.stackSm),
          MediaQuery.withClampedTextScaling(
            maxScaleFactor: maxWheelTextScale,
            child: SizedBox(
              height: wheelHeight,
              child: Stack(
                children: [
                  Positioned(
                    left: 0,
                    right: 0,
                    top: (wheelHeight - itemExtent) / 2,
                    height: itemExtent,
                    child: DecoratedBox(
                      key: const ValueKey('calendar-chooser-band'),
                      decoration: BoxDecoration(
                        color: colors['surface.subtle'],
                        borderRadius: BorderRadius.circular(PircRadius.lg),
                      ),
                    ),
                  ),
                  Positioned.fill(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          flex: 2,
                          child: _WheelColumn(
                            key: const ValueKey('calendar-chooser-year-wheel'),
                            focusRingKey: const ValueKey(
                              'calendar-chooser-year-focus',
                            ),
                            controller: _yearController,
                            itemExtent: itemExtent,
                            height: wheelHeight,
                            physics: const FixedExtentScrollPhysics(),
                            childDelegate: ListWheelChildBuilderDelegate(
                              childCount: _yearCount,
                              builder: (context, index) {
                                final year = _firstYear + index;
                                final selected = year == _year;
                                return _WheelItem(
                                  label: '$year',
                                  selected: selected,
                                  labelStyle: selected
                                      ? text.titleLarge
                                      : text.bodyLarge,
                                  color: selected
                                      ? colors['text.primary']
                                      : colors['text.secondary'],
                                );
                              },
                            ),
                            onSelectedItemChanged: _onYearChanged,
                            onStep: _moveYear,
                            pageStep: _yearJump,
                            semanticLabel: l10n.calendarYearLabel,
                            semanticValue: '$_year',
                            increasedValue: canStepYearForward
                                ? '${_year + 1}'
                                : null,
                            decreasedValue: canStepYearBack
                                ? '${_year - 1}'
                                : null,
                            onIncrease: canStepYearForward
                                ? () => _moveYear(1)
                                : null,
                            onDecrease: canStepYearBack
                                ? () => _moveYear(-1)
                                : null,
                          ),
                        ),
                        const SizedBox(width: PircSpacing.stackSm),
                        Expanded(
                          flex: 3,
                          child: _WheelColumn(
                            key: const ValueKey('calendar-chooser-month-wheel'),
                            focusRingKey: const ValueKey(
                              'calendar-chooser-month-focus',
                            ),
                            controller: _monthController,
                            itemExtent: itemExtent,
                            height: wheelHeight,
                            physics: const FixedExtentScrollPhysics(),
                            childDelegate: ListWheelChildLoopingListDelegate(
                              children: [
                                for (var month = 1; month <= 12; month++)
                                  _WheelItem(
                                    label: monthLabel(month),
                                    selected: month == _month,
                                    labelStyle: month == _month
                                        ? text.titleLarge
                                        : text.bodyLarge,
                                    color: month == _month
                                        ? colors['text.primary']
                                        : colors['text.secondary'],
                                  ),
                              ],
                            ),
                            onSelectedItemChanged: _onMonthChanged,
                            onStep: _moveMonth,
                            pageStep: _monthJump,
                            semanticLabel: l10n.calendarMonthLabel,
                            semanticValue: monthLabel(_month, full: true),
                            increasedValue: monthLabel(nextMonth, full: true),
                            decreasedValue: monthLabel(
                              previousMonth,
                              full: true,
                            ),
                            onIncrease: () => _moveMonth(1),
                            onDecrease: () => _moveMonth(-1),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: PircSpacing.stackLg),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  key: const ValueKey('calendar-cancel'),
                  onPressed: _cancel,
                  child: Text(l10n.cancel),
                ),
              ),
              const SizedBox(width: PircSpacing.stackSm),
              Expanded(
                child: FilledButton(
                  key: const ValueKey('calendar-confirm'),
                  onPressed: _confirm,
                  child: Text(l10n.done),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _WheelColumn extends StatefulWidget {
  const _WheelColumn({
    super.key,
    required this.focusRingKey,
    required this.controller,
    required this.itemExtent,
    required this.height,
    required this.physics,
    required this.childDelegate,
    required this.onSelectedItemChanged,
    required this.onStep,
    required this.pageStep,
    required this.semanticLabel,
    required this.semanticValue,
    required this.increasedValue,
    required this.decreasedValue,
    required this.onIncrease,
    required this.onDecrease,
  });

  final Key focusRingKey;
  final FixedExtentScrollController controller;
  final double itemExtent;
  final double height;
  final ScrollPhysics physics;
  final ListWheelChildDelegate childDelegate;
  final ValueChanged<int> onSelectedItemChanged;
  final ValueChanged<int> onStep;
  final int pageStep;
  final String semanticLabel;
  final String semanticValue;
  final String? increasedValue;
  final String? decreasedValue;
  final VoidCallback? onIncrease;
  final VoidCallback? onDecrease;

  @override
  State<_WheelColumn> createState() => _WheelColumnState();
}

class _WheelColumnState extends State<_WheelColumn> {
  final FocusNode _focusNode = FocusNode(debugLabel: 'calendar-wheel');
  bool _focused = false;

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowUp ||
        key == LogicalKeyboardKey.arrowLeft) {
      widget.onStep(-1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown ||
        key == LogicalKeyboardKey.arrowRight) {
      widget.onStep(1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.pageUp) {
      widget.onStep(-widget.pageStep);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.pageDown) {
      widget.onStep(widget.pageStep);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final policy = PircMotionPolicy.of(context);
    return Semantics(
      container: true,
      slider: true,
      focusable: true,
      focused: _focused,
      label: widget.semanticLabel,
      value: widget.semanticValue,
      increasedValue: widget.increasedValue,
      decreasedValue: widget.decreasedValue,
      onIncrease: widget.onIncrease,
      onDecrease: widget.onDecrease,
      excludeSemantics: true,
      child: Focus(
        focusNode: _focusNode,
        onFocusChange: (value) {
          if (!mounted || value == _focused) return;
          setState(() => _focused = value);
        },
        onKeyEvent: _handleKey,
        child: Listener(
          onPointerDown: (_) => _focusNode.requestFocus(),
          onPointerSignal: (_) => _focusNode.requestFocus(),
          child: Stack(
            children: [
              Positioned.fill(
                child: ListWheelScrollView.useDelegate(
                  controller: widget.controller,
                  physics: widget.physics,
                  itemExtent: widget.itemExtent,
                  diameterRatio: 1.8,
                  perspective: 0.003,
                  squeeze: 1,
                  useMagnifier: true,
                  magnification: 1.04,
                  overAndUnderCenterOpacity: 0.65,
                  onSelectedItemChanged: widget.onSelectedItemChanged,
                  childDelegate: widget.childDelegate,
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                top: (widget.height - widget.itemExtent) / 2,
                height: widget.itemExtent,
                child: IgnorePointer(
                  child: AnimatedContainer(
                    key: widget.focusRingKey,
                    duration: policy.fadeDuration,
                    curve: policy.fadeCurve,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(PircRadius.lg),
                      border: Border.all(
                        color: _focused
                            ? colors['accent.default']
                            : Colors.transparent,
                        width: PircSize.strokeFocus,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _WheelItem extends StatelessWidget {
  const _WheelItem({
    required this.label,
    required this.selected,
    required this.labelStyle,
    required this.color,
  });

  final String label;
  final bool selected;
  final TextStyle? labelStyle;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: PircSpacing.stackSm),
        child: Text(
          label,
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: labelStyle?.copyWith(
            color: color,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
          ),
        ),
      ),
    );
  }
}
