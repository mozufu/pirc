import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_ui/pirc_ui.dart';

class _PickerHost extends StatefulWidget {
  const _PickerHost({
    required this.initialTime,
    this.alwaysUse24HourFormat,
    this.cancelText,
    this.confirmText,
    this.helpText,
    this.errorInvalidText,
    this.hourLabelText,
    this.minuteLabelText,
    this.triggerFocusNode,
    this.onEntryModeChanged,
  });

  final TimeOfDay initialTime;
  final bool? alwaysUse24HourFormat;
  final String? cancelText;
  final String? confirmText;
  final String? helpText;
  final String? errorInvalidText;
  final String? hourLabelText;
  final String? minuteLabelText;
  final FocusNode? triggerFocusNode;
  final ValueChanged<TimePickerEntryMode>? onEntryModeChanged;

  @override
  State<_PickerHost> createState() => _PickerHostState();
}

class _PickerHostState extends State<_PickerHost> {
  TimeOfDay? _result;
  int _returns = 0;
  Future<void> _open() async {
    final picked = await showPircTimePicker(
      context: context,
      initialTime: widget.initialTime,
      alwaysUse24HourFormat: widget.alwaysUse24HourFormat,
      cancelText: widget.cancelText,
      confirmText: widget.confirmText,
      helpText: widget.helpText,
      errorInvalidText: widget.errorInvalidText,
      hourLabelText: widget.hourLabelText,
      minuteLabelText: widget.minuteLabelText,
      onEntryModeChanged: widget.onEntryModeChanged,
    );
    if (!mounted) return;
    setState(() {
      _result = picked;
      _returns++;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            FilledButton(
              key: const Key('open'),
              focusNode: widget.triggerFocusNode,
              onPressed: _open,
              child: const Text('Open'),
            ),
            if (_returns > 0)
              Text(
                'result: ${_result?.hour}:${_result?.minute} returns $_returns',
                key: const Key('result'),
              ),
          ],
        ),
      ),
    );
  }
}

Future<void> _pump(
  WidgetTester tester,
  Widget child, {
  Brightness brightness = Brightness.light,
  bool alwaysUse24HourFormat = false,
  PircMotionPreference motion = PircMotionPreference.full,
  bool disableAnimations = false,
  Size size = const Size(375, 900),
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MediaQuery(
      data: MediaQueryData(
        size: size,
        alwaysUse24HourFormat: alwaysUse24HourFormat,
        disableAnimations: disableAnimations,
      ),
      child: PircMotionScope(
        preference: motion,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: PircTheme.of(brightness),
          home: child,
        ),
      ),
    ),
  );
}

Future<void> _openPicker(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('open')));
  await tester.pumpAndSettle();
}

Offset _dialPoint(WidgetTester tester, double angleFromTop, {double? radius}) {
  final rect = tester.getRect(
    find.byKey(const Key('time-picker-dial-surface')),
  );
  final scale = rect.width / 240;
  final r = radius ?? 94 * scale;
  return rect.center +
      Offset(math.sin(angleFromTop) * r, -math.cos(angleFromTop) * r);
}

