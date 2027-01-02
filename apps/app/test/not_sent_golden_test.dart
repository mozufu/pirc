@Tags(['golden'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/preferences.dart';

import 'support/chat_fixtures.dart';
import 'support/fonts.dart';
import 'support/harness.dart';
import 'support/work_fixtures.dart';

/// A direct chat in which a stop met two messages: the pot had the first, and
/// not the second.
FakeGateway _gateway(bool chinese) {
  final second = chinese ? '順便整理一下紀錄。' : 'And tidy up the notes, please.';
  final fixture = ConversationFixture()
    ..unread = 0
    ..messages = [
      messageJson(
        1,
        chinese ? '幫我寫這週的報告。' : 'Write the report of this week.',
        authorKind: 'user',
        createdAt: at(10, 57),
      ),
      messageJson(2, second, authorKind: 'user', createdAt: at(10, 58)),
      messageJson(
        3,
        "You stopped Butler's reply.",
        authorKind: 'system',
        createdAt: at(10, 59),
      ),
    ];
  fixture.pots.first['needsYou'] = 0;
  final gateway = fixture.install();
  (gateway.capabilities['features']! as Map)['threadReplies'] = {
    'supported': true,
    'enabled': true,
    'version': 1,
  };
  Map<String, Object?> reply(String id, String message) => {
    'id': id,
    'threadId': 't-butler',
    'potId': 'p-butler',
    'triggerMessageId': message,
    'phase': 'stopped',
    'version': 3,
    'createdAt': at(10, 58),
    'settledAt': at(10, 59),
  };
  gateway.json['GET /api/threads/t-butler/replies'] = (_) => {
    'now': at(11),
    'replies': [
      reply('r1', 'm1'),
      {...reply('r2', 'm2'), 'notSent': true},
    ],
  };
  return gateway;
}

void main() {
  for (final chinese in [false, true]) {
    for (final width in const [375.0, 700.0, 1000.0, 1300.0]) {
      for (final mode in [ThemeMode.light, ThemeMode.dark]) {
        final name =
            'chat_not_sent_${width.toInt()}_${mode.name}${chinese ? '_zh' : ''}';
        appTest(name, (tester) async {
          await tester.runAsync(() => loadGoldenFonts(textFont: cjkGoldenFont));
          final container = await pumpApp(
            tester,
            gateway: _gateway(chinese),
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
          await expectLater(
            find.byType(MaterialApp),
            matchesGoldenFile('goldens/$name.png'),
          );
        });
      }
    }
  }
}
