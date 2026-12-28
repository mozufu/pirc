import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/l10n/app_localizations.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/work/panels/panel_common.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/harness.dart';
import 'support/session_fixture.dart';
import 'support/work_fixtures.dart';

const _base = '/api/sessions/s2';

/// The Files, Git and Tasks panels show the present state, or say why not.
void main() {
  Future<FakeGateway> open(
    WidgetTester tester,
    String section,
    void Function(FakeGateway gateway) arrange,
  ) async {
    final gateway = FixtureSession('joined-mid-stream.json').install();
    arrange(gateway);
    await pumpApp(
      tester,
      gateway: gateway,
      location: '/work?open=s2&side=panel:$section',
      reduceMotion: true,
      overrides: [clockProvider.overrideWithValue(() => fixedNow)],
    );
    await tester.pumpAndSettle();
    return gateway;
  }

  Map<String, Object?> status(List<Map<String, Object?>> files) => {
    'repo': true,
    'branch': 'main',
    'files': files,
  };

  appTest('a failed reload says so, keeps the content and tries again', (
    tester,
  ) async {
    var fail = false;
    var name = 'a.txt';
    await open(tester, 'files', (gateway) {
      gateway.json['GET $_base/files'] = (_) {
        if (fail) throw const ApiError(500, 'internal', 'boom');
        return {
          'entries': [
            {'name': name, 'kind': 'file', 'size': 1},
          ],
        };
      };
    });
    fail = true;
    await tester.tap(find.byTooltip('Refresh'));
    await tester.pumpAndSettle();
    expect(find.text('a.txt'), findsOneWidget);
    expect(find.text('Could not refresh, showing 11:00.'), findsOneWidget);

    fail = false;
    name = 'b.txt';
    await tester.tap(find.byKey(const ValueKey('panel-stale-retry')));
    await tester.pumpAndSettle();
    expect(find.text('b.txt'), findsOneWidget);
    expect(find.byKey(const ValueKey('panel-stale')), findsNothing);
  });

  appTest('the output of a running task follows while the page is open', (
    tester,
  ) async {
    var output = 'one';
    var state = 'running';
    final gateway = await open(tester, 'tasks', (gateway) {
      gateway.json['GET $_base/panel/state'] = (_) => {
        'backgroundTasks': [
          {'id': 'b1', 'command': 'make', 'status': 'running'},
        ],
      };
      gateway.json['GET $_base/panel/background/b1'] = (_) => {
        'task': {'status': state},
        'output': output,
      };
    });
    await tester.tap(find.text('make'));
    await tester.pumpAndSettle();
    expect(find.text('one'), findsOneWidget);

    output = 'one two';
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.text('one two'), findsOneWidget);

    state = 'completed';
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    int reads() =>
        gateway.requests.where((r) => r.path.endsWith('/background/b1')).length;
    final done = reads();
    await tester.pump(const Duration(seconds: 6));
    expect(reads(), done);
  });

  for (final (code, section, sentence) in [
    ('git_unavailable', 'git', 'the sandbox is not available'),
    ('git_refused', 'git', 'Git would not work with this repository'),
    ('file_unreadable', 'files', 'The host may not read this'),
    ('name_not_utf8', 'files', 'not valid UTF-8'),
  ]) {
    appTest('$code has its own sentence', (tester) async {
      await open(tester, section, (gateway) {
        Never refuse(Object? _) =>
            throw ApiError(code == 'git_unavailable' ? 503 : 400, code, 'why');
        gateway.json['GET $_base/git/status'] = refuse;
        gateway.json['GET $_base/files'] = refuse;
      });
      expect(find.textContaining(sentence), findsOneWidget);
    });
  }

  appTest('a change staged and edited again shows both parts', (tester) async {
    await open(tester, 'git', (gateway) {
      gateway.json['GET $_base/git/status'] = (_) => status([
        {'path': 'a.txt', 'index': 'M', 'worktree': 'M'},
      ]);
      gateway.json['GET $_base/git/diff'] = (request) => {
        'diff': request.query.containsKey('staged') ? '+staged' : '+later',
        'truncated': true,
      };
    });
    await tester.tap(find.text('a.txt'));
    await tester.pumpAndSettle();
    expect(find.text('Staged'), findsOneWidget);
    expect(find.text('Not staged'), findsOneWidget);
    expect(find.textContaining('over 1 MiB'), findsWidgets);
  });

  appTest('says when the history and the changes are cut short', (
    tester,
  ) async {
    await open(tester, 'git', (gateway) {
      gateway.json['GET $_base/git/status'] = (_) => {
        ...status([
          {'path': 'a.txt', 'index': ' ', 'worktree': 'M'},
        ]),
        'truncated': true,
      };
      gateway.json['GET $_base/git/log'] = (_) => {
        'commits': [
          {'sha': 'abcd', 'short': 'abcd', 'subject': 'one', 'author': 'a'},
        ],
        'more': true,
      };
    });
    expect(find.textContaining('There are too many changes'), findsOneWidget);
    await tester.tap(find.text('History'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Only the newest 1 commits are shown'),
      findsOneWidget,
    );
  });

  appTest('a large difference builds only the lines in view', (tester) async {
    final lines = [for (var i = 0; i < 24000; i++) '+line $i'];
    await tester.pumpWidget(
      MaterialApp(
        theme: PircTheme.of(Brightness.light),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: Scaffold(
          body: DiffView(
            parts: [(heading: null, diff: lines.join('\n'), truncated: false)],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('+line 0'), findsOneWidget);
    expect(find.byType(Text).evaluate().length, lessThan(200));
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -4000));
    await tester.pumpAndSettle();
    expect(find.byType(Text).evaluate().length, lessThan(200));
  });

  appTest('an SVG shows its picture, and its source on request', (
    tester,
  ) async {
    const source =
        '<svg xmlns="http://www.w3.org/2000/svg" width="8" height="8"/>';
    await open(tester, 'files', (gateway) {
      gateway.json['GET $_base/files'] = (_) => {
        'entries': [
          {'name': 'a.svg', 'kind': 'file', 'size': 1},
        ],
      };
      gateway.json['GET $_base/files/content'] = (_) => {
        'path': 'a.svg',
        'content': source,
        'image': {
          'mimeType': 'image/svg+xml',
          'dataBase64':
              'PHN2ZyB4bWxucz0iaHR0cDovL3d3dy53My5vcmcvMjAwMC9zdmciIHdpZHRoPSI4IiBoZWlnaHQ9IjgiLz4=',
        },
      };
    });
    await tester.tap(find.text('a.svg'));
    await tester.pumpAndSettle();
    expect(find.byType(SvgPicture), findsOneWidget);
    expect(find.text(source), findsNothing);
    await tester.tap(find.byKey(const ValueKey('files-svg-source')));
    await tester.pumpAndSettle();
    expect(find.text(source), findsOneWidget);
    expect(find.byType(SvgPicture), findsNothing);
  });
}
