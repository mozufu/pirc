import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/first_run/welcome_screen.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_ui/pirc_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/welcome_test_harness.dart';

const _sheetKey = ValueKey<String>('pirc-sheet');

Future<void> _tapRow(WidgetTester tester, Key key) async {
  final finder = find.byKey(key);
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _openPreferences(WidgetTester tester) async {
  final button = find.byKey(const Key('welcome-preferences'));
  await tester.ensureVisible(button);
  await tester.pumpAndSettle();
  await tester.tap(button);
  await tester.pumpAndSettle();
  expect(find.byKey(_sheetKey), findsOneWidget);
}

bool _selected(WidgetTester tester, Key key) =>
    tester.widget<PircOptionRow>(find.byKey(key)).selected;

void main() {
  testWidgets('welcome shows the static brand mark, short copy and one '
      'primary action', (tester) async {
    var starts = 0;
    await pumpFirstRunApp(tester, WelcomeScreen(onStart: () => starts++));
    expect(find.text('Welcome to pirc'), findsOneWidget);
    expect(
      find.text('Chat with your pots, and let them open work when you choose.'),
      findsOneWidget,
    );
    expect(find.text('Get started'), findsOneWidget);
    expect(find.text('Language & appearance'), findsOneWidget);
    expect(find.byType(PircBrandMark), findsOneWidget);
    expect(tester.getSize(find.byType(PircBrandMark)), const Size(96, 96));
    final custom = tester.widget<CustomPaint>(
      find.descendant(
        of: find.byType(PircBrandMark),
        matching: find.byType(CustomPaint),
      ),
    );
    expect(
      (custom.painter! as PircBrandMarkPainter).brightness,
      Brightness.light,
    );
    expect(tester.binding.transientCallbackCount, 0);
    expect(find.byKey(_sheetKey), findsNothing);

    await tester.tap(find.byKey(const Key('welcome-start')));
    await tester.pumpAndSettle();
    expect(starts, 1);
    expect(find.byKey(_sheetKey), findsNothing);
  });

  testWidgets('preferences sheet starts at defaults, applies immediately, '
      'persists locally and closes on Back first', (tester) async {
    var starts = 0;
    final container = await pumpFirstRunApp(
      tester,
      WelcomeScreen(onStart: () => starts++),
    );
    await _openPreferences(tester);

    // Defaults: follow system language/appearance/motion and default text size.
    expect(_selected(tester, const Key('welcome-language-system')), isTrue);
    expect(_selected(tester, const Key('welcome-appearance-system')), isTrue);
    expect(_selected(tester, const Key('welcome-text-default')), isTrue);
    expect(_selected(tester, const Key('welcome-motion-system')), isTrue);
    expect(
      find.descendant(
        of: find.byKey(_sheetKey),
        matching: find.text('Language & appearance'),
      ),
      findsOneWidget,
    );
    expect(find.byTooltip('Close'), findsOneWidget);

    // Appearance changes the live theme immediately and persists.
    await _tapRow(tester, const Key('welcome-appearance-dark'));
    expect(container.read(themeModeProvider), ThemeMode.dark);
    expect(
      Theme.of(
        tester.element(find.byKey(const Key('welcome-preferences-sheet'))),
      ).brightness,
      Brightness.dark,
    );
    final brandPaint = tester.widget<CustomPaint>(
      find.descendant(
        of: find.byType(PircBrandMark),
        matching: find.byType(CustomPaint),
      ),
    );
    expect(
      (brandPaint.painter! as PircBrandMarkPainter).brightness,
      Brightness.dark,
    );
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(PrefKeys.appearance), 'dark');

    // Text scale grows the live MediaQuery immediately and persists.
    await _tapRow(tester, const Key('welcome-text-larger'));
    expect(container.read(textScaleProvider), 1.3);
    expect(
      MediaQuery.textScalerOf(
        tester.element(find.byKey(const Key('welcome-preferences-sheet'))),
      ).scale(10),
      closeTo(13, 0.01),
    );
    expect(prefs.getDouble(PrefKeys.textScale), 1.3);

    // Motion changes the effective policy immediately and persists.
    await _tapRow(tester, const Key('welcome-motion-reduced'));
    expect(
      container.read(motionPreferenceProvider),
      PircMotionPreference.reduced,
    );
    expect(
      PircMotionPolicy.of(
        tester.element(find.byKey(const Key('welcome-preferences-sheet'))),
      ).level,
      PircMotionLevel.reduced,
    );
    expect(prefs.getString(PrefKeys.motion), 'reduced');

    // Language changes the whole sheet and welcome copy immediately.
    await _tapRow(tester, const Key('welcome-language-zh'));
    expect(container.read(languageProvider), 'zh-TW');
    expect(prefs.getString(PrefKeys.language), 'zh-TW');
    expect(
      find.descendant(of: find.byKey(_sheetKey), matching: find.text('語言與外觀')),
      findsOneWidget,
    );
    expect(find.text('開始使用'), findsOneWidget);
    expect(find.text('歡迎使用 pirc'), findsOneWidget);
    expect(find.byKey(const Key('welcome-preferences-sheet')), findsOneWidget);

    // Back closes the topmost sheet first, leaving welcome and the callback.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byKey(_sheetKey), findsNothing);
    expect(find.byKey(const Key('welcome-screen')), findsOneWidget);
    expect(starts, 0);
    expect(container.read(themeModeProvider), ThemeMode.dark);
    expect(container.read(textScaleProvider), 1.3);
    expect(
      container.read(motionPreferenceProvider),
      PircMotionPreference.reduced,
    );
    expect(container.read(languageProvider), 'zh-TW');

    // Reopening shows the persisted selections; close X dismisses it.
    await _openPreferences(tester);
    expect(_selected(tester, const Key('welcome-language-zh')), isTrue);
    expect(_selected(tester, const Key('welcome-appearance-dark')), isTrue);
    expect(_selected(tester, const Key('welcome-text-larger')), isTrue);
    expect(_selected(tester, const Key('welcome-motion-reduced')), isTrue);
    expect(starts, 0);
    await tester.tap(find.byTooltip('關閉'));
    await tester.pumpAndSettle();
    expect(find.byKey(_sheetKey), findsNothing);
    expect(find.byKey(const Key('welcome-screen')), findsOneWidget);
  });

  testWidgets('platform reduced motion still wins over full in preferences', (
    tester,
  ) async {
    final container = await pumpFirstRunApp(
      tester,
      WelcomeScreen(onStart: () {}),
      disableAnimations: true,
    );
    await _openPreferences(tester);
    await _tapRow(tester, const Key('welcome-motion-full'));
    expect(container.read(motionPreferenceProvider), PircMotionPreference.full);
    expect(
      PircMotionPolicy.of(
        tester.element(find.byKey(const Key('welcome-preferences-sheet'))),
      ).level,
      PircMotionLevel.reduced,
    );
    await _tapRow(tester, const Key('welcome-motion-off'));
    expect(container.read(motionPreferenceProvider), PircMotionPreference.off);
    expect(
      PircMotionPolicy.of(
        tester.element(find.byKey(const Key('welcome-preferences-sheet'))),
      ).level,
      PircMotionLevel.off,
    );
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(PrefKeys.motion), 'off');
  });

  testWidgets('welcome and preferences fit a narrow window, large text and '
      'an open keyboard without overflow', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpFirstRunApp(
      tester,
      WelcomeScreen(onStart: () {}),
      size: const Size(320, 640),
      prefs: const {PrefKeys.textScale: 1.3},
    );
    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('welcome-start')), findsOneWidget);
    expect(find.byKey(const Key('welcome-preferences')), findsOneWidget);

    await _openPreferences(tester);
    expect(tester.takeException(), isNull);
    final full = tester.getRect(find.byKey(_sheetKey));
    expect(full.width, 320);

    tester.view.viewInsets = const FakeViewPadding(bottom: 240);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final lifted = tester.getRect(find.byKey(_sheetKey));
    expect(lifted.bottom, lessThanOrEqualTo(640 - 240 + 0.01));
    expect(
      tester.getRect(find.byTooltip('Close')).bottom,
      lessThanOrEqualTo(lifted.bottom + 0.01),
    );

    await _tapRow(tester, const Key('welcome-motion-off'));
    expect(find.byKey(const Key('welcome-preferences-sheet')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('welcome and preferences expose headings, buttons and selected '
      'row semantics', (tester) async {
    final semantics = tester.ensureSemantics();
    try {
      final container = await pumpFirstRunApp(
        tester,
        WelcomeScreen(onStart: () {}),
      );
      final titleData = tester
          .getSemantics(find.text('Welcome to pirc'))
          .getSemanticsData();
      expect(titleData.flagsCollection.isHeader, isTrue);
      expect(find.bySemanticsLabel('Get started'), findsOneWidget);
      expect(find.bySemanticsLabel('Language & appearance'), findsOneWidget);

      await _openPreferences(tester);
      expect(find.semantics.byLabel('Get started'), findsNothing);
      final sheetTitle = tester
          .getSemantics(
            find.descendant(
              of: find.byKey(_sheetKey),
              matching: find.text('Language & appearance'),
            ),
          )
          .getSemanticsData();
      expect(sheetTitle.flagsCollection.isHeader, isTrue);
      final close = tester.getSemantics(find.bySemanticsLabel('Close'));
      expect(close.label, 'Close');
      expect(close.getSemanticsData().flagsCollection.isButton, isTrue);
      expect(find.bySemanticsLabel('Close'), findsOneWidget);

      final selected = tester.getSemantics(
        find.byKey(const Key('welcome-language-system')),
      );
      expect(selected.label, 'Follow the system');
      expect(
        selected.getSemanticsData().flagsCollection.isSelected,
        ui.Tristate.isTrue,
      );
      expect(
        selected.getSemanticsData().flagsCollection.isInMutuallyExclusiveGroup,
        isTrue,
      );
      expect(selected.getSemanticsData().flagsCollection.isButton, isTrue);
      expect(
        selected.getSemanticsData().hasAction(ui.SemanticsAction.tap),
        isTrue,
      );

      await _tapRow(tester, const Key('welcome-language-english'));
      expect(
        tester
            .getSemantics(find.byKey(const Key('welcome-language-english')))
            .getSemanticsData()
            .flagsCollection
            .isSelected,
        ui.Tristate.isTrue,
      );
      expect(
        tester
            .getSemantics(find.byKey(const Key('welcome-language-system')))
            .getSemanticsData()
            .flagsCollection
            .isSelected,
        ui.Tristate.isFalse,
      );
      expect(container.read(languageProvider), 'en');
    } finally {
      semantics.dispose();
    }
  });

  testWidgets('preferences sheet closes on scrim and Escape as well as close', (
    tester,
  ) async {
    await pumpFirstRunApp(tester, WelcomeScreen(onStart: () {}));
    await _openPreferences(tester);
    await tester.tapAt(const Offset(180, 40));
    await tester.pumpAndSettle();
    expect(find.byKey(_sheetKey), findsNothing);

    await _openPreferences(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byKey(_sheetKey), findsNothing);

    await _openPreferences(tester);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(find.byKey(_sheetKey), findsNothing);
    expect(find.byIcon(LucideIcons.x), findsNothing);
  });
}
