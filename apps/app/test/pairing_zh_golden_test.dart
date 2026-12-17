@Tags(['golden'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/platform/scanner.dart';
import 'package:pirc_app/src/preferences.dart';

import 'support/fonts.dart';
import 'support/harness.dart';

/// The compact zh-TW pairing page at large text with the keyboard open and a
/// scanner available: the real link field, scanner and Pair stay readable
/// above the keyboard in both themes.
void main() {
  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    appTest('pairing zh keyboard large ${mode.name}', (tester) async {
      await tester.runAsync(() => loadGoldenFonts(textFont: cjkGoldenFont));
      final container = await pumpApp(
        tester,
        gateway: FakeGateway(),
        saved: Saved.unpaired(),
        width: 375,
        height: 667,
        scanner: FakeScanner(),
        reduceMotion: true,
      );
      container.read(languageProvider.notifier).select('zh-TW');
      container.read(themeModeProvider.notifier).select(mode);
      container.read(textScaleProvider.notifier).select(1.3);
      await tester.pumpAndSettle();

      tester.view.viewInsets = const FakeViewPadding(bottom: 280);
      addTearDown(tester.view.resetViewInsets);
      final field = find.byKey(const Key('pairing-link'));
      await tester.tap(field);
      await tester.enterText(field, 'pirc://pair?url=https://…');
      await tester.pump();
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();

      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/pairing_zh_keyboard_large_${mode.name}.png'),
      );
    });
  }
}
