import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'fonts.dart';
import 'harness.dart';
import 'session_fixture.dart';
import 'work_fixtures.dart';

/// Work page verification results from P79:
/// - [verified]: the only green check, reliable totals and details read on
///   demand;
/// - [checksFailed]: a neutral completion with the visible breakdown, failing
///   check and its output tail;
/// - [unverified]: the ordinary neutral "Run finished" with no actions;
/// - [unknown]: a lost check result with its reason and explicit "Check again";
/// - [checking]: a round in progress with the running indicator;
/// - [unknownWrite]: a lost check-again write reply, read-only with Check
///   status and Check again disabled.
enum WorkRunResultScene {
  verified('verified'),
  checksFailed('checksFailed'),
  unverified('unverified'),
  unknown('unknown'),
  checking('checking'),
  unknownWrite('unknownWrite');

  const WorkRunResultScene(this.fileName);
  final String fileName;
}

Map<String, Object?> _capabilitiesWithRunChecks() {
  final capabilities = capabilitiesJson();
  (capabilities['features']! as Map<String, Object?>)['runChecks'] = {
    'supported': true,
    'enabled': true,
    'version': 1,
  };
  return capabilities;
}

Map<String, Object?> _checkResult({
  required String name,
  required String command,
  String state = 'passed',
  Object? exitCode = 0,
  int durationMs = 1200,
  Object? output,
  bool outputTruncated = false,
  Map<String, Object?>? counts,
}) => {
  'name': name,
  'command': command,
  'state': state,
  'exitCode': ?exitCode,
  'durationMs': durationMs,
  'output': output,
  'outputTruncated': outputTruncated,
  'counts': ?counts,
};

Map<String, Object?> _verifiedRound() => {
  'roundId': 'chk_1',
  'runId': 'r1',
  'seq': 1,
  'trigger': 'runEnded',
  'outcome': 'verified',
  'settingsRevision': 3,
  'timeoutSeconds': 600,
  'startedAt': 100,
  'finishedAt': 900,
  'checks': [
    {'name': 'Tests', 'command': 'flutter test'},
  ],
  'results': [
    _checkResult(
      name: 'Tests',
      command: 'flutter test',
      durationMs: 4200,
      counts: {'passed': 32, 'failed': 0, 'skipped': 0},
    ),
  ],
  'counts': {'passed': 32, 'failed': 0, 'skipped': 0},
};

Map<String, Object?> _failedRound({
  required bool compact,
  required bool chinese,
}) => {
  'roundId': 'chk_1',
  'runId': 'r1',
  'seq': 1,
  'trigger': 'runEnded',
  'outcome': 'checksFailed',
  'settingsRevision': 3,
  'timeoutSeconds': 600,
  'startedAt': 100,
  'finishedAt': 134900,
  'checks': [
    {'name': 'Lint', 'command': 'flutter analyze'},
    {'name': 'Tests', 'command': 'flutter test'},
  ],
  'results': [
    _checkResult(name: 'Lint', command: 'flutter analyze', durationMs: 900),
    _checkResult(
      name: 'Tests',
      command: 'flutter test',
      state: 'failed',
      exitCode: 1,
      durationMs: 134000,
      output: compact
          ? null
          : (chinese
                ? '失敗：sync/reconnect_test.dart 第 42 行逾時\n期待 200，收到 502\n還有 2 項失敗'
                : 'failures:\n  sync/reconnect_test.dart:42 timed out\n  expected 200, got 502\n  and 2 more failures'),
      outputTruncated: !compact,
      counts: {'passed': 32, 'failed': 3, 'skipped': 0},
    ),
  ],
  'counts': {'passed': 32, 'failed': 3, 'skipped': 0},
};

Map<String, Object?> _checkingRound() => {
  'roundId': 'chk_1',
  'runId': 'r1',
  'seq': 1,
  'trigger': 'runEnded',
  'outcome': 'checking',
  'settingsRevision': 3,
  'timeoutSeconds': 600,
  'startedAt': 100,
  'checks': [
    {'name': 'Tests', 'command': 'flutter test'},
  ],
  'results': <Object?>[],
};

Map<String, Object?> _unknownRound() => {
  'roundId': 'chk_1',
  'runId': 'r1',
  'seq': 1,
  'trigger': 'runEnded',
  'outcome': 'unknown',
  'reason': 'node_lost',
  'settingsRevision': 3,
  'timeoutSeconds': 600,
  'startedAt': 100,
  'checks': [
    {'name': 'Tests', 'command': 'flutter test'},
  ],
  'results': <Object?>[],
};

