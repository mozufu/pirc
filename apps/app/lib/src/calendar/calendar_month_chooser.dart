import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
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

/// Year and month chooser body: quick year arrows, a month grid with the
/// current selection filled (no check marks), and Cancel.
class CalendarMonthChooser extends StatefulWidget {
  const CalendarMonthChooser({super.key, required this.initial});

  final DateTime initial;

  @override
  State<CalendarMonthChooser> createState() => _CalendarMonthChooserState();
}

class _CalendarMonthChooserState extends State<CalendarMonthChooser> {
  static const _yearJump = 10;

  late int _year;
  late int _month;

  @override
  void initState() {
    super.initState();
    _year = widget.initial.year;
    _month = widget.initial.month;
  }

  void _shiftYear(int delta) => setState(() => _year += delta);

  void _pick(int month) => Navigator.of(context).pop(DateTime(_year, month));

  void _cancel() => Navigator.of(context).pop();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final text = Theme.of(context).textTheme;
    final policy = PircMotionPolicy.of(context);
    final locale = Localizations.localeOf(context).toLanguageTag();

    Widget yearTransition(Widget child, Animation<double> animation) {
      if (policy.isOff) return child;
      final fade = FadeTransition(opacity: animation, child: child);
      if (!policy.moves) return fade;
      return FadeTransition(
        opacity: animation,
        child: SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0, -0.15),
            end: Offset.zero,
          ).animate(animation),
          child: child,
        ),
      );
    }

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
          DecoratedBox(
            decoration: BoxDecoration(
              color: colors['surface.subtle'],
              borderRadius: BorderRadius.circular(PircRadius.lg),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: PircSpacing.stackXs,
              ),
              child: Row(
                children: [
                  IconButton(
                    key: const ValueKey('calendar-year-jump-prev'),
                    tooltip: l10n.calendarPreviousYears,
                    icon: const Icon(
                      LucideIcons.chevronsLeft,
                      size: PircSize.iconRow,
                    ),
                    onPressed: () => _shiftYear(-_yearJump),
                  ),
                  IconButton(
                    key: const ValueKey('calendar-year-prev'),
                    tooltip: l10n.calendarPreviousYear,
                    icon: const Icon(
                      LucideIcons.chevronLeft,
                      size: PircSize.iconRow,
                    ),
                    onPressed: () => _shiftYear(-1),
                  ),
                  Expanded(
                    child: SizedBox(
                      key: const ValueKey('calendar-chooser-year'),
                      child: Center(
                        child: AnimatedSwitcher(
                          duration: policy.transition(PircMotion.standard),
                          switchInCurve: policy.transitionCurve(
                            PircMotion.ease,
                          ),
                          switchOutCurve: policy.transitionCurve(
                            PircMotion.ease,
                          ),
                          transitionBuilder: yearTransition,
                          child: Text(
                            '$_year',
                            key: ValueKey<int>(_year),
                            style: text.titleMedium,
                          ),
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    key: const ValueKey('calendar-year-next'),
                    tooltip: l10n.calendarNextYear,
                    icon: const Icon(
                      LucideIcons.chevronRight,
                      size: PircSize.iconRow,
                    ),
                    onPressed: () => _shiftYear(1),
                  ),
                  IconButton(
                    key: const ValueKey('calendar-year-jump-next'),
                    tooltip: l10n.calendarNextYears,
                    icon: const Icon(
                      LucideIcons.chevronsRight,
                      size: PircSize.iconRow,
                    ),
                    onPressed: () => _shiftYear(_yearJump),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: PircSpacing.stackMd),
          LayoutBuilder(
            builder: (context, constraints) {
              final spacing = PircSpacing.stackSm;
              final cellWidth = (constraints.maxWidth - spacing * 2) / 3;
              return Wrap(
                key: const ValueKey('calendar-month-grid'),
                spacing: spacing,
                runSpacing: spacing,
                children: [
                  for (var month = 1; month <= 12; month++)
                    SizedBox(
                      width: cellWidth,
                      child: _MonthCell(
                        key: ValueKey(
                          'calendar-month-$_year-${month.toString().padLeft(2, '0')}',
                        ),
                        label: DateFormat.MMM(
                          locale,
                        ).format(DateTime(_year, month)),
                        semanticLabel: DateFormat.yMMMM(
                          locale,
                        ).format(DateTime(_year, month)),
                        selected:
                            _year == widget.initial.year && month == _month,
                        onTap: () => _pick(month),
                      ),
                    ),
                ],
              );
            },
          ),
          const SizedBox(height: PircSpacing.stackLg),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton(
              key: const ValueKey('calendar-cancel'),
              onPressed: _cancel,
              child: Text(l10n.cancel),
            ),
          ),
        ],
      ),
    );
  }
}

class _MonthCell extends StatefulWidget {
  const _MonthCell({
    super.key,
    required this.label,
    required this.semanticLabel,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final String semanticLabel;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_MonthCell> createState() => _MonthCellState();
}

class _MonthCellState extends State<_MonthCell> {
  bool _hover = false;
  bool _focus = false;
  bool _pressed = false;

  void _activate() => widget.onTap();

  void _setPressed(bool value) {
    if (_pressed == value || !mounted) return;
    setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final text = Theme.of(context).textTheme;
    final policy = PircMotionPolicy.of(context);
    final selected = widget.selected;
    final background = selected
        ? colors['action.primary']
        : _pressed
        ? colors['fill.hoverStrong']
        : _hover
        ? colors['fill.hover']
        : colors['surface.subtle'];
    final foreground = selected
        ? colors['action.onPrimary']
        : colors['text.primary'];
    return FocusableActionDetector(
      enabled: true,
      mouseCursor: SystemMouseCursors.click,
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.numpadEnter): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
      },
      actions: {
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            _activate();
            return null;
          },
        ),
      },
      onShowHoverHighlight: (value) {
        if (_hover != value) setState(() => _hover = value);
      },
      onShowFocusHighlight: (value) {
        if (_focus != value) setState(() => _focus = value);
      },
      child: Semantics(
        button: true,
        enabled: true,
        selected: selected,
        label: widget.semanticLabel,
        onTap: _activate,
        excludeSemantics: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _activate,
          onTapDown: (_) => _setPressed(true),
          onTapUp: (_) => _setPressed(false),
          onTapCancel: () => _setPressed(false),
          child: AnimatedContainer(
            duration: policy.fadeDuration,
            curve: policy.fadeCurve,
            constraints: const BoxConstraints(
              minHeight: PircSize.touchTargetPreferred,
            ),
            padding: const EdgeInsets.symmetric(
              horizontal: PircSpacing.stackSm,
              vertical: PircSpacing.stackMd,
            ),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: background,
              borderRadius: BorderRadius.circular(PircRadius.md),
              border: Border.all(
                color: _focus ? colors['accent.default'] : Colors.transparent,
                width: PircSize.strokeFocus,
              ),
            ),
            child: Text(
              widget.label,
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.ellipsis,
              style: text.bodyMedium?.copyWith(
                color: foreground,
                fontWeight: selected ? FontWeight.w600 : null,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
