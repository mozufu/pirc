@Tags(['golden'])
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/fonts.dart';

const _confirmKey = ValueKey<String>('golden-confirm');

Future<void> _pumpScene(
  WidgetTester tester, {
  required Brightness brightness,
  required Size size,
  required String golden,
  required String title,
  required String message,
  required double textScale,
  bool danger = false,
  bool focusConfirm = false,
}) async {
  tester.view.devicePixelRatio = 2;
  tester.view.physicalSize = size * 2;
  addTearDown(tester.view.reset);
  final previousStrategy = FocusManager.instance.highlightStrategy;
  if (focusConfirm) {
    FocusManager.instance.highlightStrategy =
        FocusHighlightStrategy.alwaysTraditional;
  }
  addTearDown(() => FocusManager.instance.highlightStrategy = previousStrategy);
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: PircTheme.of(brightness),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(textScale),
          disableAnimations: true,
        ),
        child: PircMotionScope(
          preference: PircMotionPreference.reduced,
          child: child!,
        ),
      ),
      home: Scaffold(
        appBar: AppBar(title: const Text('Settings')),
        body: Builder(
          builder: (context) => Center(
            child: FilledButton(
              key: const Key('open-confirm'),
              onPressed: () => showPircConfirmSheet(
                context,
                title: title,
                message: message,
                cancelLabel: 'Cancel',
                confirmLabel: danger ? 'Remove' : 'Confirm',
                confirmKey: _confirmKey,
                danger: danger,
              ),
              child: const Text('Open confirm'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.byKey(const Key('open-confirm')));
  await tester.pumpAndSettle();
  expect(find.byKey(_confirmKey), findsOneWidget);
  if (focusConfirm) {
    bool focusedConfirm() {
      final context = FocusManager.instance.primaryFocus?.context;
      if (context == null) return false;
      final button = context.findAncestorWidgetOfExactType<FilledButton>();
      return button?.key == _confirmKey;
    }

    for (var i = 0; i < 6 && !focusedConfirm(); i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }
    expect(focusedConfirm(), isTrue);
  }
  expect(tester.takeException(), isNull);
  await expectLater(
    find.byType(MaterialApp),
    matchesGoldenFile('goldens/$golden.png'),
  );
}

void main() {
  setUpAll(loadGoldenFonts);

  for (final brightness in Brightness.values) {
    final mode = brightness.name;
    testWidgets('confirmation narrow long text, $mode', (tester) async {
      await _pumpScene(
        tester,
        brightness: brightness,
        size: const Size(320, 640),
        golden: 'pirc_confirm_sheet_narrow_$mode',
        title: 'Remove OpenRouter (openrouter)?',
        message:
            'Its saved API key and models are removed from this Gateway. '
            'This cannot be undone for the conversations that already used '
            'this provider.',
        textScale: 1.3,
        danger: true,
      );
    });

    testWidgets('confirmation desktop keyboard focus, $mode', (tester) async {
      await _pumpScene(
        tester,
        brightness: brightness,
        size: const Size(1000, 700),
        golden: 'pirc_confirm_sheet_desktop_focus_$mode',
        title: 'Delete this work?',
        message:
            'The conversation and its saved results are removed. '
            'The project and its files stay.',
        textScale: 1,
        focusConfirm: true,
      );
    });
  }
}
