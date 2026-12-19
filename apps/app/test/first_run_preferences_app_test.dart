import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_app/src/first_run/onboarding_avatar.dart';
import 'package:pirc_app/src/first_run/welcome_screen.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/harness.dart';

const _sheetKey = ValueKey<String>('pirc-sheet');

Future<void> _openPreferences(WidgetTester tester) async {
  final button = find.byKey(const Key('welcome-preferences'));
  await tester.ensureVisible(button);
  await tester.pumpAndSettle();
  await tester.tap(button);
  await tester.pumpAndSettle();
  expect(find.byKey(_sheetKey), findsOneWidget);
}

Future<void> _tapRow(WidgetTester tester, Key key) async {
  final finder = find.byKey(key);
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

BoxDecoration _sheetDecoration(WidgetTester tester) =>
    tester.widget<DecoratedBox>(find.byKey(_sheetKey)).decoration
        as BoxDecoration;

Color? _barrierWidgetColor(WidgetTester tester) {
  final colors = tester
      .widgetList<ModalBarrier>(find.byType(ModalBarrier))
      .map((barrier) => barrier.color)
      .whereType<Color>()
      .where((color) => color.a > 0)
      .toList();
  expect(colors, hasLength(1));
  return colors.single;
}

double? _sheetOpacity(WidgetTester tester) {
  final opacities = find.ancestor(
    of: find.byKey(_sheetKey),
    matching: find.byType(Opacity),
  );
  if (opacities.evaluate().isEmpty) return null;
  return tester.widget<Opacity>(opacities.first).opacity;
}

ModalRoute<dynamic> _sheetRoute(WidgetTester tester) =>
    ModalRoute.of(tester.element(find.byKey(_sheetKey)))!;

void main() {
  appTest('real app: preferences changes update the open sheet, title, scrim '
      'and closing motion immediately', (tester) async {
    final container = await pumpApp(
      tester,
      gateway: FakeGateway(),
      saved: Saved.fresh(),
      width: 375,
      height: 812,
    );
    expect(find.byType(WelcomeScreen), findsOneWidget);
    expect(
      find.text('Chat with your pots and track their work.'),
      findsOneWidget,
    );
    await _openPreferences(tester);

    final light = PircTheme.colors(Brightness.light);
    final dark = PircTheme.colors(Brightness.dark);
    expect(_sheetDecoration(tester).color, light['surface.layer']);
    expect(_sheetRoute(tester).barrierColor, light['scrim']);
    expect(_barrierWidgetColor(tester), light['scrim']);

    // Theme change reaches the open sheet surface, title, close button and
    // scrim immediately, not only after it closes and reopens.
    await _tapRow(tester, const Key('welcome-appearance-dark'));
    expect(container.read(themeModeProvider), ThemeMode.dark);
    final sheetContext = tester.element(
      find.byKey(const Key('welcome-preferences-sheet')),
    );
    expect(Theme.of(sheetContext).brightness, Brightness.dark);
    expect(_sheetDecoration(tester).color, dark['surface.layer']);
    expect(
      find.descendant(
        of: find.byKey(_sheetKey),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is ColoredBox && widget.color == dark['surface.grouped'],
        ),
      ),
      findsOneWidget,
    );
    final sheetTitle = tester.widget<Text>(
      find.descendant(
        of: find.byKey(_sheetKey),
        matching: find.text('Language & appearance'),
      ),
    );
    expect(sheetTitle.style?.color, dark['text.primary']);
    final closeIcon = tester.widget<Icon>(
      find.descendant(
        of: find.byTooltip('Close'),
        matching: find.byIcon(LucideIcons.x),
      ),
    );
    expect(closeIcon.color, dark['text.secondary']);
    expect(_sheetRoute(tester).barrierColor, dark['scrim']);
    expect(_barrierWidgetColor(tester), dark['scrim']);
    expect(find.byType(OnboardingAvatar), findsOneWidget);
    expect(
      tester.widget<OnboardingAvatar>(find.byType(OnboardingAvatar)).mood,
      OnboardingMood.idle,
    );
    expect(
      tester
          .widget<PircPotAvatar>(
            find.descendant(
              of: find.byType(OnboardingAvatar),
              matching: find.byType(PircPotAvatar),
            ),
          )
          .surface,
      PotSurface.profile,
    );

    // Language change rebuilds the open sheet's title, rows and welcome
    // chrome immediately.
    await _tapRow(tester, const Key('welcome-language-zh'));
    expect(container.read(languageProvider), 'zh-TW');
    expect(
      find.descendant(of: find.byKey(_sheetKey), matching: find.text('語言與外觀')),
      findsOneWidget,
    );
    expect(find.text('Language & appearance'), findsNothing);
    expect(find.text('開始使用'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const Key('welcome-preferences-sheet')),
        matching: find.text('動態效果'),
      ),
      findsOneWidget,
    );
    final route = _sheetRoute(tester);
    expect(route.reverseTransitionDuration, PircMotion.exit);

    // Reduced motion updates the open route to the 150 ms fade, then off
    // updates it to zero and closes without a fade or slide.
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
    expect(_sheetRoute(tester).reverseTransitionDuration, PircMotion.fast);
    await _tapRow(tester, const Key('welcome-motion-off'));
    expect(container.read(motionPreferenceProvider), PircMotionPreference.off);
    expect(
      PircMotionPolicy.of(
        tester.element(find.byKey(const Key('welcome-preferences-sheet'))),
      ).level,
      PircMotionLevel.off,
    );
    expect(_sheetRoute(tester).reverseTransitionDuration, Duration.zero);
    expect(_sheetRoute(tester).transitionDuration, Duration.zero);
    expect(_sheetOpacity(tester), 1);
    expect(
      find.ancestor(
        of: find.byKey(_sheetKey),
        matching: find.byType(FractionalTranslation),
      ),
      findsNothing,
    );
    await tester.tap(find.byTooltip('關閉'));
    await tester.pump();
    expect(find.byKey(_sheetKey), findsNothing);
  });

  appTest('real app: platform reduced motion keeps the 150 ms fade, full '
      'cannot override it and off still closes instantly', (tester) async {
    final container = await pumpApp(
      tester,
      gateway: FakeGateway(),
      saved: Saved.fresh(),
      width: 375,
      height: 812,
      reduceMotion: true,
    );
    expect(find.byType(WelcomeScreen), findsOneWidget);
    final button = find.byKey(const Key('welcome-preferences'));
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 75));
    expect(find.byKey(_sheetKey), findsOneWidget);
    expect(_sheetOpacity(tester), closeTo(0.5, 0.1));
    expect(
      find.ancestor(
        of: find.byKey(_sheetKey),
        matching: find.byType(FractionalTranslation),
      ),
      findsNothing,
    );
    await tester.pumpAndSettle();
    expect(_sheetOpacity(tester), 1);
    expect(
      PircMotionPolicy.of(
        tester.element(find.byKey(const Key('welcome-preferences-sheet'))),
      ).level,
      PircMotionLevel.reduced,
    );

    // Full is still limited by the platform's reduced-motion setting.
    await _tapRow(tester, const Key('welcome-motion-full'));
    expect(container.read(motionPreferenceProvider), PircMotionPreference.full);
    expect(
      PircMotionPolicy.of(
        tester.element(find.byKey(const Key('welcome-preferences-sheet'))),
      ).level,
      PircMotionLevel.reduced,
    );
    expect(_sheetRoute(tester).reverseTransitionDuration, PircMotion.fast);

    // Closing uses the 150 ms linear fade without displacement.
    await tester.tap(find.byTooltip('Close'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 75));
    expect(find.byKey(_sheetKey), findsOneWidget);
    expect(_sheetOpacity(tester), closeTo(0.5, 0.15));
    expect(
      find.ancestor(
        of: find.byKey(_sheetKey),
        matching: find.byType(FractionalTranslation),
      ),
      findsNothing,
    );
    await tester.pump(const Duration(milliseconds: 85));
    await tester.pump();
    expect(find.byKey(_sheetKey), findsNothing);

    // Off is lower than the system's reduced limit, so it closes at once.
    await _openPreferences(tester);
    await _tapRow(tester, const Key('welcome-motion-off'));
    expect(container.read(motionPreferenceProvider), PircMotionPreference.off);
    expect(
      PircMotionPolicy.of(
        tester.element(find.byKey(const Key('welcome-preferences-sheet'))),
      ).level,
      PircMotionLevel.off,
    );
    expect(_sheetRoute(tester).reverseTransitionDuration, Duration.zero);
    await tester.tap(find.byTooltip('Close'));
    await tester.pump();
    expect(find.byKey(_sheetKey), findsNothing);
  });
}
