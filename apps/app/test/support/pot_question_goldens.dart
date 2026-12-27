import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/preferences.dart';

import 'chat_fixtures.dart';
import 'fonts.dart';
import 'harness.dart';
import 'work_fixtures.dart';

/// A pot's question in its chat: one choice, several choices and free text,
/// phone and wide, light and dark; in Traditional Chinese on a phone.
void potQuestionGoldens({required bool chinese}) {
  final texts = chinese
      ? (
          ask: '請執行每晚測試。',
          one: '要測試哪一個分支？',
          several: '要重跑哪些測試？',
          failures: ['登入流程', '同步', '通知'],
          free: '發布說明要寫什麼？',
          pot: '管家',
          ended: '要通知誰？',
        )
      : (
          ask: 'Run the nightly tests, please.',
          one: 'Which branch should I test?',
          several: 'Which tests should I run again?',
          failures: ['Sign-in', 'Sync', 'Notifications'],
          free: 'What should the release note say?',
          pot: 'Butler',
          ended: 'Who should hear about it?',
        );
  final kinds = <String, (String, Map<String, Object?>)>{
    'one': (
      'select',
      {
        'title': texts.one,
        'options': ['main', 'dev'],
      },
    ),
    'several': (
      'select',
      {'title': texts.several, 'options': texts.failures, 'multiple': true},
    ),
    'text': ('input', {'title': texts.free}),
  };
  for (final MapEntry(key: kind, value: (type, request)) in kinds.entries) {
    for (final width in chinese ? const [375.0] : const [375.0, 1300.0]) {
      for (final mode in [ThemeMode.light, ThemeMode.dark]) {
        final language = chinese ? 'zh' : 'en';
        final name =
            'pot_question_${kind}_${language}_${width.toInt()}_${mode.name}';
        appTest(name, (tester) async {
          await tester.runAsync(
            () => chinese
                ? loadGoldenFonts(textFont: cjkGoldenFont)
                : loadGoldenFonts(),
          );
          Map<String, Object?> card(
            int seq,
            String id,
            String type,
            Map<String, Object?> request,
            String status,
          ) => messageJson(
            seq,
            '${request['title']}',
            authorKind: 'system',
            card: {
              'kind': 'question',
              'sessionId': 's-pot',
              'interaction': {
                'id': id,
                'runnerEpoch': 2,
                'kind': type,
                'status': status,
                'request': request,
                'expiresAt': fixedNow
                    .add(const Duration(hours: 23))
                    .millisecondsSinceEpoch,
              },
            },
          );
          final fixture = ConversationFixture()
            ..messages = [
              messageJson(1, texts.ask, authorKind: 'user'),
              card(2, 'q0', 'input', {'title': texts.ended}, 'expired'),
              card(3, 'q1', type, request, 'pending'),
            ];
          (fixture.pots.first['profile'] as Map)['name'] = texts.pot;
          final container = await pumpApp(
            tester,
            gateway: fixture.install(),
            location: '/chat?open=pot:p-butler',
            width: width,
            height: goldenHeight(width),
            reduceMotion: true,
            overrides: [clockProvider.overrideWithValue(() => fixedNow)],
          );
          if (chinese) {
            container.read(languageProvider.notifier).select('zh-TW');
          }
          container.read(themeModeProvider.notifier).select(mode);
          await tester.pumpAndSettle();
          // One choice is tapped so the selected state shows.
          if (kind != 'text') {
            await tester.tap(
              find.text(kind == 'one' ? 'main' : texts.failures.first),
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
