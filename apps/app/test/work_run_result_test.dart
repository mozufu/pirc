import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/l10n/app_localizations.dart';
import 'package:pirc_app/src/connection/connection.dart';
import 'package:pirc_app/src/connection/hints.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_app/src/work/check_proof.dart';
import 'package:pirc_app/src/work/run_result.dart';
import 'package:pirc_app/src/work/session_controller.dart';
import 'package:pirc_app/src/work/timeline.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/harness.dart';
import 'support/session_fixture.dart';
import 'support/work_fixtures.dart';

Map<String, Object?> _capabilities({bool runChecks = true}) {
  final capabilities = capabilitiesJson();
  if (runChecks) {
    (capabilities['features']! as Map<String, Object?>)['runChecks'] = {
      'supported': true,
      'enabled': true,
      'version': 1,
    };
  }
  return capabilities;
}

Map<String, Object?> _result({
  String name = 'Tests',
  String command = 'cargo test',
  String state = 'passed',
  Object? exitCode = 0,
  int durationMs = 1200,
  Object? output,
  bool outputTruncated = false,
  Map<String, Object?>? counts,
  String? runner,
}) => {
  'name': name,
  'command': command,
  'state': state,
  'exitCode': ?exitCode,
  'durationMs': durationMs,
  'output': output,
  'outputTruncated': outputTruncated,
  'runner': ?runner,
  'counts': ?counts,
};

Map<String, Object?> _round({
  String id = 'chk_1',
  String runId = 'r1',
  int seq = 1,
  String outcome = 'verified',
  String? reason,
  String trigger = 'runEnded',
  int? finishedAt = 900,
  Map<String, Object?>? counts,
  List<Map<String, Object?>>? results,
  List<Map<String, Object?>>? checks,
}) => {
  'roundId': id,
  'runId': runId,
  'seq': seq,
  'trigger': trigger,
  'outcome': outcome,
  'reason': ?reason,
  'settingsRevision': 3,
  'timeoutSeconds': 600,
  'startedAt': 100,
  'finishedAt': ?finishedAt,
  'checks':
      checks ??
      [
        {'name': 'Tests', 'command': 'cargo test'},
      ],
  'results': results ?? [_result(name: 'Tests', output: null)],
  'counts': ?counts,
};

Map<String, Object?> _run({
  String id = 'r1',
  String status = 'succeeded',
  String? failureReason,
  Map<String, Object?>? verification,
}) => {
  'id': id,
  'status': status,
  'failureReason': ?failureReason,
  'verification': ?verification,
};

Map<String, Object?> _snapshot(Map<String, Object?> run) {
  final session = FixtureSession('joined-mid-stream.json');
  return {...session.snapshot, 'run': run, 'interactions': <Object?>[]};
}

Map<String, Object?> _settings() => {
  'revision': 3,
  'timeoutSeconds': 600,
  'checks': [
    {'name': 'Lint', 'command': 'cargo clippy'},
    {'name': 'Tests', 'command': 'cargo test'},
  ],
  'limits': {
    'maxChecks': 10,
    'nameMaxChars': 60,
    'commandMaxChars': 2000,
    'defaultTimeoutSeconds': 600,
    'minTimeoutSeconds': 10,
    'maxTimeoutSeconds': 3600,
    'outputTailBytes': 8192,
  },
};

class _WorkHarness {
  _WorkHarness(this.gateway, this.fixture, this.container);

  final FakeGateway gateway;
  final FixtureSession fixture;
  final ProviderContainer container;

  Map<String, Object?> get snapshot => fixture.snapshot;
}

Future<_WorkHarness> _pumpWork(
  WidgetTester tester, {
  required Map<String, Object?> snapshot,
  bool runChecks = true,
  void Function(FakeGateway gateway)? configure,
  List<Object> overrides = const [],
  bool settle = true,
  bool reduceMotion = true,
  double width = 375,
  double height = 1000,
}) async {
  final session = FixtureSession('joined-mid-stream.json');
  session.snapshot = snapshot;
  final gateway = WorkFixture().install(session.install());
  gateway.capabilities = _capabilities(runChecks: runChecks);
  gateway.json['GET /api/pots'] = (_) => {'pots': <Object?>[]};
  gateway.json['GET /api/pot-works'] = (_) => {'works': <Object?>[]};
  gateway.json['GET /api/models'] = (_) => {'models': <Object?>[]};
  configure?.call(gateway);
  final container = await pumpApp(
    tester,
    gateway: gateway,
    width: width,
    height: height,
    location: '/work?open=s2',
    overrides: [clockProvider.overrideWithValue(() => fixedNow), ...overrides],
    reduceMotion: reduceMotion,
    settle: settle,
  );
  return _WorkHarness(gateway, session, container);
}

Finder _panel() => find.byKey(const ValueKey('work-run-result-s2'));
Finder _inPanel(Finder matching) =>
    find.descendant(of: _panel(), matching: matching);
ValueKey<String> _countsKey() => const ValueKey('work-run-result-counts-s2');
ValueKey<String> _detailKey() => const ValueKey('work-run-result-detail-s2');
ValueKey<String> _againKey() =>
    const ValueKey('work-run-result-check-again-s2');
ValueKey<String> _toggleKey() =>
    const ValueKey('work-run-result-details-toggle-s2');
ValueKey<String> _errorKey() => const ValueKey('work-run-result-error-s2');

ResultIndicator _indicator(WidgetTester tester) =>
    tester.widget<ResultIndicator>(_inPanel(find.byType(ResultIndicator)));

Future<void> _reload(WidgetTester tester, ProviderContainer container) async {
  await container.read(sessionControllerProvider('s2').notifier).reload();
  await tester.pumpAndSettle();
}

Map<String, Object?> _snapshotWithHistory(
  Map<String, Object?> run, {
  int messages = 80,
}) {
  final base = _snapshot(run);
  return {
    ...base,
    'history': [
      for (var i = 0; i < messages; i++)
        {'role': 'user', 'content': 'Scroll message $i', 'timestamp': 1000 + i},
    ],
  };
}

Future<void> _scrollResultAway(WidgetTester tester) async {
  final timeline = find.byType(WorkTimeline);
  final result = find.byKey(
    const ValueKey('work-run-result-s2'),
    skipOffstage: false,
  );
  for (var i = 0; i < 40 && result.evaluate().isNotEmpty; i++) {
    await tester.drag(timeline, const Offset(0, 600));
    await tester.pump();
  }
  expect(result, findsNothing);
}

Future<void> _scrollResultBack(WidgetTester tester) async {
  final timeline = find.byType(WorkTimeline);
  final result = find.byKey(const ValueKey('work-run-result-s2'));
  for (var i = 0; i < 40 && result.evaluate().isEmpty; i++) {
    await tester.drag(timeline, const Offset(0, -600));
    await tester.pump();
  }
  expect(result, findsOneWidget);
}

