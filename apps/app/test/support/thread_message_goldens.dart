import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/preferences.dart';

import 'activity_fixtures.dart';
import 'chat_fixtures.dart';
import 'fonts.dart';
import 'harness.dart';
import 'work_fixtures.dart';

/// The pictures of a thread's messages. One language for each test file: the
/// fonts stay loaded.
void runThreadMessageGoldens({required bool chinese}) {
  for (final (width, mode) in [
    (375.0, ThemeMode.light),
    (375.0, ThemeMode.dark),
    (1300.0, ThemeMode.light),
    (1300.0, ThemeMode.dark),
  ]) {
    final suffix = '${chinese ? '_zh' : ''}_${width.toInt()}_${mode.name}';
    appTest('thread cut answer$suffix', (tester) async {
      await tester.runAsync(
        () => chinese
            ? loadGoldenFonts(textFont: cjkGoldenFont)
            : loadGoldenFonts(),
      );
      final answer = chinese
          ? '夜間測試有三個失敗，以下是每一項的紀錄。'
          : 'The nightly run had three failures. Here is each one in turn.';
      final fixture = ConversationFixture()
        ..messages = [
          messageJson(
            1,
            chinese ? '把夜間測試的紀錄給我。' : 'Give me the log of the nightly.',
            authorKind: 'user',
            createdAt: at(8, 58),
          ),
          messageJson(2, answer, authorId: 'p-butler')..['cut'] = true,
        ];
      final gateway = fixture.install();
      gateway.json['GET /api/threads/t-butler/messages/m2/full'] = (_) => {
        'body':
            '$answer\n\n1. upload_test: timeout\n2. sync_test: assertion\n'
            '3. golden_test: 2 px',
      };
      final container = await pumpApp(
        tester,
        gateway: gateway,
        width: width,
        height: goldenHeight(width),
        location: '/chat?open=t-butler',
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
        reduceMotion: true,
      );
      container.read(themeModeProvider.notifier).select(mode);
      if (chinese) container.read(languageProvider.notifier).select('zh-TW');
      await tester.pumpAndSettle();
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/thread_cut$suffix.png'),
      );
      await tester.tap(find.byKey(const ValueKey('open-full-m2')));
      await tester.pumpAndSettle();
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/thread_cut_full$suffix.png'),
      );
    });
  }

  for (final (width, mode) in [
    (375.0, ThemeMode.light),
    (375.0, ThemeMode.dark),
    (1300.0, ThemeMode.light),
    (1300.0, ThemeMode.dark),
  ]) {
    final suffix = '${chinese ? '_zh' : ''}_${width.toInt()}_${mode.name}';
    appTest('activity older page failed$suffix', (tester) async {
      await tester.runAsync(
        () => chinese
            ? loadGoldenFonts(textFont: cjkGoldenFont)
            : loadGoldenFonts(),
      );
      final gateway = ActivityFixture().install();
      gateway.json['GET /api/activity'] = (request) =>
          request.query['before'] == null
          ? {
              'activity': [
                activityJson(
                  'x1',
                  'review',
                  'p-butler',
                  chinese ? '檢查了自己的工作' : 'Looked at its duties',
                  at(9),
                ),
              ],
              'nextBefore': 'x1',
            }
          : apiError(503, 'unavailable', 'The database is busy');
      final container = await pumpApp(
        tester,
        gateway: gateway,
        width: width,
        height: goldenHeight(width),
        location: '/activity?kind=review',
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
        reduceMotion: true,
      );
      container.read(themeModeProvider.notifier).select(mode);
      if (chinese) container.read(languageProvider.notifier).select('zh-TW');
      await tester.pumpAndSettle();
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/activity_older_failed$suffix.png'),
      );
    });
  }

  for (final (width, mode) in [
    (375.0, ThemeMode.light),
    (375.0, ThemeMode.dark),
    (1300.0, ThemeMode.light),
    (1300.0, ThemeMode.dark),
  ]) {
    final suffix = '${chinese ? '_zh' : ''}_${width.toInt()}_${mode.name}';
    appTest('activity shared notice$suffix', (tester) async {
      await tester.runAsync(
        () => chinese
            ? loadGoldenFonts(textFont: cjkGoldenFont)
            : loadGoldenFonts(),
      );
      final long = chinese
          ? '三個失敗都是逾時：上傳、同步和圖片比對。' * 5
          : 'All three failures are timeouts: upload, sync and golden. ' * 3;
      final fixture = ActivityFixture();
      fixture.notifications = [
        {
          'id': 'n9',
          'eventId': 'ev9',
          'sourceKind': 'session',
          'sourceRef': 's-nightly',
          'condition': 'run_failed',
          'observations': [
            {
              'potId': 'p-butler',
              'potName': 'Butler',
              'note': chinese ? '夜間測試失敗了' : 'The nightly failed',
              'createdAt': at(9),
            },
            {
              'potId': 'p-tester',
              'potName': 'Tester',
              'note': long,
              'createdAt': at(9),
            },
          ],
          'state': 'open',
          'createdAt': at(9),
          'updatedAt': at(9),
        },
      ];
      final container = await pumpApp(
        tester,
        gateway: fixture.install(),
        width: width,
        height: goldenHeight(width),
        location: '/activity',
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
        reduceMotion: true,
      );
      container.read(themeModeProvider.notifier).select(mode);
      if (chinese) container.read(languageProvider.notifier).select('zh-TW');
      await tester.pumpAndSettle();
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/activity_notes$suffix.png'),
      );
      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('note-n9-p-tester')),
          matching: find.byType(TextButton),
        ),
      );
      await tester.pumpAndSettle();
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/activity_notes_whole$suffix.png'),
      );
    });
  }
}
