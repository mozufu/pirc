// The Checkpoints panel: what can be undone, and the copies prepared from a
// run.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_client/pirc_client.dart';

import 'support/harness.dart';
import 'support/session_fixture.dart';

const _base = '/api/sessions/s2';

Map<String, Object?> _write(String id, String path, {Map? before}) => {
  'id': id,
  'path': path,
  'tool': 'write',
  'state': 'observed',
  'before': before ?? {'kind': 'absent'},
  'after': {'kind': 'file'},
};

final _shellAndTwoEdits = [
  {
    'id': 'shell',
    'path': '',
    'tool': 'bash',
    'state': 'uncovered',
    'before': {'kind': 'excluded', 'reason': 'non_direct_tool_or_writer'},
  },
  _write('first', 'main.txt'),
  _write('second', 'main.txt'),
  _write(
    'full',
    'big.bin',
    before: {'kind': 'excluded', 'reason': 'store_full'},
  ),
];

Map<String, Object?> _job(String id, {String state = 'ready'}) => {
  'id': id,
  'captureId': 'cap1',
  'state': state,
  'revision': 4,
  'manifest': {
    'paths': [
      {'path': 'main.txt', 'status': 'inverse_reviewed_observation'},
      {'path': 'other.txt', 'status': 'conflict'},
    ],
    'exclusions': {'run.log': 'git_ignored_or_unlisted'},
  },
  'continuation': null,
};

/// The panel open on its one run. [jobs] is what the list holds, and
/// [answer] replies to the posts.
Future<FixtureSession> _open(
  WidgetTester tester, {
  List<Map<String, Object?>>? operations,
  List<Map<String, Object?>> jobs = const [],
  ApiResponse? Function(ApiRequest request)? answer,
}) async {
  final s = FixtureSession('joined-mid-stream.json');
  final gateway = s.install();
  gateway.capabilities = {
    ...capabilitiesJson(),
    'features': {
      ...capabilitiesJson()['features']! as Map,
      'checkpointRelease': {'supported': true, 'enabled': true, 'version': 1},
    },
  };
  gateway.routes.add((request) {
    if (request.path == '$_base/checkpoints') {
      return reply(200, {
        'enabled': true,
        'captures': [
          {
            'id': 'cap1',
            'coverage': 'observational',
            'created': 1,
            'operations': operations ?? [_write('op1', 'main.txt')],
          },
        ],
        'jobs': jobs,
      });
    }
    return request.path.startsWith('$_base/checkpoints/')
        ? answer?.call(request)
        : null;
  });
  await pumpApp(
    tester,
    gateway: gateway,
    location: '/work?open=s2&side=panel:checkpoints',
  );
  await tester.tap(find.textContaining('files').first);
  await tester.pumpAndSettle();
  return s..gateway = gateway;
}

CheckboxListTile _row(WidgetTester tester, String title, int index) => tester
    .widgetList<CheckboxListTile>(find.widgetWithText(CheckboxListTile, title))
    .elementAt(index);

bool _enabled(WidgetTester tester, String label) =>
    tester
        .widget<ButtonStyleButton>(
          find.ancestor(
            of: find.text(label),
            matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
          ),
        )
        .onPressed !=
    null;

