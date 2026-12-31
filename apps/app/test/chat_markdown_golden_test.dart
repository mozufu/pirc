@Tags(['golden'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/chat_fixtures.dart';
import 'support/fonts.dart';
import 'support/harness.dart';
import 'support/work_fixtures.dart';

const _words = {
  'en': (
    ask: 'How is the release? Notes: https://a.example/notes',
    plan:
        '## Release today\n\nThe **new build** is ready, see [the report]'
        '(https://a.example/r).\n\n- `make all` passed\n- *One* page is left\n'
        '  1. Check the words\n  2. Send it',
    table:
        '| Part | Tests | State |\n| - | -: | - |\n| Gateway | 412 | done |\n'
        '| **App** | 1,630 | running |\n\nThat is \$x^2 + 1\$ more than before.',
    code:
        'Run this:\n\n```sh\ncargo test --locked -p pirc-gateway --all-targets\n```',
  ),
  'zh': (
    ask: '發版的進度如何？說明在 https://a.example/notes',
    plan:
        '## 今天發版\n\n**新的版本**好了，請看[報告](https://a.example/r)。\n\n'
        '- `make all` 通過\n- 還剩*一頁*\n  1. 檢查文字\n  2. 寄出',
    table:
        '| 部分 | 測試 | 狀態 |\n| - | -: | - |\n| 伺服器 | 412 | 完成 |\n'
        '| **應用程式** | 1,630 | 進行中 |\n\n比之前多 \$x^2 + 1\$ 個。',
    code:
        '執行這個：\n\n```sh\ncargo test --locked -p pirc-gateway --all-targets\n```',
  ),
};

void main() {
  for (final MapEntry(key: language, value: words) in _words.entries) {
    for (final width in goldenWidths) {
      for (final mode in [ThemeMode.light, ThemeMode.dark]) {
        final name = 'chat_markdown_${language}_${width.toInt()}_${mode.name}';
        appTest(name, (tester) async {
          await tester.runAsync(loadGoldenFonts);
          final fixture = ConversationFixture()
            ..messages = [
              messageJson(1, words.ask, authorKind: 'user'),
              messageJson(2, words.plan, authorId: 'p-butler'),
              messageJson(3, words.table, authorId: 'p-butler'),
              messageJson(4, words.code, authorId: 'p-butler'),
            ];
          final container = await pumpApp(
            tester,
            gateway: fixture.install(),
            width: width,
            height: 1000,
            location: '/chat?open=pot:p-butler',
            overrides: [clockProvider.overrideWithValue(() => fixedNow)],
            reduceMotion: true,
          );
          container.read(themeModeProvider.notifier).select(mode);
          if (language == 'zh') {
            container.read(languageProvider.notifier).select('zh-TW');
          }
          await tester.pumpAndSettle();
          expect(find.byType(Bubble), findsNWidgets(4));
          await expectLater(
            find.byType(MaterialApp),
            matchesGoldenFile('goldens/$name.png'),
          );
        });
      }
    }
  }
}
