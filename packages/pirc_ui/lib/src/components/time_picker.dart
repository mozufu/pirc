import 'dart:math' as math;
import 'dart:ui' show SemanticsHitTestBehavior;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../motion.dart';
import '../theme.dart';
import '../tokens.g.dart';
import 'buttons.dart';

/// Opens a pirc-styled time picker dialog and resolves to the chosen time, or
/// `null` when it is cancelled, dismissed or closed with Back / Escape.
///
/// The dialog has a clock dial and a text entry mode, switchable unless
/// [initialEntryMode] is [TimePickerEntryMode.dialOnly] or
/// [TimePickerEntryMode.inputOnly]. Labels come from the surrounding
/// [MaterialLocalizations] unless overridden; 12/24-hour display follows
/// [alwaysUse24HourFormat] and then the ambient
/// [MediaQueryData.alwaysUse24HourFormat].
Future<TimeOfDay?> showPircTimePicker({
  required BuildContext context,
  required TimeOfDay initialTime,
  TimePickerEntryMode initialEntryMode = TimePickerEntryMode.dial,
  bool? alwaysUse24HourFormat,
  bool barrierDismissible = true,
  String? cancelText,
  String? confirmText,
  String? helpText,
  String? errorInvalidText,
  String? hourLabelText,
  String? minuteLabelText,
  ValueChanged<TimePickerEntryMode>? onEntryModeChanged,
  RouteSettings? routeSettings,
}) {
  final policy = PircMotionPolicy.of(context);
  final colors = PircColorTokens.of(context);
  final navigator = Navigator.of(context, rootNavigator: true);
  final captured = InheritedTheme.capture(from: context, to: navigator.context);
  final localizations = MaterialLocalizations.of(context);
  final route = _PircTimePickerRoute(
    motion: policy,
    barrierColor: colors['scrim'],
    barrierDismissible: barrierDismissible,
    barrierLabel: localizations.modalBarrierDismissLabel,
    settings: routeSettings,
    pageBuilder: (routeContext, animation, secondaryAnimation) {
      final Widget dialog = PircTimePickerDialog(
        initialTime: initialTime,
        initialEntryMode: initialEntryMode,
        alwaysUse24HourFormat: alwaysUse24HourFormat,
        cancelText: cancelText,
        confirmText: confirmText,
        helpText: helpText,
        errorInvalidText: errorInvalidText,
        hourLabelText: hourLabelText,
        minuteLabelText: minuteLabelText,
        onEntryModeChanged: onEntryModeChanged,
      );
      return SafeArea(
        child: Semantics(
          hitTestBehavior: SemanticsHitTestBehavior.opaque,
          child: captured.wrap(dialog),
        ),
      );
    },
  );
  return navigator.push(route);
}

/// The pirc-styled time picker body. Prefer [showPircTimePicker] to open it
/// as a dialog; the widget is public so tests and galleries can show its
/// states directly.
class PircTimePickerDialog extends StatefulWidget {
  const PircTimePickerDialog({
    super.key,
    required this.initialTime,
    this.initialEntryMode = TimePickerEntryMode.dial,
    this.alwaysUse24HourFormat,
    this.cancelText,
    this.confirmText,
    this.helpText,
    this.errorInvalidText,
    this.hourLabelText,
    this.minuteLabelText,
    this.onEntryModeChanged,
  });

  final TimeOfDay initialTime;
  final TimePickerEntryMode initialEntryMode;

  /// Overrides the ambient [MediaQueryData.alwaysUse24HourFormat]. When null
  /// the system/app time format is used.
  final bool? alwaysUse24HourFormat;
  final String? cancelText;
  final String? confirmText;
  final String? helpText;
  final String? errorInvalidText;
  final String? hourLabelText;
  final String? minuteLabelText;
  final ValueChanged<TimePickerEntryMode>? onEntryModeChanged;

  @override
  State<PircTimePickerDialog> createState() => _PircTimePickerDialogState();
}

class _PircTimePickerDialogState extends State<PircTimePickerDialog> {
  static const _dialDimension = 240.0;

  late TimeOfDay _selected;
  late TimePickerEntryMode _entryMode;
  late final TextEditingController _hourController;
  late final TextEditingController _minuteController;
  final _hourFieldFocus = FocusNode(debugLabel: 'pirc-time-hour');
  final _minuteFieldFocus = FocusNode(debugLabel: 'pirc-time-minute');
  final _dialHourFocus = FocusNode(debugLabel: 'pirc-dial-hour');
  final _dialMinuteFocus = FocusNode(debugLabel: 'pirc-dial-minute');
  final _dialFocus = FocusNode(debugLabel: 'pirc-time-dial');
  final _modeFocus = FocusNode(debugLabel: 'pirc-time-mode');
  bool _selectingHour = true;
  bool _hourError = false;
  bool _minuteError = false;
  bool _closed = false;
  bool? _lastUse24;

  bool get _isInput =>
      _entryMode == TimePickerEntryMode.input ||
      _entryMode == TimePickerEntryMode.inputOnly;

  bool get _canToggle =>
      _entryMode == TimePickerEntryMode.dial ||
      _entryMode == TimePickerEntryMode.input;

  bool _use24(BuildContext context) =>
      widget.alwaysUse24HourFormat ??
      MediaQuery.alwaysUse24HourFormatOf(context);

