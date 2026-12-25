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

const _provider = 'oauth:openai-codex';

/// "Using ChatGPT plan" in the model sheet of a new conversation, closed and
/// with its model list open, and in a pot's models. The CJK font covers both
/// languages.
void main() {
  for (final place in ['sheet', 'list', 'pot']) {
    for (final (language, width) in [
      ('zh-TW', 375.0),
      ('en', 375.0),
      ('zh-TW', 1300.0),
    ]) {
      for (final mode in [ThemeMode.light, ThemeMode.dark]) {
        final name =
            'chatgpt_plan_${place}_${language.split('-').first}_'
            '${width.toInt()}_${mode.name}';
        appTest(name, (tester) async {
          await tester.runAsync(() => loadGoldenFonts(textFont: cjkGoldenFont));
          final fixture = PotProfileFixture();
          fixture.pot = {
            ...fixture.pot,
            'models': {
              'main': {'provider': _provider, 'model': 'gpt-x'},
              'fallbacks': <Object?>[],
              'thinking': 'medium',
              'thinkingAuto': true,
              'workModels': <Object?>[],
            },
          };
          final gateway = fixture.install();
          gateway.json['GET /api/models'] = (_) => {
            'models': [
              {'provider': _provider, 'id': 'gpt-x', 'name': 'GPT-X'},
              {'provider': 'local', 'id': 'qwen', 'name': 'Qwen3 Coder 30B'},
            ],
            'defaultModel': {'provider': _provider, 'id': 'gpt-x'},
          };
          final container = await pumpApp(
            tester,
            gateway: gateway,
            width: width,
            height: goldenHeight(width),
            location: place == 'pot'
                ? '/chat?open=settings:p-butler&section=models'
                : '/work?open=new',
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
          if (place != 'pot') {
            await tester.tap(find.byKey(const Key('new-conversation-field')));
            await tester.pumpAndSettle();
            await tester.tap(find.byKey(const Key('new-conversation-model')));
            await tester.pumpAndSettle();
          }
          if (place == 'list') {
            // The sheet's row; the composer's button has the same words.
            await tester.tap(
              find.ancestor(
                of: find.text(language == 'en' ? 'Default model' : '預設模型'),
                matching: find.byType(ListTile),
              ),
            );
            await tester.pumpAndSettle();
          }
          await expectLater(
            find.byType(MaterialApp),
            matchesGoldenFile('goldens/$name.png'),
          );
        });
      }
    }
  }
}
