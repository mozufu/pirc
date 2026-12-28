import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_client/pirc_client.dart';

import 'fonts.dart';
import 'harness.dart';
import 'session_fixture.dart';
import 'work_fixtures.dart';

const _base = '/api/sessions/s2';

const _picture =
    'PHN2ZyB4bWxucz0iaHR0cDovL3d3dy53My5vcmcvMjAwMC9zdmciIHdpZHRoPSIyMDAiIGhlaWdodD0iMTIwIiB2aWV3Qm94PSIwIDAgMjAwIDEyMCI+PHJlY3Qgd2lkdGg9IjIwMCIgaGVpZ2h0PSIxMjAiIGZpbGw9IiNkOGQ4ZDgiLz48Y2lyY2xlIGN4PSIxMDAiIGN5PSI2MCIgcj0iNDAiIGZpbGw9IiMzYjZlYTUiLz48L3N2Zz4=';

/// What the Files and Git panels and Hosts say about the present state, phone
/// and wide, light and dark.
void panelReadsGoldens({required bool chinese}) {
  final language = chinese ? 'zh' : 'en';
  for (final width in const [375.0, 1300.0]) {
    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      final at = '${language}_${width.toInt()}_${mode.name}';
      Future<FakeGateway> open(
        WidgetTester tester,
        String section,
        void Function(FakeGateway gateway) arrange,
      ) async {
        await tester.runAsync(
          () => chinese
              ? loadGoldenFonts(textFont: cjkGoldenFont)
              : loadGoldenFonts(),
        );
        final gateway = FixtureSession('joined-mid-stream.json').install();
        arrange(gateway);
        final container = await pumpApp(
          tester,
          gateway: gateway,
          location: '/work?open=s2&side=panel:$section',
          width: width,
          height: goldenHeight(width),
          reduceMotion: true,
          overrides: [clockProvider.overrideWithValue(() => fixedNow)],
        );
        if (chinese) container.read(languageProvider.notifier).select('zh-TW');
        container.read(themeModeProvider.notifier).select(mode);
        await tester.pumpAndSettle();
        return gateway;
      }

      Future<void> matches(WidgetTester tester, String name) async {
        await tester.pumpAndSettle();
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/${name}_$at.png'),
        );
      }

      appTest('stale files $at', (tester) async {
        var fail = false;
        await open(tester, 'files', (gateway) {
          gateway.json['GET $_base/files'] = (_) {
            if (fail) throw const ApiError(500, 'internal', 'boom');
            return {
              'entries': [
                {'name': 'src', 'kind': 'dir'},
                {'name': 'README.md', 'kind': 'file', 'size': 120},
              ],
            };
          };
        });
        fail = true;
        await tester.tap(find.byTooltip(chinese ? '重新整理' : 'Refresh'));
        await matches(tester, 'files_stale');
      });

      appTest('git refused $at', (tester) async {
        await open(tester, 'git', (gateway) {
          Never refuse(Object? _) => throw const ApiError(
            503,
            'git_unavailable',
            'bubblewrap is not installed',
          );
          gateway.json['GET $_base/git/status'] = refuse;
        });
        await matches(tester, 'git_no_sandbox');
      });

      appTest('git parts $at', (tester) async {
        await open(tester, 'git', (gateway) {
          gateway.json['GET $_base/git/status'] = (_) => {
            'repo': true,
            'branch': 'main',
            'truncated': true,
            'files': [
              {'path': 'lib/a.dart', 'index': 'M', 'worktree': 'M'},
            ],
          };
          gateway.json['GET $_base/git/log'] = (_) => {
            'commits': [
              {
                'sha': 'abcdef0',
                'short': 'abcdef0',
                'subject': 'Keep the draft when the banner opens',
                'author': 'Alex',
              },
            ],
            'more': true,
          };
          gateway.json['GET $_base/git/diff'] = (request) => {
            'diff': request.query.containsKey('staged')
                ? '@@ -1 +1 @@\n-old\n+staged'
                : '@@ -1 +1 @@\n-staged\n+later',
            'truncated': !request.query.containsKey('staged'),
          };
        });
        await matches(tester, 'git_changes_cut');
        await tester.tap(find.text('lib/a.dart'));
        await matches(tester, 'git_both_parts');
        await tester.tap(find.byTooltip(chinese ? '返回' : 'Back').last);
        await tester.pumpAndSettle();
        await tester.tap(find.text(chinese ? '歷史' : 'History'));
        await matches(tester, 'git_history_cut');
      });

      appTest('svg $at', (tester) async {
        await open(tester, 'files', (gateway) {
          gateway.json['GET $_base/files'] = (_) => {
            'entries': [
              {'name': 'logo.svg', 'kind': 'file', 'size': 1},
            ],
          };
          gateway.json['GET $_base/files/content'] = (_) => {
            'path': 'logo.svg',
            'content': '<svg/>',
            'image': {'mimeType': 'image/svg+xml', 'dataBase64': _picture},
          };
        });
        await tester.tap(find.text('logo.svg'));
        await tester.pumpAndSettle();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await matches(tester, 'files_svg');
      });

      appTest('duplicate host $at', (tester) async {
        await tester.runAsync(
          () => chinese
              ? loadGoldenFonts(textFont: cjkGoldenFont)
              : loadGoldenFonts(),
        );
        final gateway = FixtureSession('joined-mid-stream.json').install();
        gateway.json['GET /api/nodes'] = (_) => {
          'nodes': [
            {'id': 'Laptop', 'role': 'node', 'duplicateRefused': true},
          ],
        };
        final container = await pumpApp(
          tester,
          gateway: gateway,
          width: width,
          height: goldenHeight(width),
          reduceMotion: true,
          overrides: [clockProvider.overrideWithValue(() => fixedNow)],
        );
        if (chinese) container.read(languageProvider.notifier).select('zh-TW');
        container.read(themeModeProvider.notifier).select(mode);
        await tester.pumpAndSettle();
        final menu = find.byTooltip(chinese ? '開啟選單' : 'Open the menu');
        if (menu.evaluate().isNotEmpty) await tester.tap(menu);
        await matches(tester, 'host_duplicate');
      });
    }
  }
}