void main() {
  group('PircTimePicker', () {
    testWidgets('opens on the dial, selects hour and minute, and returns once', (
      tester,
    ) async {
      final trigger = FocusNode();
      addTearDown(trigger.dispose);
      await _pump(
        tester,
        _PickerHost(
          initialTime: const TimeOfDay(hour: 18, minute: 40),
          triggerFocusNode: trigger,
        ),
      );
      trigger.requestFocus();
      await tester.pump();
      await _openPicker(tester);

      expect(find.byType(PircTimePickerDialog), findsOneWidget);
      expect(find.text('Select time'), findsOneWidget);
      expect(find.byKey(const Key('time-picker-dial')), findsOneWidget);
      expect(find.text('6'), findsOneWidget);
      expect(find.text('40'), findsOneWidget);
      final handle = tester.ensureSemantics();
      expect(find.bySemanticsLabel('Hour 6'), findsOneWidget);
      expect(find.bySemanticsLabel('Minute 40'), findsOneWidget);
      expect(
        find.bySemanticsLabel(RegExp('Select hours|Select hour')),
        findsOneWidget,
      );
      handle.dispose();

      // Tap 3 o'clock on the dial: 3 PM because the initial time is 18:40.
      await tester.tapAt(_dialPoint(tester, 3 * 3.141592653589793 / 6));
      await tester.pumpAndSettle();
      expect(find.text('3'), findsOneWidget);
      // Tapping the hour moves the dial to minutes. Tap 30 minutes (6 o'clock).
      await tester.tapAt(_dialPoint(tester, 3.141592653589793));
      await tester.pumpAndSettle();
      expect(find.text('30'), findsOneWidget);

      await tester.tap(find.byKey(const Key('time-picker-confirm')));
      await tester.pumpAndSettle();
      expect(find.byType(PircTimePickerDialog), findsNothing);
      expect(find.text('result: 15:30 returns 1'), findsOneWidget);
      expect(trigger.hasFocus, isTrue);
    });

    testWidgets('text entry validates, shows an error and confirms once', (
      tester,
    ) async {
      await _pump(
        tester,
        const _PickerHost(
          initialTime: TimeOfDay(hour: 9, minute: 5),
          alwaysUse24HourFormat: true,
        ),
      );
      await _openPicker(tester);
      await tester.tap(find.byKey(const Key('time-picker-mode-toggle')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('time-picker-input')), findsOneWidget);
      expect(find.byKey(const Key('time-picker-hour-input')), findsOneWidget);
      expect(find.byKey(const Key('time-picker-minute-input')), findsOneWidget);
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('time-picker-hour-input')))
            .controller!
            .text,
        '09',
      );

      await tester.enterText(
        find.byKey(const Key('time-picker-hour-input')),
        '25',
      );
      await tester.enterText(
        find.byKey(const Key('time-picker-minute-input')),
        '61',
      );
      await tester.tap(find.byKey(const Key('time-picker-confirm')));
      await tester.pump();
      expect(find.byType(PircTimePickerDialog), findsOneWidget);
      expect(find.text('Enter a valid time'), findsOneWidget);
      expect(find.byKey(const Key('time-picker-error')), findsOneWidget);
      expect(find.textContaining('result:'), findsNothing);

      await tester.enterText(
        find.byKey(const Key('time-picker-hour-input')),
        '07',
      );
      await tester.enterText(
        find.byKey(const Key('time-picker-minute-input')),
        '30',
      );
      await tester.tap(find.byKey(const Key('time-picker-confirm')));
      await tester.pumpAndSettle();
      expect(find.byType(PircTimePickerDialog), findsNothing);
      expect(find.text('result: 7:30 returns 1'), findsOneWidget);
    });

    testWidgets('switching between dial and input keeps the valid time', (
      tester,
    ) async {
      final modes = <TimePickerEntryMode>[];
      await _pump(
        tester,
        _PickerHost(
          initialTime: const TimeOfDay(hour: 14, minute: 20),
          alwaysUse24HourFormat: true,
          onEntryModeChanged: modes.add,
        ),
      );
      await _openPicker(tester);
      await tester.tap(find.byKey(const Key('time-picker-mode-toggle')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('time-picker-hour-input')),
        '08',
      );
      await tester.enterText(
        find.byKey(const Key('time-picker-minute-input')),
        '45',
      );
      await tester.tap(find.byKey(const Key('time-picker-mode-toggle')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('time-picker-dial')), findsOneWidget);
      expect(find.text('08'), findsOneWidget);
      expect(find.text('45'), findsOneWidget);
      expect(modes, [TimePickerEntryMode.input, TimePickerEntryMode.dial]);
    });

    testWidgets('12-hour period and 24-hour labels follow the setting', (
      tester,
    ) async {
      await _pump(
        tester,
        const _PickerHost(initialTime: TimeOfDay(hour: 21, minute: 5)),
      );
      await _openPicker(tester);
      expect(find.byKey(const Key('time-picker-period-am')), findsOneWidget);
      expect(find.byKey(const Key('time-picker-period-pm')), findsOneWidget);
      expect(find.text('9'), findsOneWidget);
      expect(find.text('05'), findsOneWidget);
      await tester.tap(find.byKey(const Key('time-picker-period-am')));
      await tester.pumpAndSettle();
      final am = tester.getSemantics(
        find.byKey(const Key('time-picker-period-am')),
      );
      expect(
        am.getSemanticsData().flagsCollection.isChecked,
        ui.CheckedState.isTrue,
      );
      await tester.tap(find.byKey(const Key('time-picker-confirm')));
      await tester.pumpAndSettle();
      expect(find.text('result: 9:5 returns 1'), findsOneWidget);
    });

    testWidgets('24-hour dial has no period switch and labels 24 hours', (
      tester,
    ) async {
      await _pump(
        tester,
        const _PickerHost(
          initialTime: TimeOfDay(hour: 21, minute: 5),
          alwaysUse24HourFormat: true,
        ),
      );
      await _openPicker(tester);
      expect(find.byKey(const Key('time-picker-period-am')), findsNothing);
      expect(find.byKey(const Key('time-picker-period-pm')), findsNothing);
      expect(find.text('21'), findsOneWidget);
      expect(find.text('05'), findsOneWidget);

      // The inner 24-hour ring at 3 o'clock is 15.
      await tester.tapAt(
        _dialPoint(tester, 3 * 3.141592653589793 / 6, radius: 62),
      );
      await tester.pumpAndSettle();
      expect(find.text('15'), findsOneWidget);
    });

    testWidgets(
      'keyboard focus: Tab to the dial, arrow keys and Escape cancel',
      (tester) async {
        final trigger = FocusNode();
        addTearDown(trigger.dispose);
        await _pump(
          tester,
          _PickerHost(
            initialTime: const TimeOfDay(hour: 9, minute: 5),
            alwaysUse24HourFormat: true,
            triggerFocusNode: trigger,
          ),
        );
        trigger.requestFocus();
        await tester.pump();
        await _openPicker(tester);
        expect(
          FocusManager.instance.primaryFocus,
          isNot(same(trigger)),
          reason: 'focus moves into the opened dialog',
        );
        // Hour control is focused first. Tab to minute, then to the dial.
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pumpAndSettle();
        expect(find.text('10'), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pumpAndSettle();
        expect(find.text('11'), findsOneWidget);

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.byType(PircTimePickerDialog), findsNothing);
        expect(find.text('result: null:null returns 1'), findsOneWidget);
        expect(trigger.hasFocus, isTrue);
      },
    );

    testWidgets('cancel, barrier and back return null', (tester) async {
      await _pump(
        tester,
        const _PickerHost(initialTime: TimeOfDay(hour: 12, minute: 0)),
      );
      await _openPicker(tester);
      await tester.tap(find.byKey(const Key('time-picker-cancel')));
      await tester.pumpAndSettle();
      expect(find.text('result: null:null returns 1'), findsOneWidget);

      await tester.tap(find.byKey(const Key('open')));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(4, 4));
      await tester.pumpAndSettle();
      expect(find.text('result: null:null returns 2'), findsOneWidget);

      await tester.tap(find.byKey(const Key('open')));
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('result: null:null returns 3'), findsOneWidget);
    });

    testWidgets('motion policy controls mode-size motion and dialog fade', (
      tester,
    ) async {
      await _pump(
        tester,
        const _PickerHost(
          initialTime: TimeOfDay(hour: 9, minute: 5),
          alwaysUse24HourFormat: true,
        ),
        motion: PircMotionPreference.off,
      );
      await _openPicker(tester);
      final content = tester.widget<AnimatedPadding>(
        find.byKey(const Key('time-picker-content')),
      );
      expect(content.duration, Duration.zero);
      await tester.tap(find.byKey(const Key('time-picker-cancel')));
      await tester.pumpAndSettle();
    });

    testWidgets('label overrides and midpoint hour input switch units', (
      tester,
    ) async {
      await _pump(
        tester,
        const _PickerHost(
          initialTime: TimeOfDay(hour: 10, minute: 0),
          alwaysUse24HourFormat: true,
          helpText: 'Choose time',
          cancelText: 'Close',
          confirmText: 'Set',
          hourLabelText: 'H',
          minuteLabelText: 'M',
          errorInvalidText: 'Bad time',
        ),
      );
      await _openPicker(tester);
      expect(find.text('Choose time'), findsOneWidget);
      expect(find.text('Close'), findsOneWidget);
      expect(find.text('Set'), findsOneWidget);
      await tester.tap(find.byKey(const Key('time-picker-mode-toggle')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('time-picker-hour-input')),
        '9',
      );
      await tester.enterText(
        find.byKey(const Key('time-picker-minute-input')),
        '99',
      );
      await tester.tap(find.byKey(const Key('time-picker-confirm')));
      await tester.pump();
      expect(find.text('Bad time'), findsOneWidget);
    });
  });
}
