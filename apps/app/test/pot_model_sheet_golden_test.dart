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

const _models = [
  {'provider': 'openai', 'id': 'gpt-5', 'name': 'GPT-5'},
  {'provider': 'local', 'id': 'qwen', 'name': 'Qwen3 Coder 30B'},
  {'provider': 'local', 'id': 'small', 'name': 'Small'},
];

/// A pot's settings with the sheet of its first fallback open: the model in
/// use is marked and the fallback can be removed. The CJK font covers both
/// languages.
void main() {
  for (final language in ['en', 'zh-TW']) {
    for (final width in [375.0, 1300.0]) {
      for (final mode in [ThemeMode.light, ThemeMode.dark]) {
        final name =
            'pot_model_sheet_${language.split('-').first}_'
            '${width.toInt()}_${mode.name}';
        appTest(name, (tester) async {
          await tester.runAsync(() => loadGoldenFonts(textFont: cjkGoldenFont));
          final fixture = PotProfileFixture();
          fixture.pot = {
            ...fixture.pot,
            'models': {
              'main': {'provider': 'openai', 'model': 'gpt-5'},
              'fallbacks': [
                {'provider': 'local', 'model': 'qwen'},
              ],
              'thinking': 'medium',
              'thinkingAuto': true,
              'workModels': <Object?>[],
            },
          };
          final gateway = fixture.install();
          gateway.json['GET /api/models'] = (_) => {'models': _models};
          final container = await pumpApp(
            tester,
            gateway: gateway,
            width: width,
            height: goldenHeight(width),
            location: '/chat?open=settings:p-butler&section=models',
            reduceMotion: true,
            saved: Saved(
              prefs: {
                PrefKeys.gatewayUrl: 'https://gateway.test/',
                PrefKeys.language: language,
              },
            ),
            overrides: [clockProvider.overrideWithValue(() => fixedNow)],
          );
          container.read(themeModeProvider.notifier).select(mode);
          await tester.pumpAndSettle();
          final row = find.byKey(const ValueKey('fallback-0'));
          await tester.ensureVisible(row);
          await tester.pumpAndSettle();
          await tester.tap(row);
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