  static String _formatHour(TimeOfDay time, bool use24) => use24
      ? time.hour.toString().padLeft(2, '0')
      : time.hourOfPeriod.toString();

  static String _formatMinute(TimeOfDay time) =>
      time.minute.toString().padLeft(2, '0');

  @override
  void initState() {
    super.initState();
    _selected = widget.initialTime;
    _entryMode = switch (widget.initialEntryMode) {
      TimePickerEntryMode.dialOnly => TimePickerEntryMode.dialOnly,
      TimePickerEntryMode.inputOnly => TimePickerEntryMode.inputOnly,
      TimePickerEntryMode.input => TimePickerEntryMode.input,
      TimePickerEntryMode.dial => TimePickerEntryMode.dial,
    };
    final use24 = widget.alwaysUse24HourFormat ?? false;
    _hourController = TextEditingController(
      text: _formatHour(_selected, use24),
    );
    _minuteController = TextEditingController(text: _formatMinute(_selected));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      (_isInput ? _hourFieldFocus : _dialHourFocus).requestFocus();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final use24 = _use24(context);
    if (_lastUse24 != use24) {
      _lastUse24 = use24;
      if (!_isInput) _syncControllers(use24);
    }
  }

  @override
  void dispose() {
    _hourController.dispose();
    _minuteController.dispose();
    _hourFieldFocus.dispose();
    _minuteFieldFocus.dispose();
    _dialHourFocus.dispose();
    _dialMinuteFocus.dispose();
    _dialFocus.dispose();
    _modeFocus.dispose();
    super.dispose();
  }

  void _syncControllers(bool use24) {
    _hourController.text = _formatHour(_selected, use24);
    _minuteController.text = _formatMinute(_selected);
  }

  int? _parseHour(String value, {required bool use24}) {
    final number = int.tryParse(value);
    if (number == null) return null;
    if (use24) return number >= 0 && number < 24 ? number : null;
    if (number < 1 || number > 12) return null;
    final pm = _selected.period == DayPeriod.pm;
    if (number == 12) return pm ? 12 : 0;
    return number + (pm ? TimeOfDay.hoursPerPeriod : 0);
  }

  int? _parseMinute(String value) {
    final number = int.tryParse(value);
    if (number == null) return null;
    return number >= 0 && number < 60 ? number : null;
  }

  void _handleHourChanged(String value) {
    final use24 = _use24(context);
    final hour = _parseHour(value, use24: use24);
    final minute = _parseMinute(_minuteController.text);
    setState(() {
      if (hour != null) _hourError = false;
      if (minute != null) _minuteError = false;
      if (hour != null && minute != null) {
        _selected = TimeOfDay(hour: hour, minute: minute);
      }
    });
    if (hour != null && value.length == 2) {
      _minuteFieldFocus.requestFocus();
    }
  }

  void _handleMinuteChanged(String value) {
    final use24 = _use24(context);
    final hour = _parseHour(_hourController.text, use24: use24);
    final minute = _parseMinute(value);
    setState(() {
      if (hour != null) _hourError = false;
      if (minute != null) _minuteError = false;
      if (hour != null && minute != null) {
        _selected = TimeOfDay(hour: hour, minute: minute);
      }
    });
  }

  void _handleHourSubmitted(String _) {
    if (_parseHour(_hourController.text, use24: _use24(context)) != null) {
      _minuteFieldFocus.requestFocus();
    }
  }

  void _handleMinuteSubmitted(String _) {
    final use24 = _use24(context);
    final hour = _parseHour(_hourController.text, use24: use24);
    final minute = _parseMinute(_minuteController.text);
    if (hour != null && minute != null) {
      setState(() {
        _selected = TimeOfDay(hour: hour, minute: minute);
        _hourError = false;
        _minuteError = false;
      });
      _minuteFieldFocus.unfocus();
    } else {
      setState(() {
        _hourError = hour == null;
        _minuteError = minute == null;
      });
    }
  }

