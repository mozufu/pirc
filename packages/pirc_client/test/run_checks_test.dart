import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:test/test.dart';

import 'support/fakes.dart';

Map<String, Object?> _result({
  String name = 'Tests',
  String command = 'cargo test',
  String state = 'passed',
  Object? exitCode = 0,
  Map<String, Object?> extra = const {},
}) => {
  'name': name,
  'command': command,
  'state': state,
  'exitCode': ?exitCode,
  'durationMs': 1200,
  'output': 'tail',
  'outputTruncated': false,
  ...extra,
};

Map<String, Object?> _round({
  String id = 'chk_1',
  String outcome = 'verified',
  int seq = 1,
  Map<String, Object?> extra = const {},
}) => {
  'roundId': id,
  'runId': 'run-1',
  'seq': seq,
  'trigger': 'runEnded',
  'outcome': outcome,
  'settingsRevision': 3,
  'timeoutSeconds': 600,
  'startedAt': 100,
  'finishedAt': 900,
  'checks': [
    {'name': 'Tests', 'command': 'cargo test'},
  ],
  'results': [_result()],
  ...extra,
};

Map<String, Object?> _settings({Map<String, Object?> extra = const {}}) => {
  'revision': 3,
  'timeoutSeconds': 120,
  'checks': [
    {'name': 'Tests', 'command': 'cargo test'},
    {'name': 'Lint', 'command': 'cargo clippy'},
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
  'updatedAt': 50,
  ...extra,
};

(RunChecksApi, FakeTransport) _answering(Object? json, {int status = 200}) {
  final transport = FakeTransport(onSend: (_) async => reply(status, json));
  return (RunChecksApi(ApiClient(transport)), transport);
}

Map<String, Object?> _snapshot(Map<String, Object?> run) => {
  'session': {'id': 's1', 'runnerState': 'stopped'},
  'history': <Object?>[],
  'run': run,
};

void main() {
  group('settings', () {
    test('a project reads its declared checks with the limits', () async {
      final (api, transport) = _answering(_settings());
      final settings = await api.settings('node:repo');
      expect(transport.requests.single.method, 'GET');
      expect(
        transport.requests.single.path,
        '/api/workspaces/node%3Arepo/checks',
      );
      expect(settings.revision, 3);
      expect(settings.timeoutSeconds, 120);
      expect(settings.declared, isTrue);
      expect(settings.checks, const [
        CheckSpec(name: 'Tests', command: 'cargo test'),
        CheckSpec(name: 'Lint', command: 'cargo clippy'),
      ]);
      expect(settings.limits.maxChecks, 10);
      expect(settings.limits.minTimeoutSeconds, 10);
      expect(settings.limits.maxTimeoutSeconds, 3600);
      expect(settings.limits.outputTailBytes, 8192);
      expect(settings.updatedAt, 50);
    });

    test('nothing declared reads as revision 0 with the defaults', () async {
      final (api, _) = _answering({'revision': 0, 'checks': <Object?>[]});
      final settings = await api.settings('w');
      expect((settings.revision, settings.declared), (0, false));
      expect(settings.timeoutSeconds, 600);
      expect(settings.limits.maxChecks, 10);
      expect(settings.updatedAt, isNull);
    });

    test(
      'saving sends the checks, the timeout and the revision read',
      () async {
        final (api, transport) = _answering(_settings(extra: {'revision': 4}));
        final saved = await api.updateSettings(
          'w1',
          checks: const [CheckSpec(name: 'Tests', command: 'cargo test')],
          timeoutSeconds: 120,
          revision: 3,
        );
        final request = transport.requests.single;
        expect(
          (request.method, request.path),
          ('PUT', '/api/workspaces/w1/checks'),
        );
        expect(request.json, {
          'checks': [
            {'name': 'Tests', 'command': 'cargo test'},
          ],
          'timeoutSeconds': 120,
          'revision': 3,
        });
        expect(saved.revision, 4);
      },
    );

    test('a save leaves out what it does not set', () async {
      final (api, transport) = _answering(_settings());
      await api.updateSettings('w1', checks: const []);
      expect(transport.requests.single.json, {'checks': <Object?>[]});
    });

    test('a refused save is an error the app can read', () async {
      final (api, _) = _answering({
        'error': {'code': 'stale_checks', 'message': 'The checks changed'},
      }, status: 409);
      await expectLater(
        api.updateSettings('w1', checks: const [], revision: 1),
        throwsA(isA<ApiError>().having((e) => e.code, 'code', 'stale_checks')),
      );
    });
  });

  group('rounds', () {
    test('a run reads its rounds newest first', () async {
      final (api, transport) = _answering({
        'runId': 'run-1',
        'rounds': [
          _round(
            id: 'chk_2',
            seq: 2,
            outcome: 'checksFailed',
            extra: {
              'trigger': 'again',
              'results': [_result(state: 'failed', exitCode: 1)],
            },
          ),
          _round(
            outcome: 'unknown',
            extra: {'reason': 'node_lost', 'results': <Object?>[]},
          ),
        ],
        'settings': _settings(),
      });
      final rounds = await api.rounds('s1');
      expect(transport.requests.single.path, '/api/sessions/s1/checks');
      expect(transport.requests.single.query, isEmpty);
      expect(rounds.runId, 'run-1');
      expect(rounds.settings.revision, 3);
      final newest = rounds.newest!;
      expect((newest.id, newest.seq, newest.again), ('chk_2', 2, true));
      expect(newest.outcome, CheckOutcome.checksFailed);
      expect(newest.results.single.state, CheckState.failed);
      expect(newest.results.single.exitCode, 1);
      expect(newest.results.single.output, 'tail');
      expect(rounds.rounds.last.reason, CheckReason.nodeLost);
      expect(rounds.rounds.last.outcome.canCheckAgain, isTrue);
    });

    test('a run is named in the query, and none reads as empty', () async {
      final (api, transport) = _answering({
        'rounds': <Object?>[],
        'settings': _settings(),
      });
      final rounds = await api.rounds('s1', runId: 'run-9');
      expect(transport.requests.single.query, {'runId': 'run-9'});
      expect((rounds.runId, rounds.newest), (null, null));
    });

    test('checking again starts a round for the run shown', () async {
      final (api, transport) = _answering({
        'round': _round(
          id: 'chk_3',
          seq: 3,
          outcome: 'checking',
          extra: {'trigger': 'again', 'results': <Object?>[]},
        ),
      }, status: 202);
      final round = await api.checkAgain('s1', runId: 'run-1');
      final request = transport.requests.single;
      expect(
        (request.method, request.path),
        ('POST', '/api/sessions/s1/checks'),
      );
      expect(request.json, {'runId': 'run-1'});
      expect((round.id, round.outcome), ('chk_3', CheckOutcome.checking));
      expect(round.finishedAt, 900);
    });

    test('checking again without a run sends an empty body', () async {
      final (api, transport) = _answering({'round': _round()});
      await api.checkAgain('s1');
      expect(transport.requests.single.json, <String, Object?>{});
    });

    test('a refusal names its code', () async {
      for (final code in [
        'no_checks_configured',
        'run_not_succeeded',
        'checks_unavailable',
        'checks_running',
      ]) {
        final (api, _) = _answering({
          'error': {'code': code, 'message': 'no'},
        }, status: 409);
        await expectLater(
          api.checkAgain('s1'),
          throwsA(isA<ApiError>().having((e) => e.code, 'code', code)),
        );
      }
    });
  });

  group('a result', () {
    test('keeps its runner and counts only when whole', () {
      final tested = CheckResult.fromJson(
        _result(
          state: 'failed',
          exitCode: 101,
          extra: {
            'runner': 'cargo',
            'counts': {'passed': 32, 'failed': 3, 'skipped': 1},
          },
        ),
      );
      expect(tested.runner, TestRunner.cargo);
      expect(
        tested.counts,
        const TestCounts(passed: 32, failed: 3, skipped: 1),
      );
      expect(tested.counts!.total, 36);
      expect(tested.passed, isFalse);
      for (final counts in [
        {'passed': 1, 'failed': 0},
        {'passed': '1', 'failed': 0, 'skipped': 0},
        'many',
      ]) {
        expect(
          CheckResult.fromJson(_result(extra: {'counts': counts})).counts,
          isNull,
          reason: '$counts',
        );
      }
      // The runner is kept when the output did not parse.
      final unparsed = CheckResult.fromJson(_result(extra: {'runner': 'jest'}));
      expect((unparsed.runner, unparsed.counts), (TestRunner.jest, null));
    });

    test('every runner and state the node names parses', () {
      for (final runner in [
        'cargo',
        'flutter',
        'dart',
        'pytest',
        'go',
        'jest',
      ]) {
        expect(TestRunner.parse(runner)?.name, runner);
      }
      expect(TestRunner.parse('ruby'), isNull);
      expect(CheckState.parse('passed'), CheckState.passed);
      expect(CheckState.parse('timedOut'), CheckState.timedOut);
      expect(CheckState.parse('error'), CheckState.error);
    });

    test('a state this client does not know is never a pass', () {
      final result = CheckResult.fromJson(_result(state: 'blessed'));
      expect(result.state, CheckState.error);
      expect(result.passed, isFalse);
      // A passed state needs the exit code 0 as well.
      expect(CheckResult.fromJson(_result(exitCode: 2)).passed, isFalse);
      expect(CheckResult.fromJson(_result(exitCode: null)).passed, isFalse);
      expect(CheckResult.fromJson(_result()).passed, isTrue);
    });

    test('a timed-out check has no exit code', () {
      final result = CheckResult.fromJson(
        _result(state: 'timedOut', exitCode: null),
      );
      expect((result.state, result.exitCode), (CheckState.timedOut, null));
    });
  });

  group('outcomes', () {
    test('only verified is a pass, and an unknown value is not one', () {
      expect(CheckOutcome.parse('verified').isVerified, isTrue);
      for (final value in [
        'checksFailed',
        'unverified',
        'checking',
        'unknown',
        'verifiedish',
        null,
        7,
      ]) {
        expect(CheckOutcome.parse(value).isVerified, isFalse, reason: '$value');
      }
      expect(CheckOutcome.parse('verifiedish'), CheckOutcome.unknown);
      expect(CheckOutcome.values.where((outcome) => outcome.canCheckAgain), [
        CheckOutcome.checksFailed,
        CheckOutcome.unknown,
      ]);
    });

    test('every reason code parses, and a new one is other', () {
      expect(CheckReason.parse(null), isNull);
      expect(
        CheckReason.parse('host_unsupported'),
        CheckReason.hostUnsupported,
      );
      expect(CheckReason.parse('node_offline'), CheckReason.nodeOffline);
      expect(CheckReason.parse('refused'), CheckReason.refused);
      expect(CheckReason.parse('not_run'), CheckReason.notRun);
      expect(
        CheckReason.parse('gateway_restarted'),
        CheckReason.gatewayRestarted,
      );
      expect(CheckReason.parse('no_answer'), CheckReason.noAnswer);
      expect(CheckReason.parse('superseded'), CheckReason.superseded);
      expect(CheckReason.parse('stopped'), CheckReason.stopped);
      expect(CheckReason.parse('from_the_future'), CheckReason.other);
    });
  });

  group('a snapshot', () {
    test('a succeeded run carries its verification', () {
      final state = snapshotState(
        _snapshot({
          'id': 'run-1',
          'status': 'succeeded',
          'verification': _round(
            extra: {
              'counts': {'passed': 5, 'failed': 0, 'skipped': 0},
              'results': [
                _result(extra: {'output': null}),
              ],
            },
          ),
        }),
      );
      final run = state.run!;
      expect(run.checkOutcome, CheckOutcome.verified);
      final verification = run.verification!;
      expect(verification.id, 'chk_1');
      expect(verification.counts, const TestCounts(passed: 5));
      expect(verification.results.single.output, isNull, reason: 'compact');
    });

    test('a succeeded run with no verification is unverified', () {
      final state = snapshotState(
        _snapshot({'id': 'run-1', 'status': 'succeeded'}),
      );
      expect(state.run!.verification, isNull);
      expect(state.run!.checkOutcome, CheckOutcome.unverified);
    });

    test('a run that did not succeed has no outcome to show', () {
      for (final status in [
        'failed',
        'cancelled',
        'interrupted',
        'running',
        'waiting_input',
      ]) {
        final state = snapshotState(
          _snapshot({
            'id': 'run-1',
            'status': status,
            'verification': _round(),
          }),
        );
        // Not applicable, even when a stale verification came with it.
        expect(state.run!.checkOutcome, isNull, reason: status);
      }
    });

    test('a host without checks reads as unknown, never as verified', () {
      final state = snapshotState(
        _snapshot({
          'id': 'run-1',
          'status': 'succeeded',
          'verification': {
            'runId': 'run-1',
            'outcome': 'unknown',
            'reason': 'host_unsupported',
            'checks': [
              {'name': 'Tests', 'command': 'cargo test'},
            ],
            'results': <Object?>[],
          },
        }),
      );
      final run = state.run!;
      expect(run.checkOutcome, CheckOutcome.unknown);
      expect(run.verification!.reason, CheckReason.hostUnsupported);
      expect(run.verification!.id, '');
      expect(run.checkOutcome!.isVerified, isFalse);
    });

    test('a verification that is not an object is none', () {
      final state = snapshotState(
        _snapshot({'id': 'r', 'status': 'succeeded', 'verification': 'yes'}),
      );
      expect(state.run!.verification, isNull);
      expect(state.run!.checkOutcome, CheckOutcome.unverified);
    });
  });

  group('the capability and the hint', () {
    test('the feature is read from the capabilities', () {
      final capabilities = Capabilities.fromJson({
        'apiVersion': 1,
        'features': {
          'runChecks': {'supported': true, 'enabled': true, 'version': 1},
        },
      });
      expect(capabilities.supportsRunChecks, isTrue);
      for (final feature in [
        null,
        {'supported': true, 'enabled': false, 'version': 1},
        {'supported': true, 'enabled': true, 'version': 0},
        {'supported': true, 'enabled': true},
        {'supported': true, 'enabled': true, 'version': 'one'},
      ]) {
        final capabilities = Capabilities.fromJson({
          'apiVersion': 1,
          'features': {'runChecks': ?feature},
        });
        expect(capabilities.supportsRunChecks, isFalse, reason: '$feature');
      }
    });

    test('the hint kind is asked for only of a Gateway that lists it', () {
      expect(hintKinds, contains('runChecks'));
      expect(baseHintKinds, isNot(contains('runChecks')));
      final listed = Capabilities.fromJson({
        'apiVersion': 1,
        'hintKinds': ['sessions', 'runChecks'],
      });
      expect(listed.hintKindsFor({'sessions', 'runChecks'}), {
        'sessions',
        'runChecks',
      });
      final older = Capabilities.fromJson({'apiVersion': 1});
      expect(older.hintKindsFor({'sessions', 'runChecks'}), {'sessions'});
    });

    test('a run_checks_changed hint names the session', () {
      final message = EventMessage.fromJson({
        'type': 'run_checks_changed',
        'sessionId': 's1',
      });
      expect(message, isA<HintMessage>());
      final hint = message! as HintMessage;
      expect(
        (hint.type, hint.sessionId, hint.threadId),
        ('run_checks_changed', 's1', null),
      );
    });

    test('the hint socket asks for it and reports the session', () {
      fakeAsync((async) {
        final sockets = <FakeEventSocket>[];
        final transport = FakeTransport(
          onConnect: (_) async {
            final socket = FakeEventSocket();
            sockets.add(socket);
            return socket;
          },
        );
        final stream = HintStream(
          transport: transport,
          kinds: const {'sessions', 'runChecks'},
          random: FixedRandom(0),
        );
        final seen = <(String, String?)>[];
        stream.signals.listen((signal) {
          if (signal is HintArrived) seen.add((signal.type, signal.sessionId));
        });
        stream.start();
        async.flushMicrotasks();
        expect(transport.connects.single.queryParameters, {
          'sessions': '1',
          'runChecks': '1',
        });
        sockets.single
          ..push({'type': 'run_checks_changed', 'sessionId': 's7'})
          ..push({'type': 'sessions_changed'});
        async.flushMicrotasks();
        expect(seen, [
          ('run_checks_changed', 's7'),
          ('sessions_changed', null),
        ]);
        unawaited(stream.close());
      });
    });

    test('the session event of a changed round is an ordinary event', () {
      final message = EventMessage.fromJson({
        'sessionId': 's1',
        'epoch': 1,
        'sequence': 4,
        'type': 'run_checks_round',
        'data': {'sessionId': 's1', 'runId': 'run-1', 'outcome': 'checking'},
      });
      expect(message, isA<SessionEvent>());
    });

    test(
      'the session stream delivers run_checks_round and asks for a snapshot',
      () {
        fakeAsync((async) {
          final socket = FakeEventSocket();
          final transport = FakeTransport(onConnect: (_) async => socket);
          final stream = SessionEventStream(
            transport: transport,
            sessionId: 's1',
            cursor: const Cursor(1, 3),
            random: FixedRandom(0),
          );
          final signals = <EventStreamSignal>[];
          stream.signals.listen(signals.add);
          stream.start();
          async.flushMicrotasks();
          socket.push({
            'sessionId': 's1',
            'epoch': 1,
            'sequence': 4,
            'type': 'run_checks_round',
            'data': {
              'sessionId': 's1',
              'runId': 'run-1',
              'roundId': 'chk_1',
              'outcome': 'verified',
            },
          });
          async.flushMicrotasks();
          final received = signals.whereType<EventReceived>().single;
          expect(received.event.type, 'run_checks_round');
          expect(received.event.sequence, 4);
          expect(stream.cursor, const Cursor(1, 4));
          final envelope = normalizeEvent(received.event.raw);
          expect(envelope.event, isA<Reset>());
          final state = snapshotState({
            'session': {'id': 's1'},
            'history': <Object?>[],
            'watermark': {'epoch': 1, 'sequence': 4},
          });
          expect(reduceEvent(state, envelope).needsSnapshot, isTrue);
          unawaited(stream.close());
        });
      },
    );
  });
}
