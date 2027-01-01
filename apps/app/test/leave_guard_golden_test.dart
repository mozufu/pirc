@Tags(['golden'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_app/src/router.dart';

import 'support/chat_fixtures.dart';
import 'support/fonts.dart';
import 'support/harness.dart';
import 'support/work_fixtures.dart';

/// The question on leaving a form: with something to save in pot settings,
/// without in New group. One font for the file, as fonts are per test file.
void main() {
  for (final (width, language) in [
    for (final width in goldenWidths) (width, 'en'),
    (375.0, 'zh-TW'),
  ]) {
    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      for (final (name, location, field) in [
        ('leave', '/chat?open=settings:p-butler', 'pot-name'),
        if (width == 375) ('leave_new', '/chat?open=new-group', 'group-name'),
      ]) {
        final picture = '${name}_${language}_${width.toInt()}_${mode.name}';
        appTest(picture, (tester) async {
          await tester.runAsync(() => loadGoldenFonts(textFont: cjkGoldenFont));
          final container = await pumpApp(
            tester,
            gateway: PotProfileFixture().install(),
            width: width,
            height: goldenHeight(width),
            location: location,
            overrides: [clockProvider.overrideWithValue(() => fixedNow)],
            reduceMotion: true,
          );
          container.read(themeModeProvider.notifier).select(mode);
          container.read(languageProvider.notifier).select(language);
          await tester.pumpAndSettle();
          await tester.enterText(find.byKey(ValueKey(field)), 'Butler II');
          await tester.pumpAndSettle();
          container.read(routerProvider).go('/work');
          await tester.pumpAndSettle();
          await expectLater(
            find.byType(MaterialApp),
            matchesGoldenFile('goldens/$picture.png'),
          );
        });
      }
    }
  }
}
