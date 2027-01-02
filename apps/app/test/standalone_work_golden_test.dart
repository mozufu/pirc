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
import 'support/standalone_work.dart';
import 'support/work_fixtures.dart';

/// Work without a project (P90): the list, the page "+" opens with its
/// sheet, a conversation, and where its folders are.
void main() {
  for (final language in ['en', 'zh-TW']) {
    for (final width in goldenWidths) {
      for (final theme in [ThemeMode.light, ThemeMode.dark]) {
        final name =
            '${language == 'en' ? 'en' : 'zh'}_${width.toInt()}_${theme.name}';
        Future<void> show(
          WidgetTester tester,
          FakeGateway gateway,
          String location,
        ) async {
          await tester.runAsync(() => loadGoldenFonts(textFont: cjkGoldenFont));
          final container = await pumpApp(
            tester,
            gateway: gateway,
            location: location,
            width: width,
            height: goldenHeight(width),
            reduceMotion: true,
            overrides: [clockProvider.overrideWithValue(() => fixedNow)],
          );
          container.read(themeModeProvider.notifier).select(theme);
          container.read(languageProvider.notifier).select(language);
          await tester.pumpAndSettle();
        }

        Future<void> image(String step) => expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/standalone_${step}_$name.png'),
        );

        appTest('standalone list and page $name', (tester) async {
          final fixture = StandaloneFixture();
          await show(tester, fixture.gateway, '/work');
          await image('list');
          await tester.tap(
            find.byTooltip(language == 'en' ? 'New conversation' : '新對話'),
          );
          await tester.pumpAndSettle();
          await image('new');
          await tester.tap(find.byKey(const Key('workspace-row')));
          await tester.pumpAndSettle();
          await image('sheet');
        }, tags: 'golden');

        appTest('standalone conversation $name', (tester) async {
          final session = FixtureSession('joined-mid-stream.json');
          final gateway = session.install();
          final workspace =
              (session.snapshot['session']! as Map)['workspaceId'];
          gateway.json['GET /api/workspaces'] = (_) => {
            'workspaces': [
              {...standaloneJson('laptop'), 'id': workspace},
            ],
          };
          gateway.json['GET /api/sessions/${session.id}/grants'] = (_) => {
            'grantsEnabled': true,
            'effectiveAccess': {
              'grants': [
                {
                  'grantId': 'g',
                  'path': '/home/me/photos',
                  'effective': 'read',
                },
              ],
            },
          };
          session.snapshot['workFolderMissing'] =
              '~/pirc/work/2027-01-02-1a2b3c4d';
          await show(tester, gateway, '/work?open=${session.id}');
          await image('conversation');
          await tester.tap(find.byKey(const ValueKey('own-folder-note')));
          await tester.pumpAndSettle();
          await image('folders');
        }, tags: 'golden');

        appTest('standalone place $name', (tester) async {
          final fixture = StandaloneFixture();
          FakeHostFolders(fixture.gateway);
          fixture.places['studio'] = '/Volumes/Disk/work';
          fixture.missing.add('studio');
          await show(tester, fixture.gateway, '/settings/general');
          await tester.scrollUntilVisible(
            find.byKey(const ValueKey('work-place-studio')),
            300,
            scrollable: find.byType(Scrollable).first,
          );
          await tester.drag(
            find.byType(Scrollable).first,
            const Offset(0, -400),
          );
          await tester.pumpAndSettle();
          await image('place');
          await tester.tap(find.byKey(const ValueKey('work-place-studio')));
          await tester.pumpAndSettle();
          await image('place_form');
        }, tags: 'golden');
      }
    }
  }
}