FakeGateway workRunResultGoldenGateway({
  required bool chinese,
  required WorkRunResultScene scene,
}) {
  final session = FixtureSession('joined-mid-stream.json');
  final snapshot = session.snapshot;
  session.snapshot = {
    ...snapshot,
    'session': {
      ...(snapshot['session']! as Map<String, Object?>),
      'workspaceId': 'laptop:pirc',
      'nodeId': 'CI-runner',
      'name': chinese ? '夜間測試' : 'Nightly checks',
      'nameSource': 'user',
    },
    'run': switch (scene) {
      WorkRunResultScene.verified => {
        'id': 'r1',
        'status': 'succeeded',
        'verification': _verifiedRound(),
      },
      WorkRunResultScene.checksFailed => {
        'id': 'r1',
        'status': 'succeeded',
        'verification': _failedRound(compact: true, chinese: chinese),
      },
      WorkRunResultScene.unverified => {'id': 'r1', 'status': 'succeeded'},
      WorkRunResultScene.unknown || WorkRunResultScene.unknownWrite => {
        'id': 'r1',
        'status': 'succeeded',
        'verification': _unknownRound(),
      },
      WorkRunResultScene.checking => {
        'id': 'r1',
        'status': 'succeeded',
        'verification': _checkingRound(),
      },
    },
    'interactions': <Object?>[],
  };
  final history = session.snapshot['history']! as List;
  history.add({
    'role': 'assistant',
    'content': [
      {
        'type': 'text',
        'text': switch (scene) {
          WorkRunResultScene.verified =>
            chinese
                ? '變更已完成，所有檢查都通過。'
                : 'The changes are done and every check passed.',
          WorkRunResultScene.checksFailed =>
            chinese ? '測試跑完了，有 3 個失敗。' : 'The tests ran with 3 failures.',
          WorkRunResultScene.unverified =>
            chinese ? '我已整理好這些變更。' : 'I have prepared the changes.',
          WorkRunResultScene.unknown || WorkRunResultScene.unknownWrite =>
            chinese ? '工作已完成。' : 'The work is done.',
          WorkRunResultScene.checking =>
            chinese ? '正在執行檢查。' : 'The checks are running.',
        },
      },
    ],
    'stopReason': 'stop',
    'timestamp': 1600,
  });
  final gateway = WorkFixture().install(session.install());
  gateway.capabilities = _capabilitiesWithRunChecks();
  gateway.json['GET /api/pots'] = (_) => {'pots': <Object?>[]};
  gateway.json['GET /api/pot-works'] = (_) => {'works': <Object?>[]};
  gateway.json['GET /api/models'] = (_) => {'models': <Object?>[]};
  final rounds = switch (scene) {
    WorkRunResultScene.verified => [_verifiedRound()],
    WorkRunResultScene.checksFailed => [
      _failedRound(compact: false, chinese: chinese),
    ],
    _ => <Map<String, Object?>>[],
  };
  gateway.json['GET /api/sessions/s2/checks'] = (_) => {
    'runId': 'r1',
    'rounds': rounds,
    'settings': {
      'revision': 3,
      'timeoutSeconds': 600,
      'checks': [
        {'name': 'Tests', 'command': 'flutter test'},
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
    },
  };
  if (scene == WorkRunResultScene.unknownWrite) {
    gateway.routes.insert(0, (request) async {
      if (request.method == 'POST' &&
          request.path == '/api/sessions/s2/checks') {
        throw const TransportException('lost');
      }
      return null;
    });
  }
  return gateway;
}

void runWorkRunResultGoldens({required bool chinese}) {
  final suffix = chinese ? '_zh' : '';
  for (final scene in WorkRunResultScene.values) {
    for (final width in goldenWidths) {
      for (final mode in [ThemeMode.light, ThemeMode.dark]) {
        final name =
            'work_run_result${suffix}_${scene.fileName}_'
            '${width.toInt()}_${mode.name}';
        appTest(name, (tester) async {
          await tester.runAsync(
            () => loadGoldenFonts(
              textFont: chinese
                  ? cjkGoldenFont
                  : '/System/Library/Fonts/SFNS.ttf',
            ),
          );
          final gateway = workRunResultGoldenGateway(
            chinese: chinese,
            scene: scene,
          );
          final container = await pumpApp(
            tester,
            gateway: gateway,
            width: width,
            height: goldenHeight(width),
            location: '/work?open=s2',
            saved: Saved(prefs: {PrefKeys.gatewayUrl: 'https://gateway.test/'}),
            reduceMotion: true,
            overrides: [clockProvider.overrideWithValue(() => fixedNow)],
          );
          container.read(themeModeProvider.notifier).select(mode);
          if (chinese) {
            container.read(languageProvider.notifier).select('zh-TW');
          }
          await tester.pumpAndSettle();
          final result = find.byKey(const ValueKey('work-run-result-s2'));
          expect(result, findsOneWidget);
          final indicator = find.descendant(
            of: result,
            matching: find.byType(ResultIndicator),
          );
          expect(
            tester.widget<ResultIndicator>(indicator).status,
            switch (scene) {
              WorkRunResultScene.verified => ResultStatus.completed,
              WorkRunResultScene.checksFailed => ResultStatus.partial,
              WorkRunResultScene.unverified => ResultStatus.partial,
              WorkRunResultScene.unknown => ResultStatus.unknown,
              WorkRunResultScene.checking => ResultStatus.running,
              WorkRunResultScene.unknownWrite => ResultStatus.unknown,
            },
          );
          if (scene == WorkRunResultScene.verified) {
            expect(find.text(chinese ? '詳細資料' : 'Details'), findsOneWidget);
            await tester.tap(
              find.byKey(const ValueKey('work-run-result-details-toggle-s2')),
            );
            await tester.pumpAndSettle();
          }
          if (scene == WorkRunResultScene.checksFailed) {
            expect(
              find.textContaining(
                chinese
                    ? 'sync/reconnect_test.dart'
                    : 'sync/reconnect_test.dart',
              ),
              findsOneWidget,
            );
          }
          if (scene == WorkRunResultScene.checking) {
            expect(find.text(chinese ? '檢查中…' : 'Checking…'), findsOneWidget);
            expect(
              find.byKey(const ValueKey('work-run-result-check-again-s2')),
              findsNothing,
            );
          }
          if (scene == WorkRunResultScene.unknownWrite) {
            await tester.tap(
              find.byKey(const ValueKey('work-run-result-check-again-s2')),
            );
            await tester.pumpAndSettle();
            expect(
              find.byKey(const ValueKey('work-run-result-error-s2')),
              findsOneWidget,
            );
            expect(
              find.byKey(const ValueKey('work-run-result-check-status-s2')),
              findsOneWidget,
            );
          }
          expect(tester.takeException(), isNull);
          await expectLater(
            find.byType(MaterialApp),
            matchesGoldenFile('goldens/$name.png'),
          );
        }, tags: ['golden']);
      }
    }
  }
}