void main() {
  appTest('a step which cannot be undone starts cleared and says why', (
    tester,
  ) async {
    final s = await _open(
      tester,
      operations: _shellAndTwoEdits,
      answer: (r) => reply(200, {
        'version': 1,
        'revision': 'r1',
        'copiedBytes': 1,
        'exclusions': <String, Object?>{},
      }),
    );
    final shell = _row(tester, 'bash', 0);
    expect((shell.value, shell.onChanged), (false, null));
    expect(find.text('bash · What it changes is not recorded'), findsOne);
    final full = _row(tester, 'big.bin', 0);
    expect((full.value, full.onChanged), (false, null));
    expect(
      find.text('write · Cannot be undone: the checkpoint store was full'),
      findsOne,
    );
    // The last change of a file is picked; the earlier one says why not.
    expect(_row(tester, 'main.txt', 0).value, isFalse);
    expect(_row(tester, 'main.txt', 1).value, isTrue);
    expect(
      find.text('write · Another change of this file: one at a time'),
      findsOne,
    );
    await tester.tap(find.text('Preview').last);
    await tester.pumpAndSettle();
    final sent =
        s.gateway!.sent('POST', '$_base/checkpoints/cap1/preview').single.json!
            as Map;
    expect(sent['operations'], ['second']);
    // Picking the earlier change clears the later one.
    await tester.tap(find.text('main.txt').first);
    await tester.pumpAndSettle();
    expect(_row(tester, 'main.txt', 0).value, isTrue);
    expect(_row(tester, 'main.txt', 1).value, isFalse);
  });

  appTest('a prepared copy stays listed, and continues once the rest is kept', (
    tester,
  ) async {
    final s = await _open(
      tester,
      jobs: [_job('job1')],
      answer: (r) => r.path.endsWith('/continue')
          ? reply(200, {
              'session': {'id': 's-recovered', 'workspaceId': 'n:w'},
            })
          : null,
    );
    expect(find.text('Recovery: Ready'), findsOne);
    expect(
      find.textContaining('other.txt: Kept as now: changed again since'),
      findsOne,
    );
    expect(find.textContaining('Files left out of the copy: 1'), findsOne);
    await tester.tap(find.byTooltip('Back').last);
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('files').first);
    await tester.pumpAndSettle();
    expect(find.text('Recovery: Ready'), findsOne);
    expect(_enabled(tester, 'Continue in a new conversation'), isFalse);
    await tester.tap(
      find.text('Keep the files which are not undone as they are now'),
    );
    await tester.pump();
    await tester.tap(find.text('Continue in a new conversation'));
    await tester.pumpAndSettle();
    final sent =
        s.gateway!
                .sent(
                  'POST',
                  '$_base/checkpoints/cap1/recoveries/job1/continue',
                )
                .single
                .json!
            as Map;
    expect((sent['revision'], sent['acceptUnresolved']), (4, true));
  });

  appTest('a prepared copy is released', (tester) async {
    final jobs = [_job('job1', state: 'stale')];
    final s = await _open(
      tester,
      jobs: jobs,
      answer: (r) {
        if (!r.path.endsWith('/release')) return null;
        jobs.clear();
        return reply(200, {'released': true});
      },
    );
    // An out of date copy can only be removed.
    expect(find.text('Continue in a new conversation'), findsNothing);
    await tester.tap(find.text('Release'));
    await tester.pumpAndSettle();
    expect(
      s.gateway!.sent(
        'POST',
        '$_base/checkpoints/cap1/recoveries/job1/release',
      ),
      hasLength(1),
    );
    expect(find.text('Recovery: Out of date'), findsNothing);
    expect(find.text('Release'), findsNothing);
  });

  appTest('a repeat after a lost answer asks for the same copy', (
    tester,
  ) async {
    var lost = true;
    final s = await _open(
      tester,
      answer: (r) {
        if (r.path.endsWith('/preview')) {
          return reply(200, {
            'version': 1,
            'revision': 'r1',
            'copiedBytes': 1,
            'exclusions': <String, Object?>{},
          });
        }
        if (lost) {
          lost = false;
          return reply(502, {
            'error': {'code': 'node_error', 'message': 'lost'},
          });
        }
        return reply(200, _job('job1'));
      },
    );
    await tester.tap(find.text('Preview').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Recover'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Recover'));
    await tester.pumpAndSettle();
    final keys = [
      for (final request in s.gateway!.sent(
        'POST',
        '$_base/checkpoints/cap1/recoveries',
      ))
        (request.json! as Map)['key'],
    ];
    expect(keys, hasLength(2));
    expect(keys.toSet(), hasLength(1));
    expect(find.text('Recovery: Ready'), findsOne);
  });
}
