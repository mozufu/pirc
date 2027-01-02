@Tags(['golden'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/preferences.dart';

import 'support/fonts.dart';
import 'support/harness.dart';
import 'support/host_folders.dart';
import 'support/session_fixture.dart';
import 'support/work_fixtures.dart';

/// A folder of the host for a conversation (P90): the agent's question, the
/// form with its choice open, a refusal, and a folder that waits for the next
/// message.
void main() {
  for (final language in ['en', 'zh-TW']) {
    for (final width in goldenWidths) {
      for (final theme in [ThemeMode.light, ThemeMode.dark]) {
        final name =
            '${language == 'en' ? 'en' : 'zh'}_${width.toInt()}_${theme.name}';
        appTest('add a folder $name', (tester) async {
          final session = FixtureSession('joined-mid-stream.json');
          session.snapshot['run'] = {'id': 'r1', 'status': 'waiting_input'};
          session.snapshot['interactions'] = [
            {
              'id': 'q1',
              'kind': 'confirm',
              'runnerEpoch': 1,
              'status': 'pending',
              'expiresAt': fixedNow
                  .add(const Duration(minutes: 14))
                  .millisecondsSinceEpoch,
              'request': {
                'title': 'Add this folder to the conversation?',
                'message':
                    'The agent asks to read and change the files in '
                    '~/Documents/photos 2026\n\n'
                    'Reason: The pictures you want sorted are there.\n\n'
                    'It opens with your next message. You can remove it in '
                    'the conversation at any time.',
              },
            },
          ];
          final gateway = WorkFixture().install(session.install());
          FakeHostFolders(gateway);
          var added = false;
          final grants = '/api/sessions/${session.id}/grants';
          gateway.json['GET $grants'] = (_) => {
            'grantsEnabled': true,
            'grantsFrom': 'home',
            'effectiveAccess': {
              'appliesNextMessage': added,
              'grants': [
                {'grantId': 'a', 'path': '/home/me/notes', 'effective': 'read'},
                if (added)
                  {
                    'grantId': 'b',
                    'path': '/home/me/Documents',
                    'effective': 'write',
                  },
              ],
            },
          };
          gateway.json['POST $grants'] = (_) {
            added = true;
            return reply(403, {
              'error': {
                'code': 'folder_too_wide',
                'message': 'This folder holds more than can be given',
              },
            });
          };
          await tester.runAsync(() => loadGoldenFonts(textFont: cjkGoldenFont));
          final container = await pumpApp(
            tester,
            gateway: gateway,
            location: '/work?open=${session.id}',
            width: width,
            height: goldenHeight(width),
            reduceMotion: true,
            overrides: [clockProvider.overrideWithValue(() => fixedNow)],
          );
          container.read(themeModeProvider.notifier).select(theme);
          container.read(languageProvider.notifier).select(language);
          await tester.pumpAndSettle();

          Future<void> image(String step) => expectLater(
            find.byType(MaterialApp),
            matchesGoldenFile('goldens/add_folder_${step}_$name.png'),
          );
          await image('question');

          await tester.tap(find.byKey(const Key('environment-line')));
          await tester.pumpAndSettle();
          final add = find.text(language == 'en' ? 'Add a folder' : '加入資料夾');
          await tester.ensureVisible(add);
          await tester.tap(add);
          await tester.pumpAndSettle();
          await tester.enterText(find.byKey(const Key('grant-path')), '~');
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const Key('grant-access')));
          await tester.pumpAndSettle();
          await image('choice');
          await tester.tap(
            find.text(language == 'en' ? 'May write' : '可以修改').last,
          );
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('grant-save')));
          await tester.pumpAndSettle();
          await image('refused');

          gateway.json['POST $grants'] = (_) => <String, Object?>{};
          await tester.tap(find.byKey(const ValueKey('grant-save')));
          await tester.pumpAndSettle();
          await image('waiting');
        }, tags: 'golden');
      }
    }
  }
}