  void _syncDialHourFocus() {
    final node = _selectingHour ? _dialHourFocus : _dialMinuteFocus;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_isInput) node.requestFocus();
    });
  }

  void _setDialUnit(bool hour) {
    if (_selectingHour == hour) return;
    setState(() => _selectingHour = hour);
  }

  void _setPeriod(DayPeriod period) {
    if (_selected.period == period) return;
    setState(() {
      _selected = _selected.replacing(
        hour:
            (_selected.hour + TimeOfDay.hoursPerPeriod) % TimeOfDay.hoursPerDay,
      );
    });
  }

  void _adjustDial(int delta) {
    final use24 = _use24(context);
    setState(() {
      if (_selectingHour) {
        if (use24) {
          _selected = _selected.replacing(
            hour: (_selected.hour + delta) % TimeOfDay.hoursPerDay,
          );
        } else {
          final isPm = _selected.period == DayPeriod.pm;
          var hourOfPeriod = _selected.hourOfPeriod + delta;
          if (hourOfPeriod < 1) hourOfPeriod = 12;
          if (hourOfPeriod > 12) hourOfPeriod = 1;
          final hour = hourOfPeriod == 12
              ? (isPm ? 12 : 0)
              : hourOfPeriod + (isPm ? TimeOfDay.hoursPerPeriod : 0);
          _selected = _selected.replacing(hour: hour);
        }
      } else {
        _selected = _selected.replacing(
          minute: (_selected.minute + delta) % TimeOfDay.minutesPerHour,
        );
      }
    });
  }

  void _toggleMode() {
    if (!_canToggle) return;
    final use24 = _use24(context);
    if (_isInput) {
      final hour = _parseHour(_hourController.text.trim(), use24: use24);
      final minute = _parseMinute(_minuteController.text.trim());
      setState(() {
        if (hour != null && minute != null) {
          _selected = TimeOfDay(hour: hour, minute: minute);
        }
        _entryMode = TimePickerEntryMode.dial;
        _hourError = false;
        _minuteError = false;
      });
      _syncControllers(use24);
      widget.onEntryModeChanged?.call(TimePickerEntryMode.dial);
      _syncDialHourFocus();
    } else {
      _syncControllers(use24);
      setState(() {
        _entryMode = TimePickerEntryMode.input;
        _hourError = false;
        _minuteError = false;
      });
      widget.onEntryModeChanged?.call(TimePickerEntryMode.input);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _isInput) _hourFieldFocus.requestFocus();
      });
    }
  }

  void _handleCancel() {
    if (_closed) return;
    _closed = true;
    Navigator.of(context).pop();
  }

  void _handleConfirm() {
    if (_closed) return;
    if (_isInput) {
      final use24 = _use24(context);
      final hour = _parseHour(_hourController.text.trim(), use24: use24);
      final minute = _parseMinute(_minuteController.text.trim());
      if (hour == null || minute == null) {
        setState(() {
          _hourError = hour == null;
          _minuteError = minute == null;
        });
        (hour == null ? _hourFieldFocus : _minuteFieldFocus).requestFocus();
        return;
      }
      _selected = TimeOfDay(hour: hour, minute: minute);
    }
    _closed = true;
    Navigator.of(context).pop(_selected);
  }

  String _semanticDialLabel(MaterialLocalizations l10n) => _selectingHour
      ? l10n.timePickerHourModeAnnouncement
      : l10n.timePickerMinuteModeAnnouncement;

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final text = Theme.of(context).textTheme;
    final elevation = Theme.of(context).extension<PircElevationTokens>()!;
    final policy = PircMotionPolicy.of(context);
    final l10n = MaterialLocalizations.of(context);
    final use24 = _use24(context);
    final isInput = _isInput;
    final help =
        widget.helpText ??
        (isInput ? l10n.timePickerInputHelpText : l10n.timePickerDialHelpText);
    final hourLabel = widget.hourLabelText ?? l10n.timePickerHourLabel;
    final minuteLabel = widget.minuteLabelText ?? l10n.timePickerMinuteLabel;
    final cancelText = widget.cancelText ?? l10n.cancelButtonLabel;
    final confirmText = widget.confirmText ?? l10n.okButtonLabel;
    final errorText = widget.errorInvalidText ?? l10n.invalidTimeLabel;
    final viewInset = MediaQuery.viewInsetsOf(context).bottom;
    final hasError = _hourError || _minuteError;

    return AnimatedPadding(
      key: const Key('time-picker-content'),
      duration: policy.moves ? PircMotion.standard : Duration.zero,
      curve: policy.moves ? PircMotion.ease : Curves.linear,
      padding: EdgeInsets.only(bottom: viewInset),
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(
            horizontal: PircSpacing.gutterPhone,
            vertical: PircSpacing.stackXl,
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: colors['surface.layer'],
                borderRadius: BorderRadius.circular(PircRadius.xl),
                boxShadow: elevation.float,
              ),
              child: Material(
                type: MaterialType.transparency,
                clipBehavior: Clip.antiAlias,
                borderRadius: BorderRadius.circular(PircRadius.xl),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 20, 16, 16),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        help,
                        key: const Key('time-picker-help'),
                        style: text.titleLarge,
                      ),
                      const SizedBox(height: PircSpacing.stackMd),
                      KeyedSubtree(
                        key: ValueKey(isInput ? 'input' : 'dial'),
                        child: isInput
                            ? _buildInput(
                                context: context,
                                use24: use24,
                                hourLabel: hourLabel,
                                minuteLabel: minuteLabel,
                                errorText: errorText,
                                hasError: hasError,
                                text: text,
                                colors: colors,
                              )
                            : _buildDial(
                                context: context,
                                use24: use24,
                                hourLabel: hourLabel,
                                minuteLabel: minuteLabel,
                                l10n: l10n,
                                text: text,
                                colors: colors,
                              ),
                      ),
                      const SizedBox(height: PircSpacing.stackLg),
                      _buildActions(
                        context: context,
                        colors: colors,
                        l10n: l10n,
                        cancelText: cancelText,
                        confirmText: confirmText,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildDial({
    required BuildContext context,
    required bool use24,
    required String hourLabel,
    required String minuteLabel,
    required MaterialLocalizations l10n,
    required TextTheme text,
    required PircColorTokens colors,
  }) {
    final hourText = _selectingHour && !use24
        ? _formatHour(_selected, false)
        : l10n.formatHour(_selected, alwaysUse24HourFormat: use24);
    final minuteText = l10n.formatMinute(_selected);
    return Column(
      key: const Key('time-picker-dial'),
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            _PircPressable(
              key: const Key('time-picker-hour'),
              focusNode: _dialHourFocus,
              onTap: () => _setDialUnit(true),
              semanticLabel: '$hourLabel $hourText',
              excludeSemantics: true,
              selected: _selectingHour,
              borderRadius: BorderRadius.circular(PircRadius.md),
              constraints: const BoxConstraints(minWidth: 68, minHeight: 52),
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Text(
                hourText,
                style: text.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                  color:
                      colors[_selectingHour ? 'accent.onSoft' : 'text.primary'],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Text(
                ':',
                style: text.headlineSmall?.copyWith(
                  color: colors['text.secondary'],
                ),
              ),
            ),
            _PircPressable(
              key: const Key('time-picker-minute'),
              focusNode: _dialMinuteFocus,
              onTap: () => _setDialUnit(false),
              semanticLabel: '$minuteLabel $minuteText',
              excludeSemantics: true,
              selected: !_selectingHour,
              borderRadius: BorderRadius.circular(PircRadius.md),
              constraints: const BoxConstraints(minWidth: 68, minHeight: 52),
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Text(
                minuteText,
                style: text.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                  color:
                      colors[!_selectingHour
                          ? 'accent.onSoft'
                          : 'text.primary'],
                ),
              ),
            ),
          ],
        ),
        if (!use24) ...[
          const SizedBox(height: PircSpacing.stackSm),
          Center(
            child: _PeriodToggle(
              selected: _selected.period,
              onSelected: _setPeriod,
              labels: (
                l10n.anteMeridiemAbbreviation,
                l10n.postMeridiemAbbreviation,
              ),
            ),
          ),
        ],
        const SizedBox(height: PircSpacing.stackMd),
        LayoutBuilder(
          builder: (context, constraints) {
            final dimension = math.min(
              _dialDimension,
              constraints.maxWidth.isFinite
                  ? math.max(120.0, constraints.maxWidth)
                  : _dialDimension,
            );
            return Center(
              child: _PircDial(
                key: const Key('time-picker-dial-surface'),
                dimension: dimension,
                selectedTime: _selected,
                selectingHour: _selectingHour,
                use24: use24,
                localizations: l10n,
                focusNode: _dialFocus,
                semanticLabel: _semanticDialLabel(l10n),
                semanticValue: l10n.formatTimeOfDay(
                  _selected,
                  alwaysUse24HourFormat: use24,
                ),
                increasedValue: l10n.formatTimeOfDay(
                  _nextDialTime(1),
                  alwaysUse24HourFormat: use24,
                ),
                decreasedValue: l10n.formatTimeOfDay(
                  _nextDialTime(-1),
                  alwaysUse24HourFormat: use24,
                ),
                onIncrease: () => _adjustDial(1),
                onDecrease: () => _adjustDial(-1),
                onChanged: (value) => setState(() => _selected = value),
                onHourSelected: () {
                  if (_selectingHour) {
                    setState(() => _selectingHour = false);
                    _syncDialHourFocus();
                  }
                },
                textStyle: text.labelLarge ?? const TextStyle(fontSize: 15),
              ),
            );
          },
        ),
      ],
    );
  }

  TimeOfDay _nextDialTime(int delta) {
    if (_selectingHour) {
      return _selected.replacing(
        hour: (_selected.hour + delta) % TimeOfDay.hoursPerDay,
      );
    }
    return _selected.replacing(
      minute: (_selected.minute + delta) % TimeOfDay.minutesPerHour,
    );
  }

  Widget _buildInput({
    required BuildContext context,
    required bool use24,
    required String hourLabel,
    required String minuteLabel,
    required String errorText,
    required bool hasError,
    required TextTheme text,
    required PircColorTokens colors,
  }) {
    final l10n = MaterialLocalizations.of(context);
    return Column(
      key: const Key('time-picker-input'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: _TimeInputField(
                fieldKey: const Key('time-picker-hour-input'),
                label: hourLabel,
                controller: _hourController,
                focusNode: _hourFieldFocus,
                hasError: _hourError,
                textInputAction: TextInputAction.next,
                onChanged: _handleHourChanged,
                onSubmitted: _handleHourSubmitted,
                onTap: () => _selectAll(_hourController),
                textTheme: text,
                colors: colors,
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                PircSpacing.stackSm,
                22,
                PircSpacing.stackSm,
                0,
              ),
              child: Text(
                ':',
                style: text.headlineSmall?.copyWith(
                  color: colors['text.secondary'],
                ),
              ),
            ),
            Expanded(
              child: _TimeInputField(
                fieldKey: const Key('time-picker-minute-input'),
                label: minuteLabel,
                controller: _minuteController,
                focusNode: _minuteFieldFocus,
                hasError: _minuteError,
                textInputAction: TextInputAction.done,
                onChanged: _handleMinuteChanged,
                onSubmitted: _handleMinuteSubmitted,
                onTap: () => _selectAll(_minuteController),
                textTheme: text,
                colors: colors,
              ),
            ),
          ],
        ),
        if (!use24) ...[
          const SizedBox(height: PircSpacing.stackMd),
          Center(
            child: _PeriodToggle(
              selected: _selected.period,
              onSelected: _setPeriod,
              labels: (
                l10n.anteMeridiemAbbreviation,
                l10n.postMeridiemAbbreviation,
              ),
            ),
          ),
        ],
        if (hasError) ...[
          const SizedBox(height: PircSpacing.stackSm),
          Semantics(
            liveRegion: true,
            child: Text(
              errorText,
              key: const Key('time-picker-error'),
              style: text.labelSmall?.copyWith(color: colors['status.danger']),
            ),
          ),
        ],
      ],
    );
  }

  static void _selectAll(TextEditingController controller) {
    controller.selection = TextSelection(
      baseOffset: 0,
      extentOffset: controller.text.length,
    );
  }

  Widget _buildActions({
    required BuildContext context,
    required PircColorTokens colors,
    required MaterialLocalizations l10n,
    required String cancelText,
    required String confirmText,
  }) {
    final isInput = _isInput;
    return Row(
      children: [
        if (_canToggle) ...[
          _PircPressable(
            key: const Key('time-picker-mode-toggle'),
            focusNode: _modeFocus,
            onTap: _toggleMode,
            semanticLabel: isInput
                ? l10n.dialModeButtonLabel
                : l10n.inputTimeModeButtonLabel,
            excludeSemantics: true,
            borderRadius: BorderRadius.circular(PircRadius.pill),
            constraints: const BoxConstraints(
              minWidth: PircSize.touchTargetPreferred,
              minHeight: PircSize.touchTargetPreferred,
            ),
            child: Icon(
              isInput ? LucideIcons.clock : LucideIcons.keyboard,
              size: PircSize.iconBar,
              color: colors['text.secondary'],
            ),
          ),
          const SizedBox(width: PircSpacing.stackSm),
        ],
        Expanded(
          child: Wrap(
            alignment: WrapAlignment.end,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: PircSpacing.stackSm,
            runSpacing: PircSpacing.stackSm,
            children: [
              OutlinedButton(
                key: const Key('time-picker-cancel'),
                style: ghostButtonStyle(context),
                onPressed: _handleCancel,
                child: Text(cancelText),
              ),
              FilledButton(
                key: const Key('time-picker-confirm'),
                style: inkButtonStyle(context),
                onPressed: _handleConfirm,
                child: Text(confirmText),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _PircTimePickerRoute extends RawDialogRoute<TimeOfDay> {
  _PircTimePickerRoute({
    required this.motion,
    required super.pageBuilder,
    super.barrierColor,
    super.barrierDismissible,
    super.barrierLabel,
    super.settings,
  });

  final PircMotionPolicy motion;

  @override
  Duration get transitionDuration => motion.transition(PircMotion.enter);

  @override
  Duration get reverseTransitionDuration => motion.transition(PircMotion.exit);

  @override
  Curve get barrierCurve =>
      motion.isFull ? PircMotion.ease : PircMotion.linearCurve;

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final curve = motion.isFull
        ? (animation.status == AnimationStatus.reverse
              ? PircMotion.exitCurve
              : PircMotion.enterCurve)
        : PircMotion.linearCurve;
    return FadeTransition(
      opacity: animation.drive(CurveTween(curve: curve)),
      child: child,
    );
  }
}

class _PeriodToggle extends StatelessWidget {
  const _PeriodToggle({
    required this.selected,
    required this.onSelected,
    required this.labels,
  });

  final DayPeriod selected;
  final ValueChanged<DayPeriod> onSelected;
  final (String, String) labels;

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final style = Theme.of(context).textTheme.labelLarge?.copyWith(
      fontSize: 13.5,
      fontWeight: FontWeight.w500,
    );
    Widget item(DayPeriod period, String label, Key key) {
      final isSelected = selected == period;
      return _PircPressable(
        key: key,
        onTap: () => onSelected(period),
        semanticLabel: label,
        excludeSemantics: true,
        button: true,
        checked: isSelected,
        inMutuallyExclusiveGroup: true,
        borderRadius: BorderRadius.circular(PircRadius.sm),
        selectedBackground: colors['accent.soft'],
        constraints: const BoxConstraints(minWidth: 56, minHeight: 44),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Text(
          label,
          style: style?.copyWith(
            color: colors[isSelected ? 'accent.onSoft' : 'text.muted'],
          ),
        ),
      );
    }

    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors['fill.hover'],
        borderRadius: BorderRadius.circular(PircRadius.md),
      ),
      child: Padding(
        padding: const EdgeInsets.all(3),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 2,
          children: [
            item(DayPeriod.am, labels.$1, const Key('time-picker-period-am')),
            item(DayPeriod.pm, labels.$2, const Key('time-picker-period-pm')),
          ],
        ),
      ),
    );
  }
}

class _TimeInputField extends StatelessWidget {
  const _TimeInputField({
    required this.fieldKey,
    required this.label,
    required this.controller,
    required this.focusNode,
    required this.hasError,
    required this.textInputAction,
    required this.onChanged,
    required this.onSubmitted,
    required this.onTap,
    required this.textTheme,
    required this.colors,
  });

  final Key fieldKey;
  final String label;
  final TextEditingController controller;
  final FocusNode focusNode;
  final bool hasError;
  final TextInputAction textInputAction;
  final ValueChanged<String> onChanged;
  final ValueChanged<String> onSubmitted;
  final VoidCallback onTap;
  final TextTheme textTheme;
  final PircColorTokens colors;

  @override
  Widget build(BuildContext context) {
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(PircRadius.md),
      borderSide: BorderSide.none,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.only(
            start: PircSpacing.stackXs,
            bottom: PircSpacing.stackXs,
          ),
          child: Text(
            label,
            style: textTheme.labelSmall?.copyWith(color: colors['text.muted']),
          ),
        ),
        TextField(
          key: fieldKey,
          controller: controller,
          focusNode: focusNode,
          keyboardType: TextInputType.number,
          textInputAction: textInputAction,
          textAlign: TextAlign.center,
          maxLength: 2,
          inputFormatters: [
            FilteringTextInputFormatter.digitsOnly,
            LengthLimitingTextInputFormatter(2),
          ],
          style: textTheme.headlineSmall?.copyWith(
            fontWeight: FontWeight.w600,
            color: colors['text.primary'],
          ),
          cursorColor: colors['accent.default'],
          onChanged: onChanged,
          onSubmitted: onSubmitted,
          onTap: onTap,
          decoration: InputDecoration(
            counterText: '',
            filled: true,
            fillColor: colors['surface.subtle'],
            contentPadding: const EdgeInsets.symmetric(
              horizontal: PircSpacing.stackSm,
              vertical: PircSpacing.stackMd,
            ),
            border: border,
            enabledBorder: hasError
                ? border.copyWith(
                    borderSide: BorderSide(
                      color: colors['status.danger'],
                      width: 1.5,
                    ),
                  )
                : border,
            focusedBorder: border.copyWith(
              borderSide: BorderSide(
                color: colors[hasError ? 'status.danger' : 'accent.default'],
                width: 1.5,
              ),
            ),
            errorBorder: border.copyWith(
              borderSide: BorderSide(
                color: colors['status.danger'],
                width: 1.5,
              ),
            ),
            focusedErrorBorder: border.copyWith(
              borderSide: BorderSide(
                color: colors['status.danger'],
                width: 1.5,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

@immutable
class _DialGeometry {
  const _DialGeometry(this.theta, this.ring);

  /// Clockwise angle from the top, in radians.
  final double theta;

  /// 1 on the outer ring, 0 on the inner 24-hour ring.
  final double ring;

  static _DialGeometry lerp(_DialGeometry a, _DialGeometry b, double t) =>
      _DialGeometry(
        a.theta + (b.theta - a.theta) * t,
        a.ring + (b.ring - a.ring) * t,
      );
}

class _DialGeometryTween extends Tween<_DialGeometry> {
  _DialGeometryTween({super.begin, super.end});

  @override
  _DialGeometry lerp(double t) =>
      _DialGeometry.lerp(begin ?? end!, end ?? begin!, t);
}

class _DialLabel {
  const _DialLabel({
    required this.value,
    required this.text,
    required this.fraction,
    required this.inner,
  });

  final int value;
  final String text;
  final double fraction;
  final bool inner;
}

class _PircDial extends StatefulWidget {
  const _PircDial({
    super.key,
    required this.dimension,
    required this.selectedTime,
    required this.selectingHour,
    required this.use24,
    required this.localizations,
    required this.focusNode,
    required this.semanticLabel,
    required this.semanticValue,
    required this.increasedValue,
    required this.decreasedValue,
    required this.onIncrease,
    required this.onDecrease,
    required this.onChanged,
    required this.onHourSelected,
    required this.textStyle,
  });

  final double dimension;
  final TimeOfDay selectedTime;
  final bool selectingHour;
  final bool use24;
  final MaterialLocalizations localizations;
  final FocusNode focusNode;
  final String semanticLabel;
  final String semanticValue;
  final String increasedValue;
  final String decreasedValue;
  final VoidCallback onIncrease;
  final VoidCallback onDecrease;
  final ValueChanged<TimeOfDay> onChanged;
  final VoidCallback onHourSelected;
  final TextStyle textStyle;

  @override
  State<_PircDial> createState() => _PircDialState();
}

class _PircDialState extends State<_PircDial> {
  bool _dragging = false;
  bool _focused = false;

  _DialGeometry _geometryFor(TimeOfDay time) {
    if (widget.selectingHour) {
      if (widget.use24) {
        final fraction = (time.hour % 12) / 12;
        return _DialGeometry(fraction * 2 * math.pi, time.hour >= 12 ? 0 : 1);
      }
      final hourOfPeriod = time.hourOfPeriod;
      final fraction = (hourOfPeriod % 12) / 12;
      return _DialGeometry(fraction * 2 * math.pi, 1);
    }
    final fraction = time.minute / TimeOfDay.minutesPerHour;
    return _DialGeometry(fraction * 2 * math.pi, 1);
  }

  TimeOfDay _timeForPosition(Offset position, {required bool roundMinutes}) {
    final size = widget.dimension;
    final scale = size / 240;
    final center = Offset(size / 2, size / 2);
    final outerRadius = 94 * scale;
    final innerRadius = 66 * scale;
    final offset = position - center;
    final distance = offset.distance;
    final angle = math.atan2(offset.dx, -offset.dy);
    final fraction = ((angle / (2 * math.pi)) % 1 + 1) % 1;
    if (widget.selectingHour) {
      if (widget.use24) {
        final hour12 = (fraction * 12).round() % 12;
        final inner = distance < (outerRadius + innerRadius) / 2;
        return widget.selectedTime.replacing(
          hour: inner ? hour12 + 12 : hour12,
        );
      }
      final hour12 = (fraction * 12).round() % 12;
      final hourOfPeriod = hour12 == 0 ? 12 : hour12;
      final isPm = widget.selectedTime.period == DayPeriod.pm;
      final hour = hourOfPeriod == 12
          ? (isPm ? 12 : 0)
          : hourOfPeriod + (isPm ? TimeOfDay.hoursPerPeriod : 0);
      return widget.selectedTime.replacing(hour: hour);
    }
    var minute = (fraction * 60).round() % 60;
    if (roundMinutes) minute = ((minute + 2) ~/ 5) * 5 % 60;
    return widget.selectedTime.replacing(minute: minute);
  }

  void _notifyFromPosition(Offset position, {required bool roundMinutes}) {
    final next = _timeForPosition(position, roundMinutes: roundMinutes);
    if (next != widget.selectedTime) widget.onChanged(next);
  }

  void _handleTapUp(TapUpDetails details) {
    _notifyFromPosition(details.localPosition, roundMinutes: true);
    if (widget.selectingHour) widget.onHourSelected();
  }

  void _handlePanStart(DragStartDetails details) {
    setState(() => _dragging = true);
    _notifyFromPosition(details.localPosition, roundMinutes: false);
  }

  void _handlePanUpdate(DragUpdateDetails details) {
    _notifyFromPosition(details.localPosition, roundMinutes: false);
  }

  void _handlePanEnd(DragEndDetails details) {
    setState(() => _dragging = false);
    if (widget.selectingHour) widget.onHourSelected();
  }

  void _handlePanCancel() {
    if (!_dragging) return;
    setState(() => _dragging = false);
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowRight ||
        key == LogicalKeyboardKey.arrowUp) {
      widget.onIncrease();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.arrowDown) {
      widget.onDecrease();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  List<_DialLabel> _labels() {
    final l10n = widget.localizations;
    final labels = <_DialLabel>[];
    if (widget.selectingHour && widget.use24) {
      for (var hour = 0; hour < 24; hour++) {
        labels.add(
          _DialLabel(
            value: hour,
            text: l10n.formatHour(
              TimeOfDay(hour: hour, minute: 0),
              alwaysUse24HourFormat: true,
            ),
            fraction: (hour % 12) / 12,
            inner: hour >= 12,
          ),
        );
      }
    } else if (widget.selectingHour) {
      for (var hour = 1; hour <= 12; hour++) {
        final sample = TimeOfDay(hour: hour == 12 ? 12 : hour, minute: 0);
        labels.add(
          _DialLabel(
            value: hour == 12 ? 12 : sample.hourOfPeriod,
            text: l10n.formatHour(sample, alwaysUse24HourFormat: false),
            fraction: (hour % 12) / 12,
            inner: false,
          ),
        );
      }
    } else {
      for (var i = 0; i < 12; i++) {
        final minute = i * 5;
        labels.add(
          _DialLabel(
            value: minute,
            text: l10n.formatMinute(TimeOfDay(hour: 0, minute: minute)),
            fraction: i / 12,
            inner: false,
          ),
        );
      }
    }
    return labels;
  }

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final policy = PircMotionPolicy.of(context);
    final target = _geometryFor(widget.selectedTime);
    final selectedValue = widget.selectingHour
        ? (widget.use24
              ? widget.selectedTime.hour
              : widget.selectedTime.hourOfPeriod)
        : widget.selectedTime.minute;
    final selectedInner =
        widget.selectingHour && widget.use24 && widget.selectedTime.hour >= 12;
    final labels = _labels();
    final duration = _dragging ? Duration.zero : policy.snap(PircMotion.fast);
    final curve = policy.snapCurve(PircMotion.ease);
    final content = TweenAnimationBuilder<_DialGeometry>(
      tween: _DialGeometryTween(begin: target, end: target),
      duration: duration,
      curve: curve,
      builder: (context, geometry, _) => CustomPaint(
        size: Size.square(widget.dimension),
        painter: _PircDialPainter(
          labels: labels,
          selectedValue: selectedValue,
          selectedInner: selectedInner,
          geometry: geometry,
          discColor: colors['surface.subtle'],
          handColor: colors['accent.default'],
          selectedTextColor: colors['accent.on'],
          unselectedTextColor: colors['text.secondary'],
          focusColor: colors['accent.default'],
          focused: _focused,
          textStyle: widget.textStyle,
          textScaler: MediaQuery.textScalerOf(
            context,
          ).clamp(maxScaleFactor: 1.2),
        ),
      ),
    );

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
      child: Focus(
        focusNode: widget.focusNode,
        onFocusChange: (value) {
          if (mounted) setState(() => _focused = value);
        },
        onKeyEvent: _handleKeyEvent,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onTapUp: _handleTapUp,
          onPanStart: _handlePanStart,
          onPanUpdate: _handlePanUpdate,
          onPanEnd: _handlePanEnd,
          onPanCancel: _handlePanCancel,
          child: SizedBox.square(dimension: widget.dimension, child: content),
        ),
      ),
    );
  }
}

class _PircDialPainter extends CustomPainter {
  const _PircDialPainter({
    required this.labels,
    required this.selectedValue,
    required this.selectedInner,
    required this.geometry,
    required this.discColor,
    required this.handColor,
    required this.selectedTextColor,
    required this.unselectedTextColor,
    required this.focusColor,
    required this.focused,
    required this.textStyle,
    required this.textScaler,
  });

  final List<_DialLabel> labels;
  final int selectedValue;
  final bool selectedInner;
  final _DialGeometry geometry;
  final Color discColor;
  final Color handColor;
  final Color selectedTextColor;
  final Color unselectedTextColor;
  final Color focusColor;
  final bool focused;
  final TextStyle textStyle;
  final TextScaler textScaler;

  Offset _point(Offset center, double radius, double fraction) {
    final theta = fraction * 2 * math.pi;
    return center + Offset(math.sin(theta), -math.cos(theta)) * radius;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final shortest = size.shortestSide;
    final scale = shortest / 240;
    final center = size.center(Offset.zero);
    final discRadius = 116 * scale;
    final outerRadius = 94 * scale;
    final innerRadius = 66 * scale;

    canvas.drawCircle(center, discRadius, Paint()..color = discColor);
    if (focused) {
      canvas.drawCircle(
        center,
        discRadius,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = focusColor,
      );
    }

    final handAngle = geometry.theta;
    final selectedRadius =
        innerRadius + (outerRadius - innerRadius) * geometry.ring;
    final selectedPoint =
        center +
        Offset(math.sin(handAngle), -math.cos(handAngle)) * selectedRadius;
    canvas.drawLine(
      center,
      selectedPoint,
      Paint()
        ..color = handColor
        ..strokeWidth = 2 * scale
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawCircle(
      center,
      (3.5 * scale).clamp(2.0, 5.0),
      Paint()..color = handColor,
    );
    canvas.drawCircle(selectedPoint, 18 * scale, Paint()..color = handColor);

    for (final label in labels) {
      final isSelected =
          label.value == selectedValue && label.inner == selectedInner;
      final radius = label.inner ? innerRadius : outerRadius;
      final point = _point(center, radius, label.fraction);
      final style = textStyle.copyWith(
        color: isSelected ? selectedTextColor : unselectedTextColor,
        fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
      );
      final painter = TextPainter(
        text: TextSpan(text: label.text, style: style),
        textDirection: TextDirection.ltr,
        textScaler: textScaler,
      )..layout();
      painter.paint(
        canvas,
        point - Offset(painter.width / 2, painter.height / 2),
      );
      painter.dispose();
    }
  }

  @override
  bool shouldRepaint(_PircDialPainter oldDelegate) => true;
}

/// A pressable surface with hover, press, focus ring and semantics states in
/// the pirc vocabulary. Used by the time picker controls.
class _PircPressable extends StatefulWidget {
  const _PircPressable({
    super.key,
    required this.child,
    this.onTap,
    this.focusNode,
    this.selected = false,
    this.semanticLabel,
    this.excludeSemantics = false,
    this.button = true,
    this.checked,
    this.inMutuallyExclusiveGroup = false,
    this.borderRadius,
    this.selectedBackground,
    this.constraints,
    this.padding = EdgeInsets.zero,
  });

  final Widget child;
  final VoidCallback? onTap;
  final FocusNode? focusNode;
  final bool selected;
  final String? semanticLabel;
  final bool excludeSemantics;
  final bool button;
  final bool? checked;
  final bool inMutuallyExclusiveGroup;
  final BorderRadiusGeometry? borderRadius;
  final Color? selectedBackground;
  final BoxConstraints? constraints;
  final EdgeInsetsGeometry padding;

  @override
  State<_PircPressable> createState() => _PircPressableState();
}

class _PircPressableState extends State<_PircPressable> {
  bool _focused = false;
  bool _hovered = false;
  bool _pressed = false;

  void _activate() {
    if (widget.onTap == null) return;
    widget.onTap!();
  }

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final radius = widget.borderRadius ?? BorderRadius.circular(PircRadius.md);
    final background = widget.selected
        ? (widget.selectedBackground ?? colors['accent.soft'])
        : _pressed
        ? colors['fill.hoverStrong']
        : _hovered
        ? colors['fill.hover']
        : Colors.transparent;
    final body = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTap != null ? _activate : null,
      onTapDown: widget.onTap != null
          ? (_) => setState(() => _pressed = true)
          : null,
      onTapUp: widget.onTap != null
          ? (_) => setState(() => _pressed = false)
          : null,
      onTapCancel: widget.onTap != null
          ? () => setState(() => _pressed = false)
          : null,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: background,
          borderRadius: radius,
          border: _focused
              ? Border.all(color: colors['accent.default'], width: 1.5)
              : null,
        ),
        child: ConstrainedBox(
          constraints:
              widget.constraints ??
              const BoxConstraints(
                minWidth: PircSize.touchTargetMin,
                minHeight: PircSize.touchTargetMin,
              ),
          child: Padding(
            padding: widget.padding,
            child: Center(widthFactor: 1, heightFactor: 1, child: widget.child),
          ),
        ),
      ),
    );
    final focusable = FocusableActionDetector(
      focusNode: widget.focusNode,
      enabled: widget.onTap != null,
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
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
      onFocusChange: (value) {
        if (mounted) setState(() => _focused = value);
      },
      onShowHoverHighlight: (value) {
        if (mounted) setState(() => _hovered = value);
      },
      child: body,
    );
    return Semantics(
      container: true,
      button: widget.button,
      enabled: widget.onTap != null,
      selected: widget.button && widget.checked == null
          ? widget.selected
          : null,
      checked: widget.checked,
      inMutuallyExclusiveGroup: widget.inMutuallyExclusiveGroup,
      label: widget.semanticLabel,
      excludeSemantics: widget.excludeSemantics,
      child: focusable,
    );
  }
}
