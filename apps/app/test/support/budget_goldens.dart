import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/l10n/app_localizations.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'chat_fixtures.dart';
import 'fonts.dart';
import 'harness.dart';
import 'me_fixtures.dart';
import 'work_fixtures.dart';

/// The Gateway's notices about a pot's limits, as it posts them.
enum _Notice {
  limit(
    "This pot's daily token limit has 1000 tokens left, too little for the "
    'next request. Messages wait meanwhile: raise the limit, choose another '
    'model, or take them back.',
  ),
  nearly("This pot's daily token limit is nearly used up: 12000 tokens left."),
  unpriced(
    'No price is known for this model, so the money limit cannot count it. A '
    "daily limit of 2000000 tokens was set; change it in this pot's settings.",
  );

  const _Notice(this.text);
  final String text;
}

/// A direct chat with `notice` above a message that waits for allowance.
FakeGateway _gateway(_Notice notice, bool chinese) {
  final question = chinese
      ? '幫我看看昨晚的測試為什麼失敗。'
      : 'Can you check why the nightly tests failed?';
  final fixture = ConversationFixture()
    ..unread = 0
    ..messages = [
      messageJson(
        1,
        chinese ? '昨晚有三個測試失敗。' : 'Three tests failed last night.',
        authorId: 'p-butler',
        createdAt: at(10, 58),
      ),
      messageJson(2, notice.text, authorKind: 'system', createdAt: at(10, 58)),
      messageJson(3, question, authorKind: 'user', createdAt: at(10, 59)),
    ];
  fixture.pots.first['needsYou'] = 0;
  if (chinese) (fixture.pots.first['profile'] as Map)['name'] = '管家';
  fixture.threads.firstWhere((t) => t['id'] == 't-butler')
    ..['lastMessage'] = lastJson(question, at(10, 59), authorKind: 'user')
    ..['updatedAt'] = at(10, 59)
    ..['unread'] = 0;
  final gateway = fixture.install();
  (gateway.capabilities['features']! as Map)['threadReplies'] = {
    'supported': true,
    'enabled': true,
    'version': 1,
  };
  gateway.json['GET /api/threads/t-butler/replies'] = (_) => {
    'now': at(11),
    'replies': [
      {
        'id': 'r1',
        'threadId': 't-butler',
        'potId': 'p-butler',
        'triggerMessageId': 'm3',
        'phase': 'received',
        'version': 1,
        'createdAt': at(10, 59),
        'expiresAt': at(23),
        'waiting': 'budget',
      },
    ],
  };
  return gateway;
}

Future<void> _load(WidgetTester tester, bool chinese) => tester.runAsync(
  () => chinese ? loadGoldenFonts(textFont: cjkGoldenFont) : loadGoldenFonts(),
);

void runBudgetGoldens({bool chinese = false}) {
  final language = chinese ? '_zh' : '';
  for (final width in const [375.0, 1300.0]) {
    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      final size = '${width.toInt()}_${mode.name}';
      for (final notice in _Notice.values) {
        final name = 'budget_${notice.name}${language}_$size';
        appTest(name, (tester) async {
          await _load(tester, chinese);
          final container = await pumpApp(
            tester,
            gateway: _gateway(notice, chinese),
            width: width,
            height: goldenHeight(width),
            location: '/chat?open=pot:p-butler',
            overrides: [clockProvider.overrideWithValue(() => fixedNow)],
            reduceMotion: true,
          );
          container.read(themeModeProvider.notifier).select(mode);
          if (chinese) {
            container.read(languageProvider.notifier).select('zh-TW');
          }
          await tester.pump(const Duration(milliseconds: 300));
          await tester.pumpAndSettle();
          final l10n = AppLocalizations.of(
            tester.element(find.byKey(const ValueKey('thread-send'))),
          );
          expect(find.textContaining(l10n.threadWaitingBudget), findsOneWidget);
          expect(find.text(l10n.threadTakeBack), findsOneWidget);
          await expectLater(
            find.byType(MaterialApp),
            matchesGoldenFile('goldens/$name.png'),
          );
        });
      }
      final name = 'budget_usage${language}_$size';
      appTest(name, (tester) async {
        await _load(tester, chinese);
        final fixture = MeFixture.e28()
          ..unpriced = 'gpt-5'
          ..estimated = 'claude-sonnet';
        final container = await pumpApp(
          tester,
          gateway: fixture.install(),
          width: width,
          height: goldenHeight(width),
          location: '/me',
          overrides: [clockProvider.overrideWithValue(() => fixedNow)],
          reduceMotion: true,
        );
        container.read(themeModeProvider.notifier).select(mode);
        if (chinese) container.read(languageProvider.notifier).select('zh-TW');
        await tester.pumpAndSettle();
        final l10n = AppLocalizations.of(tester.element(find.byType(StatGrid)));
        final note = find.text(l10n.meEstimatedCounts);
        await tester.scrollUntilVisible(
          note,
          200,
          scrollable: find
              .ancestor(
                of: find.byType(StatGrid),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        await Scrollable.ensureVisible(tester.element(note), alignment: 0.8);
        await tester.pumpAndSettle();
        expect(find.text(l10n.meNoPriceKnown('GPT-5')), findsOneWidget);
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/$name.png'),
        );
      });
    }
  }
}
