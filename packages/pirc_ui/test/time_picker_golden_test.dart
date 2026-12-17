@Tags(['golden'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/fonts.dart';

class _GoldenHost extends StatefulWidget {
  const _GoldenHost({
    required this.initialTime,
    required this.alwaysUse24HourFormat,
  });

  final TimeOfDay initialTime;
  final bool alwaysUse24HourFormat;

  @override
  State<_GoldenHost> createState() => _GoldenHostState();
}

class _GoldenHostState extends State<_GoldenHost> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      showPircTimePicker(
        context: context,
        initialTime: widget.initialTime,
        alwaysUse24HourFormat: widget.alwaysUse24HourFormat,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    return Scaffold(
      backgroundColor: colors['surface.grouped'],
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Summary time',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            Text('18:30', style: Theme.of(context).textTheme.headlineSmall),
          ],
        ),
      ),
    );
  }
}

Future<void> _pumpScreen(
  WidgetTester tester, {
  required Brightness brightness,
  required TimeOfDay initialTime,
  bool alwaysUse24HourFormat = true,
}) async {
  tester.view.devicePixelRatio = 2;
  tester.view.physicalSize = const Size(375 * 2, 812 * 2);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MediaQuery(
      data: const MediaQueryData(
        size: Size(375, 812),
        devicePixelRatio: 2,
        disableAnimations: false,
      ),
      child: PircMotionScope(
        preference: PircMotionPreference.full,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: PircTheme.of(brightness),
          home: _GoldenHost(
            initialTime: initialTime,
            alwaysUse24HourFormat: alwaysUse24HourFormat,
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadGoldenFonts);

  for (final brightness in Brightness.values) {
    final mode = brightness.name;
    testWidgets('opened dial, 24-hour, $mode', (tester) async {
      await _pumpScreen(
        tester,
        brightness: brightness,
        initialTime: const TimeOfDay(hour: 18, minute: 30),
      );
      expect(find.byType(PircTimePickerDialog), findsOneWidget);
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/time_picker_dial_$mode.png'),
      );
    });

    testWidgets('opened text entry with validation error, $mode', (
      tester,
    ) async {
      await _pumpScreen(
        tester,
        brightness: brightness,
        initialTime: const TimeOfDay(hour: 9, minute: 5),
      );
      await tester.tap(find.byKey(const Key('time-picker-mode-toggle')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('time-picker-hour-input')),
        '25',
      );
      await tester.enterText(
        find.byKey(const Key('time-picker-minute-input')),
        '61',
      );
      await tester.tap(find.byKey(const Key('time-picker-confirm')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('time-picker-error')), findsOneWidget);
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/time_picker_input_error_$mode.png'),
      );
    });

    testWidgets('opened dial, 12-hour with period, $mode', (tester) async {
      await _pumpScreen(
        tester,
        brightness: brightness,
        initialTime: const TimeOfDay(hour: 21, minute: 5),
        alwaysUse24HourFormat: false,
      );
      expect(find.byKey(const Key('time-picker-period-pm')), findsOneWidget);
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/time_picker_dial_12h_$mode.png'),
      );
    });
  }
}
