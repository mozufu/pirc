@Tags(['golden'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/preferences.dart';

import 'support/chat_fixtures.dart';
import 'support/fonts.dart';
import 'support/harness.dart';
import 'support/work_fixtures.dart';

/// Step 1 of a new pot, scrolled to the length of its answers. The CJK font
/// covers both languages.
void main() {
  for (final language in ['en', 'zh-TW']) {
    for (final width in goldenWidths) {
      for (final mode in [ThemeMode.light, ThemeMode.dark]) {
        final name =
            'pot_answers_${language.split('-').first}_'
            '${width.toInt()}_${mode.name}';
        appTest(name, (tester) async {
          await tester.runAsync(() => loadGoldenFonts(textFont: cjkGoldenFont));
          final gateway = GroupFixture().install()
            ..capabilities = capabilitiesJson(potAnswerLength: true);
          final container = await pumpApp(
            tester,
            gateway: gateway,
            saved: Saved(
              prefs: {
                PrefKeys.gatewayUrl: 'https://gateway.test/',
                PrefKeys.language: language,
              },
            ),
            width: width,
            height: goldenHeight(width),
            location: '/chat?open=new-pot',
            overrides: [clockProvider.overrideWithValue(() => fixedNow)],
            reduceMotion: true,
          );
          container.read(themeModeProvider.notifier).select(mode);
          await tester.pumpAndSettle();
          final chip = find.byKey(const ValueKey('answers-normal'));
          await tester.ensureVisible(chip);
          await tester.pumpAndSettle();
          await tester.tap(chip);
          await tester.pumpAndSettle();
          await expectLater(
            find.byType(MaterialApp),
            matchesGoldenFile('goldens/$name.png'),
          );
        });
      }
    }
  }
}
