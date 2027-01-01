import 'dart:math' as math;
import 'dart:ui' show SemanticsHitTestBehavior;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../motion.dart';
import '../theme.dart';
import '../tokens.g.dart';
import 'buttons.dart';
import 'selectable.dart';

part 'time_picker_controls.dart';
part 'time_picker_dial.dart';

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
    _entryMode = widget.initialEntryMode;
    _hourController = TextEditingController(
      text: _formatHour(_selected, false),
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
      _syncControllers(use24);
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
                boxShadow: elevation.overlayFloat,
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
                textStyle:
                    text.labelLarge ??
                    TextStyle(fontSize: PircType.button.size),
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

  /// The policy when the route was pushed; later changes are picked up from
  /// the route's build context so mid-flight preference and system changes
  /// take effect.
  final PircMotionPolicy motion;
  AnimationController? _transitionController;
  PircMotionPolicy? _appliedMotion;
  PircMotionPolicy? _pendingMotion;
  bool _motionUpdateScheduled = false;
  bool _disposed = false;

  @override
  Duration get transitionDuration => motion.transition(PircMotion.enter);

  @override
  Duration get reverseTransitionDuration => motion.transition(PircMotion.exit);

  @override
  Curve get barrierCurve => (_appliedMotion ?? motion).isFull
      ? PircMotion.ease
      : PircMotion.linearCurve;

  @override
  AnimationController createAnimationController() {
    final controller = AnimationController(
      duration: transitionDuration,
      reverseDuration: reverseTransitionDuration,
      debugLabel: 'PircTimePickerRoute',
      vsync: navigator!,
      // Reduced motion is our own 150 ms linear fade, not the framework's
      // shortened controller duration.
      animationBehavior: AnimationBehavior.preserve,
    );
    _transitionController = controller;
    _appliedMotion = motion;
    return controller;
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  void _scheduleMotionUpdate(PircMotionPolicy policy) {
    if (policy == (_appliedMotion ?? motion)) return;
    _pendingMotion = policy;
    if (_motionUpdateScheduled) return;
    _motionUpdateScheduled = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _motionUpdateScheduled = false;
      final next = _pendingMotion;
      _pendingMotion = null;
      if (_disposed || next == null) return;
      _applyMotion(next);
    });
  }

  void _applyMotion(PircMotionPolicy policy) {
    final controller = _transitionController;
    if (controller == null || _appliedMotion == policy) return;
    _appliedMotion = policy;
    final forward = policy.transition(PircMotion.enter);
    final reverse = policy.transition(PircMotion.exit);
    final animating =
        controller.isAnimating ||
        controller.status == AnimationStatus.forward ||
        controller.status == AnimationStatus.reverse;
    if (!animating) {
      controller.duration = forward;
      controller.reverseDuration = reverse;
      return;
    }
    final reversing = controller.status == AnimationStatus.reverse;
    final target = reversing ? 0.0 : 1.0;
    final distance = (target - controller.value).abs();
    controller.duration = forward;
    controller.reverseDuration = reverse;
    if (policy.isOff || distance == 0) {
      controller.stop();
      controller.value = target;
      return;
    }
    final source = reversing ? reverse : forward;
    final remaining = source * distance;
    if (remaining <= Duration.zero) {
      controller.stop();
      controller.value = target;
    } else {
      controller.animateTo(target, duration: remaining, curve: Curves.linear);
    }
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final policy = PircMotionPolicy.of(context);
    _scheduleMotionUpdate(policy);
    final reverse = animation.status == AnimationStatus.reverse;
    if (policy.isOff) {
      return FadeTransition(
        key: const Key('time-picker-fade'),
        opacity: AlwaysStoppedAnimation(reverse ? 0.0 : 1.0),
        child: child,
      );
    }
    final curve = policy.isFull
        ? (reverse ? PircMotion.exitCurve : PircMotion.enterCurve)
        : PircMotion.linearCurve;
    return FadeTransition(
      key: const Key('time-picker-fade'),
      opacity: animation.drive(CurveTween(curve: curve)),
      child: child,
    );
  }
}