void main() {
  group('run check result model', () {
    test('only verified uses the completed indicator', () {
      final verified = resolveWorkRunResultPlan(
        const RunState(id: 'r1', status: 'succeeded'),
        supportsRunChecks: true,
        verification: CheckRound.fromJson(
          _round(counts: {'passed': 5, 'failed': 0, 'skipped': 0}),
        ),
      );
      expect(verified.kind, WorkRunResultKind.verified);
      expect(verified.indicator, ResultStatus.completed);
      expect(verified.canCheckAgain, isFalse);

      for (final outcome in [
        'checksFailed',
        'unverified',
        'checking',
        'unknown',
      ]) {
        final plan = resolveWorkRunResultPlan(
          const RunState(id: 'r1', status: 'succeeded'),
          supportsRunChecks: true,
          verification: CheckRound.fromJson(_round(outcome: outcome)),
        );
        expect(plan.indicator, isNot(ResultStatus.completed), reason: outcome);
        expect(plan.kind, isNot(WorkRunResultKind.verified), reason: outcome);
      }
    });

    test(
      'the feature gate keeps the neutral result and ignores verification',
      () {
        final plan = resolveWorkRunResultPlan(
          RunState(
            id: 'r1',
            status: 'succeeded',
            verification: CheckRound.fromJson(_round()),
          ),
          supportsRunChecks: false,
        );
        expect(plan.kind, WorkRunResultKind.unverified);
        expect(plan.indicator, ResultStatus.partial);
        expect(plan.outcome, isNull);
        expect(plan.round, isNull);
        expect(plan.canCheckAgain, isFalse);
      },
    );

    test('a run that did not succeed is not applicable', () {
      for (final (status, kind, indicator) in [
        ('failed', WorkRunResultKind.failed, ResultStatus.failed),
        ('cancelled', WorkRunResultKind.cancelled, ResultStatus.cancelled),
        ('interrupted', WorkRunResultKind.interrupted, ResultStatus.cancelled),
        ('mystery', WorkRunResultKind.unknown, ResultStatus.unknown),
      ]) {
        final plan = resolveWorkRunResultPlan(
          RunState(
            id: 'r1',
            status: status,
            verification: CheckRound.fromJson(_round()),
          ),
          supportsRunChecks: true,
          verification: CheckRound.fromJson(_round()),
        );
        expect(plan.kind, kind, reason: status);
        expect(plan.indicator, indicator, reason: status);
        expect(plan.outcome, isNull, reason: status);
      }
    });

    test('only reliable whole counts are formatted', () {
      final en = lookupAppLocalizations(const Locale('en'));
      final zh = lookupAppLocalizations(const Locale('zh'));
      expect(
        formatRunChecksCounts(en, const TestCounts(passed: 32, failed: 3)),
        '32 passed, 3 failed',
      );
      expect(
        formatRunChecksCounts(
          zh,
          const TestCounts(passed: 32, failed: 3, skipped: 1),
        ),
        '32 通過、3 失敗、1 略過',
      );
      expect(
        formatRunChecksCounts(en, const TestCounts(passed: 5, skipped: 2)),
        '5 passed, 2 skipped',
      );
      expect(formatRunChecksCounts(en, const TestCounts()), '0 passed');
      expect(formatRunChecksDuration(en, 800), '0.8 s');
      expect(formatRunChecksDuration(en, 65000), '1 min 5 s');
      expect(formatRunChecksDuration(zh, 65000), '1 分 5 秒');
    });

    test(
      'every unknown reason has text and host unsupported matches the contract',
      () {
        final en = lookupAppLocalizations(const Locale('en'));
        final zh = lookupAppLocalizations(const Locale('zh'));
        expect(
          en.runChecksUnavailableOnHost,
          'checks unavailable on this host',
        );
        expect(zh.runChecksUnavailableOnHost, '此主機無法執行檢查');
        for (final reason in CheckReason.values) {
          expect(
            runCheckReasonLabel(en, reason),
            isNotEmpty,
            reason: '$reason',
          );
        }
      },
    );
  });

  appTest('checks over a changed workspace say why and can be run again', (
    tester,
  ) async {
    await _pumpWork(
      tester,
      snapshot: _snapshot(
        _run(
          verification: _round(
            outcome: 'unverified',
            reason: 'workspace_changed',
          ),
        ),
      ),
    );
    expect(_inPanel(find.text('Run finished')), findsOneWidget);
    expect(
      _inPanel(find.text('Files in the workspace changed while checking.')),
      findsOneWidget,
    );
    expect(_inPanel(find.byKey(_againKey())), findsOneWidget);
  });

  appTest(
    'a succeeded run without checks stays neutral, and live runs show no result row',
    (tester) async {
      final h = await _pumpWork(
        tester,
        snapshot: _snapshot(_run(status: 'running')),
      );
      expect(_panel(), findsNothing);

      h.fixture.snapshot = _snapshot(_run());
      await _reload(tester, h.container);

      expect(_panel(), findsOneWidget);
      expect(_indicator(tester).status, ResultStatus.partial);
      expect(_indicator(tester).semanticLabel, 'Run finished');
      expect(_inPanel(find.text('Run finished')), findsOneWidget);
      expect(_inPanel(find.byType(ProgressRing)), findsNothing);
      expect(find.byKey(_countsKey()), findsNothing);
      expect(find.byKey(_againKey()), findsNothing);
      expect(find.byKey(_toggleKey()), findsNothing);
      expect(h.gateway.sent('GET', '/api/sessions/s2/checks'), isEmpty);
      expect(h.gateway.sent('POST', '/api/sessions/s2/checks'), isEmpty);
      expect(h.gateway.sent('POST', '/api/sessions/s2/commands'), isEmpty);
    },
  );

  appTest(
    'an older Gateway without runChecks shows the neutral result and makes no checks calls',
    (tester) async {
      final h = await _pumpWork(
        tester,
        runChecks: false,
        snapshot: _snapshot(
          _run(
            verification: _round(
              counts: {'passed': 5, 'failed': 0, 'skipped': 0},
            ),
          ),
        ),
      );
      expect(_indicator(tester).status, ResultStatus.partial);
      expect(_inPanel(find.text('Run finished')), findsOneWidget);
      expect(_inPanel(find.byType(ProgressRing)), findsNothing);
      expect(find.byKey(_againKey()), findsNothing);
      expect(find.byKey(_toggleKey()), findsNothing);
      expect(h.gateway.sent('GET', '/api/sessions/s2/checks'), isEmpty);
      expect(h.gateway.sent('POST', '/api/sessions/s2/checks'), isEmpty);
    },
  );

  appTest(
    'verified shows the only success check and details read rounds with the runId',
    (tester) async {
      final rounds = <Map<String, Object?>>[
        _round(
          counts: {'passed': 5, 'failed': 0, 'skipped': 0},
          results: [
            _result(
              name: 'Tests',
              command: 'cargo test',
              durationMs: 1200,
              counts: {'passed': 5, 'failed': 0, 'skipped': 0},
            ),
          ],
        ),
      ];
      final h = await _pumpWork(
        tester,
        snapshot: _snapshot(
          _run(
            verification: _round(
              counts: {'passed': 5, 'failed': 0, 'skipped': 0},
            ),
          ),
        ),
        configure: (gateway) {
          gateway.json['GET /api/sessions/s2/checks'] = (request) {
            expect(request.query['runId'], 'r1');
            return {'runId': 'r1', 'rounds': rounds, 'settings': _settings()};
          };
        },
      );
      final indicator = _indicator(tester);
      expect(indicator.status, ResultStatus.completed);
      expect(indicator.semanticLabel, 'Checks passed');
      expect(indicator.liveRegion, isTrue);
      expect(
        _indicator(tester).key,
        const ValueKey('work-run-result-indicator-s2-r1-chk_1'),
      );
      expect(_inPanel(find.byType(ProgressRing)), findsOneWidget);
      expect(_inPanel(find.text('Checks passed')), findsOneWidget);
      expect(tester.widget<Text>(find.byKey(_countsKey())).data, '5 passed');
      expect(_inPanel(find.byType(TextButton)), findsNWidgets(1));
      expect(h.gateway.sent('GET', '/api/sessions/s2/checks'), isEmpty);

      await tester.tap(find.byKey(_toggleKey()));
      await tester.pumpAndSettle();

      final reads = h.gateway.sent('GET', '/api/sessions/s2/checks').toList();
      expect(reads, hasLength(1));
      expect(reads.single.query, {'runId': 'r1'});
      expect(
        find.byKey(const ValueKey('work-run-checks-details-s2')),
        findsOneWidget,
      );
      expect(_inPanel(find.text('Tests')), findsOneWidget);
      expect(_inPanel(find.text('Passed')), findsOneWidget);
      expect(_inPanel(find.text('cargo test')), findsOneWidget);
      expect(_inPanel(find.textContaining('5 passed')), findsNWidgets(2));
      expect(find.text('Hide details'), findsOneWidget);
      expect(h.gateway.sent('POST', '/api/sessions/s2/checks'), isEmpty);
    },
  );

  appTest(
    'checksFailed reads rounds once with the runId and shows failing checks, totals and tails',
    (tester) async {
      final compact = _round(
        outcome: 'checksFailed',
        counts: {'passed': 5, 'failed': 3, 'skipped': 0},
        results: [
          _result(name: 'Lint', command: 'cargo clippy', durationMs: 900),
          _result(
            name: 'Tests',
            command: 'cargo test',
            state: 'failed',
            exitCode: 101,
            durationMs: 134000,
            output: null,
            counts: {'passed': 5, 'failed': 3, 'skipped': 0},
          ),
        ],
      );
      final withTail = {
        ...compact,
        'results': [
          _result(name: 'Lint', command: 'cargo clippy', durationMs: 900),
          _result(
            name: 'Tests',
            command: 'cargo test',
            state: 'failed',
            exitCode: 101,
            durationMs: 134000,
            output: 'failures:\n  sync/reconnect.test.ts:42 timeout',
            outputTruncated: true,
            counts: {'passed': 5, 'failed': 3, 'skipped': 0},
          ),
        ],
      };
      final h = await _pumpWork(
        tester,
        snapshot: _snapshot(_run(verification: compact)),
        configure: (gateway) {
          gateway.json['GET /api/sessions/s2/checks'] = (request) {
            expect(request.query['runId'], 'r1');
            return {
              'runId': 'r1',
              'rounds': [withTail],
              'settings': _settings(),
            };
          };
        },
      );
      expect(_indicator(tester).status, ResultStatus.partial);
      expect(_inPanel(find.byType(ProgressRing)), findsNothing);
      expect(_inPanel(find.text('Checks failed')), findsOneWidget);
      expect(
        tester.widget<Text>(find.byKey(_countsKey())).data,
        '5 passed, 3 failed',
      );
      final reads = h.gateway.sent('GET', '/api/sessions/s2/checks').toList();
      expect(reads, hasLength(1));
      expect(reads.single.query, {'runId': 'r1'});
      expect(
        find.byKey(const ValueKey('work-run-checks-details-s2')),
        findsOneWidget,
      );
      expect(_inPanel(find.text('Hide details')), findsOneWidget);
      expect(_inPanel(find.text('Tests')), findsOneWidget);
      expect(_inPanel(find.text('Failed')), findsOneWidget);
      expect(_inPanel(find.textContaining('exit 101')), findsOneWidget);
      expect(_inPanel(find.textContaining('2 min 14 s')), findsOneWidget);
      expect(
        _inPanel(find.text('failures:\n  sync/reconnect.test.ts:42 timeout')),
        findsOneWidget,
      );
      expect(
        _inPanel(find.text('Earlier output was cut off.')),
        findsOneWidget,
      );
      expect(_inPanel(find.text('Passed')), findsOneWidget);
      expect(h.gateway.sent('POST', '/api/sessions/s2/checks'), isEmpty);
      expect(h.gateway.sent('POST', '/api/sessions/s2/commands'), isEmpty);
    },
  );

  appTest('a round without counts shows no invented totals', (tester) async {
    final round = _round(
      outcome: 'checksFailed',
      results: [
        _result(name: 'Tests', state: 'failed', exitCode: 1, output: null),
      ],
    );
    await _pumpWork(
      tester,
      snapshot: _snapshot(_run(verification: round)),
      configure: (gateway) {
        gateway.json['GET /api/sessions/s2/checks'] = (_) => {
          'runId': 'r1',
          'rounds': [round],
          'settings': _settings(),
        };
      },
    );
    expect(_inPanel(find.text('Checks failed')), findsOneWidget);
    expect(find.byKey(_countsKey()), findsNothing);
    expect(_inPanel(find.textContaining('passed')), findsNothing);
    expect(_inPanel(find.textContaining(' 0 ')), findsNothing);
  });

  appTest(
    'checking keeps its round identity into verified and updates text immediately',
    (tester) async {
      final semantics = tester.ensureSemantics();
      final checking = _round(
        outcome: 'checking',
        finishedAt: null,
        results: [],
      );
      final h = await _pumpWork(
        tester,
        snapshot: _snapshot(_run(verification: checking)),
        settle: false,
        reduceMotion: true,
      );
      await tester.pump();
      await tester.pump();
      expect(_panel(), findsOneWidget);
      final firstKey = _indicator(tester).key;
      expect(firstKey, const ValueKey('work-run-result-indicator-s2-r1-chk_1'));
      expect(_indicator(tester).status, ResultStatus.running);
      expect(_inPanel(find.text('Checking…')), findsOneWidget);
      expect(find.byKey(_againKey()), findsNothing);
      expect(find.byKey(_toggleKey()), findsNothing);

      h.fixture.snapshot = _snapshot(
        _run(
          verification: _round(
            counts: {'passed': 5, 'failed': 0, 'skipped': 0},
          ),
        ),
      );
      await h.container.read(sessionControllerProvider('s2').notifier).reload();
      await tester.pump();
      expect(_indicator(tester).key, firstKey);
      expect(_indicator(tester).status, ResultStatus.completed);
      expect(_inPanel(find.text('Checks passed')), findsOneWidget);
      final reported = tester.getSemantics(
        _inPanel(find.byType(ResultIndicator)),
      );
      expect(reported.label, contains('Checks passed'));
      expect(reported.label, contains('5 passed'));

      h.fixture.snapshot = _snapshot(
        _run(
          verification: _round(
            id: 'chk_2',
            seq: 2,
            outcome: 'checksFailed',
            trigger: 'again',
            counts: {'passed': 5, 'failed': 1, 'skipped': 0},
            results: [
              _result(
                name: 'Tests',
                state: 'failed',
                exitCode: 1,
                output: null,
              ),
            ],
          ),
        ),
      );
      h.gateway.json['GET /api/sessions/s2/checks'] = (_) => {
        'runId': 'r1',
        'rounds': [
          _round(
            id: 'chk_2',
            seq: 2,
            outcome: 'checksFailed',
            trigger: 'again',
            counts: {'passed': 5, 'failed': 1, 'skipped': 0},
            results: [
              _result(
                name: 'Tests',
                state: 'failed',
                exitCode: 1,
                output: 'boom',
              ),
            ],
          ),
        ],
        'settings': _settings(),
      };
      await _reload(tester, h.container);
      expect(_indicator(tester).key, isNot(firstKey));
      expect(
        _indicator(tester).key,
        const ValueKey('work-run-result-indicator-s2-r1-chk_2'),
      );
      expect(_indicator(tester).status, ResultStatus.partial);
      expect(_inPanel(find.text('5 passed, 1 failed')), findsOneWidget);
      expect(_inPanel(find.text('boom')), findsOneWidget);
      semantics.dispose();
    },
  );

  appTest(
    'unknown is read only until the explicit check again, which is guarded by runId and single-flight',
    (tester) async {
      final pending = Completer<ApiResponse>();
      final h = await _pumpWork(
        tester,
        snapshot: _snapshot(
          _run(
            verification: _round(
              outcome: 'unknown',
              reason: 'node_lost',
              results: [],
            ),
          ),
        ),
        configure: (gateway) {
          gateway.routes.insert(0, (request) {
            if (request.method == 'POST' &&
                request.path == '/api/sessions/s2/checks') {
              return pending.future;
            }
            return null;
          });
        },
      );
      expect(_indicator(tester).status, ResultStatus.unknown);
      expect(_indicator(tester).semanticLabel, 'Checks unknown');
      expect(_inPanel(find.text('Checks unknown')), findsOneWidget);
      expect(
        tester.widget<Text>(find.byKey(_detailKey())).data,
        'The connection to the node was lost.',
      );
      expect(h.gateway.sent('POST', '/api/sessions/s2/checks'), isEmpty);
      expect(h.gateway.sent('POST', '/api/sessions/s2/commands'), isEmpty);
      expect(h.gateway.sent('GET', '/api/sessions/s2/checks'), isEmpty);

      await tester.tap(find.byKey(_againKey()));
      await tester.pump();
      expect(h.gateway.sent('POST', '/api/sessions/s2/checks'), hasLength(1));
      final request = h.gateway.sent('POST', '/api/sessions/s2/checks').single;
      expect(request.json, {'runId': 'r1'});
      final button = tester.widget<TextButton>(find.byKey(_againKey()));
      expect(button.onPressed, isNull);
      await tester.tap(find.byKey(_againKey()), warnIfMissed: false);
      await tester.pump();
      expect(h.gateway.sent('POST', '/api/sessions/s2/checks'), hasLength(1));

      pending.complete(
        reply(202, {
          'round': _round(
            id: 'chk_2',
            seq: 2,
            outcome: 'checking',
            trigger: 'again',
            finishedAt: null,
            results: [],
          ),
        }),
      );
      await tester.pump();
      await tester.pump();
      expect(
        _indicator(tester).key,
        const ValueKey('work-run-result-indicator-s2-r1-chk_2'),
      );
      expect(_indicator(tester).status, ResultStatus.running);
      expect(_inPanel(find.text('Checking…')), findsOneWidget);
      expect(h.gateway.sent('POST', '/api/sessions/s2/checks'), hasLength(1));
      expect(h.gateway.sent('POST', '/api/sessions/s2/commands'), isEmpty);
    },
  );

  appTest(
    'a delayed check again response after a new run never changes the new run result',
    (tester) async {
      final pending = Completer<ApiResponse>();
      final h = await _pumpWork(
        tester,
        snapshot: _snapshot(
          _run(
            verification: _round(
              outcome: 'checksFailed',
              counts: {'passed': 1, 'failed': 1, 'skipped': 0},
              results: [_result(name: 'Tests', state: 'failed', exitCode: 1)],
            ),
          ),
        ),
        configure: (gateway) {
          gateway.json['GET /api/sessions/s2/checks'] = (_) => {
            'runId': 'r1',
            'rounds': [
              _round(
                outcome: 'checksFailed',
                counts: {'passed': 1, 'failed': 1, 'skipped': 0},
                results: [_result(name: 'Tests', state: 'failed', exitCode: 1)],
              ),
            ],
            'settings': _settings(),
          };
          gateway.routes.insert(0, (request) {
            if (request.method == 'POST' &&
                request.path == '/api/sessions/s2/checks') {
              return pending.future;
            }
            return null;
          });
        },
      );
      expect(_panel(), findsOneWidget);
      await tester.tap(find.byKey(_againKey()));
      await tester.pump();
      expect(h.gateway.sent('POST', '/api/sessions/s2/checks'), hasLength(1));

      h.fixture.snapshot = _snapshot(
        _run(
          id: 'r2',
          status: 'failed',
          failureReason: 'The new run failed',
          verification: _round(id: 'old'),
        ),
      );
      await _reload(tester, h.container);
      expect(_inPanel(find.text('Run failed')), findsOneWidget);
      expect(_inPanel(find.text('The new run failed')), findsOneWidget);
      final secondKey = _indicator(tester).key;
      expect(secondKey, const ValueKey('work-run-result-indicator-s2-r2-none'));

      pending.complete(
        reply(202, {
          'round': _round(
            id: 'chk_2',
            seq: 2,
            outcome: 'checking',
            trigger: 'again',
            finishedAt: null,
            results: [],
          ),
        }),
      );
      await tester.pumpAndSettle();
      expect(_indicator(tester).key, secondKey);
      expect(_indicator(tester).status, ResultStatus.failed);
      expect(_inPanel(find.text('Run failed')), findsOneWidget);
      expect(_inPanel(find.text('Checking…')), findsNothing);
      expect(h.gateway.sent('POST', '/api/sessions/s2/checks'), hasLength(1));
    },
  );

  appTest(
    'a delayed details read for an old round is discarded after check again starts a new round',
    (tester) async {
      final oldDetails = Completer<ApiResponse>();
      var checksReads = 0;
      final oldRound = _round(
        outcome: 'checksFailed',
        counts: {'passed': 1, 'failed': 1, 'skipped': 0},
        results: [_result(name: 'Tests', state: 'failed', exitCode: 1)],
      );
      final newRound = _round(
        id: 'chk_2',
        seq: 2,
        outcome: 'verified',
        trigger: 'again',
        counts: {'passed': 2, 'failed': 0, 'skipped': 1},
        results: [
          _result(
            name: 'Tests',
            durationMs: 4000,
            counts: {'passed': 2, 'failed': 0, 'skipped': 1},
          ),
        ],
      );
      final h = await _pumpWork(
        tester,
        snapshot: _snapshot(_run(verification: oldRound)),
        configure: (gateway) {
          gateway.json['POST /api/sessions/s2/checks'] = (_) => {
            'round': newRound,
          };
          gateway.json['GET /api/sessions/s2/checks'] = (request) {
            checksReads++;
            if (checksReads == 1) return oldDetails.future;
            return {
              'runId': 'r1',
              'rounds': [newRound],
              'settings': _settings(),
            };
          };
        },
      );
      expect(h.gateway.sent('GET', '/api/sessions/s2/checks'), hasLength(1));
      await tester.tap(find.byKey(_againKey()));
      await tester.pump();
      await tester.pump();
      expect(_indicator(tester).status, ResultStatus.completed);
      expect(_inPanel(find.text('Checks passed')), findsOneWidget);
      expect(_inPanel(find.text('2 passed, 1 skipped')), findsOneWidget);

      oldDetails.complete(
        reply(200, {
          'runId': 'r1',
          'rounds': [
            {
              ...oldRound,
              'results': [
                _result(
                  name: 'Tests',
                  state: 'failed',
                  exitCode: 1,
                  output: 'stale old tail',
                ),
              ],
            },
          ],
          'settings': _settings(),
        }),
      );
      await tester.pumpAndSettle();
      expect(_indicator(tester).status, ResultStatus.completed);
      expect(_inPanel(find.text('stale old tail')), findsNothing);
      expect(_inPanel(find.text('Checks failed')), findsNothing);
    },
  );

  appTest(
    'all check again refusals show their explanation and never resend or start an agent',
    (tester) async {
      final h = await _pumpWork(
        tester,
        snapshot: _snapshot(
          _run(
            verification: _round(
              outcome: 'unknown',
              reason: 'node_offline',
              results: [],
            ),
          ),
        ),
        configure: (gateway) {
          gateway.json['GET /api/sessions/s2/checks'] = (_) => {
            'runId': 'r1',
            'rounds': <Object?>[],
            'settings': _settings(),
          };
        },
      );
      var posts = 0;
      for (final (code, expected) in [
        ('no_checks_configured', 'No checks are set up for this project.'),
        (
          'run_not_succeeded',
          'This run is no longer the latest. The result was refreshed.',
        ),
        ('checks_unavailable', 'Checks are unavailable on this host.'),
        ('checks_running', 'A check round is already running.'),
      ]) {
        h.gateway.json['POST /api/sessions/s2/checks'] = (_) {
          posts++;
          return apiError(409, code, 'refused');
        };
        await tester.tap(find.byKey(_againKey()));
        await tester.pump();
        await tester.pump();
        expect(find.byKey(_errorKey()), findsOneWidget, reason: code);
        expect(_inPanel(find.text(expected)), findsOneWidget, reason: code);
        expect(
          h.gateway.sent('POST', '/api/sessions/s2/checks'),
          hasLength(posts),
        );
        expect(h.gateway.sent('POST', '/api/sessions/s2/commands'), isEmpty);
        expect(_indicator(tester).status, ResultStatus.unknown);
      }

      h.gateway.json['POST /api/sessions/s2/checks'] = (_) {
        posts++;
        return apiError(409, 'from_the_future', 'custom boom');
      };
      await tester.tap(find.byKey(_againKey()));
      await tester.pump();
      await tester.pump();
      expect(
        _inPanel(find.text('Check again failed: custom boom')),
        findsOneWidget,
      );
      expect(
        h.gateway.sent('POST', '/api/sessions/s2/checks'),
        hasLength(posts),
      );
      expect(h.gateway.sent('POST', '/api/sessions/s2/commands'), isEmpty);
    },
  );

  appTest(
    'a lost check again reply becomes unknown read-only check status and never resends',
    (tester) async {
      final h = await _pumpWork(
        tester,
        snapshot: _snapshot(
          _run(
            verification: _round(
              outcome: 'unknown',
              reason: 'node_lost',
              results: [],
            ),
          ),
        ),
        configure: (gateway) {
          gateway.routes.insert(0, (request) async {
            if (request.method == 'POST' &&
                request.path == '/api/sessions/s2/checks') {
              throw const TransportException('lost');
            }
            return null;
          });
          gateway.json['GET /api/sessions/s2/checks'] = (_) => {
            'runId': 'r1',
            'rounds': [
              _round(
                id: 'chk_2',
                seq: 2,
                outcome: 'verified',
                trigger: 'again',
                counts: {'passed': 5, 'failed': 0, 'skipped': 0},
                results: [
                  _result(
                    name: 'Tests',
                    output: null,
                    counts: {'passed': 5, 'failed': 0, 'skipped': 0},
                  ),
                ],
              ),
            ],
            'settings': _settings(),
          };
        },
      );
      await tester.tap(find.byKey(_againKey()));
      await tester.pump();
      await tester.pump();
      expect(
        _inPanel(
          find.text(
            'Not sure whether the check started. Check the status before trying again.',
          ),
        ),
        findsOneWidget,
      );
      expect(_inPanel(find.text('Check status')), findsOneWidget);
      expect(h.gateway.sent('POST', '/api/sessions/s2/checks'), hasLength(1));

      h.fixture.snapshot = _snapshot(
        _run(
          verification: _round(
            id: 'chk_2',
            seq: 2,
            outcome: 'verified',
            trigger: 'again',
            counts: {'passed': 5, 'failed': 0, 'skipped': 0},
            results: [
              _result(
                name: 'Tests',
                output: null,
                counts: {'passed': 5, 'failed': 0, 'skipped': 0},
              ),
            ],
          ),
        ),
      );
      await tester.tap(find.text('Check status'));
      await tester.pumpAndSettle();
      expect(h.gateway.sent('POST', '/api/sessions/s2/checks'), hasLength(1));
      final reads = h.gateway.sent('GET', '/api/sessions/s2/checks').toList();
      expect(reads, hasLength(1));
      expect(reads.single.query, {'runId': 'r1'});
      expect(_indicator(tester).status, ResultStatus.completed);
      expect(_inPanel(find.text('Checks passed')), findsOneWidget);
      expect(find.byKey(_errorKey()), findsNothing);
      expect(h.gateway.sent('POST', '/api/sessions/s2/commands'), isEmpty);
    },
  );

  appTest(
    'offline checksFailed pauses details reads and disables check again without requests',
    (tester) async {
      final h = await _pumpWork(
        tester,
        snapshot: _snapshot(
          _run(
            verification: _round(
              outcome: 'checksFailed',
              counts: {'passed': 0, 'failed': 1, 'skipped': 0},
              results: [
                _result(
                  name: 'Tests',
                  state: 'failed',
                  exitCode: 1,
                  output: null,
                ),
              ],
            ),
          ),
        ),
        overrides: [
          appConnectionStateProvider.overrideWithValue(
            AppConnectionState.offline,
          ),
        ],
        configure: (gateway) {
          gateway.json['GET /api/sessions/s2/checks'] = (_) => {
            'runId': 'r1',
            'rounds': <Object?>[],
            'settings': _settings(),
          };
        },
      );
      expect(_inPanel(find.text('Checks failed')), findsOneWidget);
      expect(_inPanel(find.text('Tests')), findsOneWidget);
      expect(find.byKey(_againKey()), findsOneWidget);
      expect(
        tester.widget<TextButton>(find.byKey(_againKey())).onPressed,
        isNull,
      );
      expect(
        _inPanel(find.text('Offline. Check again when connected.')),
        findsOneWidget,
      );
      expect(
        _inPanel(find.text('Check output loads when connected.')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(_againKey()), warnIfMissed: false);
      await tester.pump();
      expect(h.gateway.sent('GET', '/api/sessions/s2/checks'), isEmpty);
      expect(h.gateway.sent('POST', '/api/sessions/s2/checks'), isEmpty);
      expect(h.gateway.sent('POST', '/api/sessions/s2/commands'), isEmpty);
    },
  );

  appTest('host unsupported shows its reason and offers check again', (
    tester,
  ) async {
    final h = await _pumpWork(
      tester,
      snapshot: _snapshot(
        _run(
          verification: {
            'runId': 'r1',
            'outcome': 'unknown',
            'reason': 'host_unsupported',
            'checks': [
              {'name': 'Tests', 'command': 'cargo test'},
            ],
            'results': <Object?>[],
          },
        ),
      ),
    );
    expect(_indicator(tester).status, ResultStatus.unknown);
    expect(
      _inPanel(find.text('checks unavailable on this host')),
      findsOneWidget,
    );
    expect(find.byKey(_toggleKey()), findsNothing);
    expect(find.byKey(_againKey()), findsOneWidget);

    h.gateway.json['POST /api/sessions/s2/checks'] = (_) =>
        apiError(409, 'checks_unavailable', 'no');
    await tester.tap(find.byKey(_againKey()));
    await tester.pump();
    await tester.pump();
    expect(
      _inPanel(find.text('Checks are unavailable on this host.')),
      findsOneWidget,
    );
    expect(h.gateway.sent('POST', '/api/sessions/s2/checks'), hasLength(1));
  });

  appTest(
    'a run_checks_round session event refreshes the snapshot and result without another request',
    (tester) async {
      final checking = _round(
        outcome: 'checking',
        finishedAt: null,
        results: [],
      );
      final h = await _pumpWork(
        tester,
        snapshot: _snapshot(_run(verification: checking)),
      );
      expect(_inPanel(find.text('Checking…')), findsOneWidget);
      final snapshotReads = h.gateway
          .sent('GET', '/api/sessions/s2/snapshot')
          .length;
      h.fixture.snapshot = _snapshot(
        _run(
          verification: _round(
            counts: {'passed': 5, 'failed': 0, 'skipped': 0},
          ),
        ),
      );
      final events = h.gateway.sockets.firstWhere(
        (socket) => socket.target.path == '/api/events',
      );
      events.push({
        'sessionId': 's2',
        'epoch': 1,
        'sequence': 5,
        'type': 'run_checks_round',
        'timestamp': 2000,
        'data': {
          'sessionId': 's2',
          'runId': 'r1',
          'roundId': 'chk_1',
          'outcome': 'verified',
        },
      });
      await tester.pumpAndSettle();
      expect(
        h.gateway.sent('GET', '/api/sessions/s2/snapshot').length,
        greaterThan(snapshotReads),
      );
      expect(_indicator(tester).status, ResultStatus.completed);
      expect(_inPanel(find.text('Checks passed')), findsOneWidget);
      expect(h.gateway.sent('POST', '/api/sessions/s2/checks'), isEmpty);
      expect(h.gateway.sent('POST', '/api/sessions/s2/commands'), isEmpty);
    },
  );

  appTest('large text keeps the result actions inside the phone width', (
    tester,
  ) async {
    final h = await _pumpWork(
      tester,
      snapshot: _snapshot(
        _run(
          verification: _round(
            outcome: 'checksFailed',
            counts: {'passed': 32, 'failed': 3, 'skipped': 0},
            results: [
              _result(
                name: 'Tests',
                command: 'flutter test',
                state: 'failed',
                exitCode: 1,
                durationMs: 134000,
                output: null,
                counts: {'passed': 32, 'failed': 3, 'skipped': 0},
              ),
            ],
          ),
        ),
      ),
      configure: (gateway) {
        gateway.json['GET /api/sessions/s2/checks'] = (_) => {
          'runId': 'r1',
          'rounds': [
            {
              ..._round(
                outcome: 'checksFailed',
                counts: {'passed': 32, 'failed': 3, 'skipped': 0},
                results: [
                  _result(
                    name: 'Tests',
                    command: 'flutter test',
                    state: 'failed',
                    exitCode: 1,
                    durationMs: 134000,
                    output: null,
                    counts: {'passed': 32, 'failed': 3, 'skipped': 0},
                  ),
                ],
              ),
              'results': [
                _result(
                  name: 'Tests',
                  command: 'flutter test',
                  state: 'failed',
                  exitCode: 1,
                  durationMs: 134000,
                  output: 'failures:\n  sync/reconnect_test.dart:42',
                  counts: {'passed': 32, 'failed': 3, 'skipped': 0},
                ),
              ],
            },
          ],
          'settings': _settings(),
        };
      },
    );
    h.container.read(textScaleProvider.notifier).select(1.3);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byKey(_toggleKey()), findsOneWidget);
    expect(find.byKey(_againKey()), findsOneWidget);
    expect(
      _inPanel(find.textContaining('sync/reconnect_test.dart:42')),
      findsOneWidget,
    );
  });

  appTest(
    'failed and stopped runs ignore verification and keep their existing rows',
    (tester) async {
      final h = await _pumpWork(
        tester,
        snapshot: _snapshot(
          _run(
            status: 'failed',
            failureReason: 'Model stopped: overloaded',
            verification: _round(),
          ),
        ),
      );
      expect(_indicator(tester).status, ResultStatus.failed);
      expect(_inPanel(find.text('Run failed')), findsOneWidget);
      expect(
        tester.widget<Text>(find.byKey(_detailKey())).data,
        'Model stopped: overloaded',
      );
      expect(find.byKey(_againKey()), findsNothing);
      expect(find.byKey(_toggleKey()), findsNothing);
      expect(h.gateway.sent('GET', '/api/sessions/s2/checks'), isEmpty);

      h.fixture.snapshot = _snapshot(_run(status: 'cancelled'));
      await _reload(tester, h.container);
      expect(_indicator(tester).status, ResultStatus.cancelled);
      expect(_inPanel(find.text('Stopped')), findsOneWidget);
      expect(h.gateway.sent('GET', '/api/sessions/s2/checks'), isEmpty);
      expect(h.gateway.sent('POST', '/api/sessions/s2/checks'), isEmpty);

      h.fixture.snapshot = _snapshot(_run(status: 'interrupted'));
      await _reload(tester, h.container);
      expect(_indicator(tester).status, ResultStatus.cancelled);
      expect(_inPanel(find.text('Interrupted')), findsOneWidget);
    },
  );
  group('authoritative check proof', () {
    final valid = _round(
      counts: {'passed': 5, 'failed': 0, 'skipped': 0},
      checks: [
        {'name': 'Tests', 'command': 'cargo test'},
      ],
      results: [_result()],
    );

    test('only a matching run with whole passed proof is verified', () {
      final accepted = authoritativeCheckVerification(
        runId: 'r1',
        runStatus: 'succeeded',
        verification: CheckRound.fromJson(valid),
      );
      expect(accepted, isNotNull);
      expect(accepted!.outcome, CheckOutcome.verified);
      expect(accepted.runId, 'r1');
      expect(hasVerifiedCheckProof(CheckRound.fromJson(valid)), isTrue);

      for (final (name, raw) in [
        ('mismatched run', _round(runId: 'r-old')),
        (
          'no checks',
          _round(
            checks: [],
            results: [],
            counts: {'passed': 0, 'failed': 0, 'skipped': 0},
          ),
        ),
        (
          'no results',
          _round(
            checks: [
              {'name': 'Tests', 'command': 'cargo test'},
            ],
            results: [],
          ),
        ),
        (
          'failed result',
          _round(results: [_result(state: 'failed', exitCode: 1)]),
        ),
        (
          'non-zero exit',
          _round(results: [_result(state: 'passed', exitCode: 2)]),
        ),
        (
          'failed counts contradict',
          _round(counts: {'passed': 32, 'failed': 3, 'skipped': 0}),
        ),
        ('missing result for a check', _round(results: [_result(), _result()])),
      ]) {
        final guarded = authoritativeCheckVerification(
          runId: 'r1',
          runStatus: 'succeeded',
          verification: CheckRound.fromJson(raw),
        );
        expect(guarded, isNotNull, reason: name);
        expect(guarded!.outcome, CheckOutcome.unknown, reason: name);
        expect(guarded.reason, CheckReason.other, reason: name);
        expect(guarded.id, isEmpty, reason: name);
        expect(guarded.runId, 'r1', reason: name);
        expect(guarded.results, isEmpty, reason: name);
        expect(guarded.counts, isNull, reason: name);
      }
    });

    test(
      'non-succeeded runs have no verification and matching unknown stays',
      () {
        expect(
          authoritativeCheckVerification(
            runId: 'r1',
            runStatus: 'failed',
            verification: CheckRound.fromJson(valid),
          ),
          isNull,
        );
        expect(
          authoritativeCheckVerification(runId: 'r1', runStatus: 'succeeded'),
          isNull,
        );
        final host = CheckRound.fromJson(
          _round(outcome: 'unknown', reason: 'host_unsupported', results: []),
        );
        final preserved = authoritativeCheckVerification(
          runId: 'r1',
          runStatus: 'succeeded',
          verification: host,
        );
        expect(preserved!.outcome, CheckOutcome.unknown);
        expect(preserved.reason, CheckReason.hostUnsupported);
        final mismatch = authoritativeCheckVerification(
          runId: 'r1',
          runStatus: 'succeeded',
          verification: CheckRound.fromJson(
            _round(
              runId: 'r-old',
              outcome: 'unknown',
              reason: 'host_unsupported',
              results: [],
            ),
          ),
        );
        expect(mismatch!.reason, CheckReason.other);
        expect(mismatch.id, isEmpty);
      },
    );
  });

  appTest(
    'a verified round with a mismatched run or incomplete proof is never a pass',
    (tester) async {
      final h = await _pumpWork(
        tester,
        snapshot: _snapshot(
          _run(
            verification: _round(
              runId: 'r-old',
              counts: {'passed': 32, 'failed': 0, 'skipped': 0},
            ),
          ),
        ),
      );
      final badRounds = <(String, Map<String, Object?>)>[
        (
          'mismatched run',
          _round(
            runId: 'r-old',
            counts: {'passed': 32, 'failed': 0, 'skipped': 0},
          ),
        ),
        ('no checks', _round(checks: [], results: [], outcome: 'verified')),
        (
          'no results',
          _round(
            outcome: 'verified',
            checks: [
              {'name': 'Tests', 'command': 'cargo test'},
            ],
            results: [],
          ),
        ),
        (
          'failed result',
          _round(
            outcome: 'verified',
            results: [_result(state: 'failed', exitCode: 1)],
          ),
        ),
        (
          'failed counts',
          _round(
            outcome: 'verified',
            counts: {'passed': 32, 'failed': 3, 'skipped': 0},
          ),
        ),
      ];
      for (final (name, round) in badRounds) {
        h.fixture.snapshot = _snapshot(_run(verification: round));
        await _reload(tester, h.container);
        expect(_indicator(tester).status, ResultStatus.unknown, reason: name);
        expect(
          _inPanel(find.text('Checks unknown')),
          findsOneWidget,
          reason: name,
        );
        expect(
          tester.widget<Text>(find.byKey(_detailKey())).data,
          'The check result is unknown.',
          reason: name,
        );
        expect(find.byKey(_countsKey()), findsNothing, reason: name);
        expect(_inPanel(find.byType(ProgressRing)), findsNothing, reason: name);
        expect(find.byKey(_againKey()), findsOneWidget, reason: name);
        expect(
          h.gateway.sent('GET', '/api/sessions/s2/checks'),
          isEmpty,
          reason: name,
        );
        expect(
          h.gateway.sent('POST', '/api/sessions/s2/checks'),
          isEmpty,
          reason: name,
        );
      }
    },
  );

  appTest(
    'details only accept the matching run and round, not empty or mismatched reads',
    (tester) async {
      final compact = _round(
        outcome: 'checksFailed',
        counts: {'passed': 5, 'failed': 1, 'skipped': 0},
        results: [
          _result(
            name: 'Tests',
            state: 'failed',
            exitCode: 1,
            output: null,
            counts: {'passed': 5, 'failed': 1, 'skipped': 0},
          ),
        ],
      );
      final matching = {
        ...compact,
        'results': [
          _result(
            name: 'Tests',
            state: 'failed',
            exitCode: 1,
            output: 'real matching tail',
            counts: {'passed': 5, 'failed': 1, 'skipped': 0},
          ),
        ],
      };
      var response = <String, Object?>{
        'runId': 'r1',
        'rounds': [
          {
            ...compact,
            'runId': 'r-old',
            'results': [
              _result(
                name: 'Tests',
                state: 'failed',
                exitCode: 1,
                output: 'wrong run tail',
              ),
            ],
          },
        ],
        'settings': _settings(),
      };
      final h = await _pumpWork(
        tester,
        snapshot: _snapshot(_run(verification: compact)),
        configure: (gateway) {
          gateway.json['GET /api/sessions/s2/checks'] = (_) => response;
        },
      );
      expect(
        find.byKey(const ValueKey('work-run-checks-stale-s2')),
        findsOneWidget,
      );
      expect(_inPanel(find.textContaining('wrong run tail')), findsNothing);

      response = {
        'runId': 'r1',
        'rounds': <Object?>[],
        'settings': _settings(),
      };
      await tester.tap(find.byKey(const ValueKey('work-run-checks-retry-s2')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('work-run-checks-stale-s2')),
        findsOneWidget,
      );
      expect(_inPanel(find.textContaining('wrong run tail')), findsNothing);

      response = {
        'runId': 'r-old',
        'rounds': [matching],
        'settings': _settings(),
      };
      await tester.tap(find.byKey(const ValueKey('work-run-checks-retry-s2')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('work-run-checks-stale-s2')),
        findsOneWidget,
      );
      expect(_inPanel(find.textContaining('real matching tail')), findsNothing);

      response = {
        'runId': 'r1',
        'rounds': [matching],
        'settings': _settings(),
      };
      await tester.tap(find.byKey(const ValueKey('work-run-checks-retry-s2')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('work-run-checks-stale-s2')),
        findsNothing,
      );
      expect(
        _inPanel(find.textContaining('real matching tail')),
        findsOneWidget,
      );
      expect(h.gateway.sent('GET', '/api/sessions/s2/checks'), hasLength(4));
    },
  );

  appTest(
    'check again rejects empty or mismatched rounds and guards invalid verified proof',
    (tester) async {
      final compact = _round(
        outcome: 'checksFailed',
        counts: {'passed': 5, 'failed': 1, 'skipped': 0},
        results: [
          _result(
            name: 'Tests',
            state: 'failed',
            exitCode: 1,
            output: null,
            counts: {'passed': 5, 'failed': 1, 'skipped': 0},
          ),
        ],
      );
      var postRound = _round(
        id: 'chk_2',
        seq: 2,
        outcome: 'checking',
        runId: 'r-old',
        finishedAt: null,
        results: [],
      );
      final h = await _pumpWork(
        tester,
        snapshot: _snapshot(_run(verification: compact)),
        configure: (gateway) {
          gateway.json['GET /api/sessions/s2/checks'] = (_) => {
            'runId': 'r1',
            'rounds': [compact],
            'settings': _settings(),
          };
          gateway.json['POST /api/sessions/s2/checks'] = (_) => {
            'round': postRound,
          };
        },
      );
      for (final (name, runId) in [('other run', 'r-old'), ('empty run', '')]) {
        postRound = {
          ...postRound,
          'runId': runId,
          'outcome': 'checking',
          'seq': 2,
        };
        await tester.tap(find.byKey(_againKey()));
        await tester.pumpAndSettle();
        expect(
          _inPanel(
            find.text(
              'This run is no longer the latest. The result was refreshed.',
            ),
          ),
          findsOneWidget,
          reason: name,
        );
        expect(
          _inPanel(find.text('Checks failed')),
          findsOneWidget,
          reason: name,
        );
        expect(_indicator(tester).status, ResultStatus.partial, reason: name);
      }
      expect(h.gateway.sent('POST', '/api/sessions/s2/checks'), hasLength(2));

      postRound = _round(
        id: 'chk_3',
        seq: 3,
        outcome: 'verified',
        checks: [],
        results: [],
      );
      await tester.tap(find.byKey(_againKey()));
      await tester.pumpAndSettle();
      expect(_indicator(tester).status, ResultStatus.unknown);
      expect(_inPanel(find.text('Checks unknown')), findsOneWidget);
      expect(
        tester.widget<Text>(find.byKey(_detailKey())).data,
        'The check result is unknown.',
      );
      expect(find.byKey(_countsKey()), findsNothing);
      expect(_inPanel(find.byType(ProgressRing)), findsNothing);
      expect(h.gateway.sent('POST', '/api/sessions/s2/checks'), hasLength(3));
    },
  );

  appTest(
    'an empty or mismatched check status read keeps the unknown write read-only',
    (tester) async {
      var roundsResponse = <String, Object?>{
        'runId': 'r1',
        'rounds': <Object?>[],
        'settings': _settings(),
      };
      final h = await _pumpWork(
        tester,
        snapshot: _snapshot(
          _run(
            verification: _round(
              outcome: 'unknown',
              reason: 'node_lost',
              results: [],
            ),
          ),
        ),
        configure: (gateway) {
          gateway.routes.insert(0, (request) async {
            if (request.method == 'POST' &&
                request.path == '/api/sessions/s2/checks') {
              throw const TransportException('lost');
            }
            return null;
          });
          gateway.json['GET /api/sessions/s2/checks'] = (_) => roundsResponse;
        },
      );
      await tester.tap(find.byKey(_againKey()));
      await tester.pump();
      await tester.pump();
      expect(
        _inPanel(
          find.text(
            'Not sure whether the check started. Check the status before trying again.',
          ),
        ),
        findsOneWidget,
      );
      expect(
        tester.widget<TextButton>(find.byKey(_againKey())).onPressed,
        isNull,
      );
      expect(h.gateway.sent('POST', '/api/sessions/s2/checks'), hasLength(1));

      roundsResponse = {
        'runId': 'r1',
        'rounds': <Object?>[],
        'settings': _settings(),
      };
      await tester.tap(find.text('Check status'));
      await tester.pumpAndSettle();
      expect(
        _inPanel(
          find.text(
            'Not sure whether the check started. Check the status before trying again.',
          ),
        ),
        findsOneWidget,
      );
      expect(
        tester.widget<TextButton>(find.byKey(_againKey())).onPressed,
        isNull,
      );
      expect(_indicator(tester).status, ResultStatus.unknown);
      expect(h.gateway.sent('POST', '/api/sessions/s2/checks'), hasLength(1));

      roundsResponse = {
        'runId': 'r1',
        'rounds': [
          _round(
            id: 'chk_2',
            seq: 2,
            runId: 'r-old',
            outcome: 'verified',
            trigger: 'again',
            results: [_result()],
            counts: {'passed': 5, 'failed': 0, 'skipped': 0},
          ),
        ],
        'settings': _settings(),
      };
      await tester.tap(find.text('Check status'));
      await tester.pumpAndSettle();
      expect(
        _inPanel(
          find.text(
            'Not sure whether the check started. Check the status before trying again.',
          ),
        ),
        findsOneWidget,
      );
      expect(
        tester.widget<TextButton>(find.byKey(_againKey())).onPressed,
        isNull,
      );
      expect(_indicator(tester).status, ResultStatus.unknown);
      expect(h.gateway.sent('POST', '/api/sessions/s2/checks'), hasLength(1));

      roundsResponse = {
        'runId': 'r1',
        'rounds': [
          _round(
            id: 'chk_2',
            seq: 2,
            outcome: 'verified',
            trigger: 'again',
            results: [_result()],
            counts: {'passed': 5, 'failed': 0, 'skipped': 0},
          ),
        ],
        'settings': _settings(),
      };
      await tester.tap(find.text('Check status'));
      await tester.pumpAndSettle();
      expect(find.byKey(_errorKey()), findsNothing);
      expect(_indicator(tester).status, ResultStatus.completed);
      expect(_inPanel(find.text('Checks passed')), findsOneWidget);
      expect(h.gateway.sent('POST', '/api/sessions/s2/checks'), hasLength(1));
      expect(h.gateway.sent('GET', '/api/sessions/s2/checks'), hasLength(3));
    },
  );

  appTest(
    'scrolling the lazy footer away and back during a pending check again keeps one send',
    (tester) async {
      final pending = Completer<ApiResponse>();
      final compact = _round(
        outcome: 'checksFailed',
        counts: {'passed': 5, 'failed': 1, 'skipped': 0},
        results: [
          _result(
            name: 'Tests',
            state: 'failed',
            exitCode: 1,
            output: null,
            counts: {'passed': 5, 'failed': 1, 'skipped': 0},
          ),
        ],
      );
      final h = await _pumpWork(
        tester,
        snapshot: _snapshotWithHistory(_run(verification: compact)),
        height: 600,
        configure: (gateway) {
          gateway.json['GET /api/sessions/s2/checks'] = (_) => {
            'runId': 'r1',
            'rounds': [compact],
            'settings': _settings(),
          };
          gateway.routes.insert(0, (request) {
            if (request.method == 'POST' &&
                request.path == '/api/sessions/s2/checks') {
              return pending.future;
            }
            return null;
          });
        },
      );
      expect(find.byKey(_againKey()), findsOneWidget);
      await tester.tap(find.byKey(_againKey()));
      await tester.pump();
      expect(h.gateway.sent('POST', '/api/sessions/s2/checks'), hasLength(1));
      expect(
        tester.widget<TextButton>(find.byKey(_againKey())).onPressed,
        isNull,
      );

      await _scrollResultAway(tester);
      await tester.pump();
      expect(
        find.byKey(const ValueKey('work-run-result-s2'), skipOffstage: false),
        findsNothing,
      );
      await _scrollResultBack(tester);
      expect(find.byKey(_againKey()), findsOneWidget);
      expect(
        tester.widget<TextButton>(find.byKey(_againKey())).onPressed,
        isNull,
      );
      expect(_inPanel(find.byType(PircProgress)), findsWidgets);
      await tester.tap(find.byKey(_againKey()), warnIfMissed: false);
      await tester.pump();
      expect(h.gateway.sent('POST', '/api/sessions/s2/checks'), hasLength(1));

      pending.complete(
        reply(202, {
          'round': _round(
            id: 'chk_2',
            seq: 2,
            outcome: 'checking',
            trigger: 'again',
            finishedAt: null,
            results: [],
          ),
        }),
      );
      await tester.pumpAndSettle();
      expect(_indicator(tester).status, ResultStatus.running);
      expect(_inPanel(find.text('Checking…')), findsOneWidget);
      expect(h.gateway.sent('POST', '/api/sessions/s2/checks'), hasLength(1));
    },
  );

  appTest(
    'scrolling the lazy footer away and back after an unknown write keeps it read-only',
    (tester) async {
      final h = await _pumpWork(
        tester,
        snapshot: _snapshotWithHistory(
          _run(
            verification: _round(
              outcome: 'unknown',
              reason: 'node_lost',
              results: [],
            ),
          ),
        ),
        height: 600,
        configure: (gateway) {
          gateway.routes.insert(0, (request) async {
            if (request.method == 'POST' &&
                request.path == '/api/sessions/s2/checks') {
              throw const TransportException('lost');
            }
            return null;
          });
        },
      );
      await tester.tap(find.byKey(_againKey()));
      await tester.pump();
      await tester.pump();
      expect(
        _inPanel(
          find.text(
            'Not sure whether the check started. Check the status before trying again.',
          ),
        ),
        findsOneWidget,
      );
      expect(
        tester.widget<TextButton>(find.byKey(_againKey())).onPressed,
        isNull,
      );
      expect(h.gateway.sent('POST', '/api/sessions/s2/checks'), hasLength(1));

      await _scrollResultAway(tester);
      await tester.pump();
      expect(
        find.byKey(const ValueKey('work-run-result-s2'), skipOffstage: false),
        findsNothing,
      );
      await _scrollResultBack(tester);
      expect(
        _inPanel(
          find.text(
            'Not sure whether the check started. Check the status before trying again.',
          ),
        ),
        findsOneWidget,
      );
      expect(_inPanel(find.text('Check status')), findsOneWidget);
      expect(
        tester.widget<TextButton>(find.byKey(_againKey())).onPressed,
        isNull,
      );
      await tester.tap(find.byKey(_againKey()), warnIfMissed: false);
      await tester.pump();
      expect(h.gateway.sent('POST', '/api/sessions/s2/checks'), hasLength(1));
      expect(h.gateway.sent('POST', '/api/sessions/s2/commands'), isEmpty);
    },
  );
}
