import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/chat/work_card_state.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/router.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/chat_fixtures.dart';
import 'support/harness.dart';
import 'support/work_fixtures.dart';

const _cardKey = ValueKey('card-work-w1');

Map<String, Object?> _w1Session(ConversationFixture fixture) =>
    fixture.workTab.sessions.firstWhere((item) => item['id'] == 's-nightly');

void _setLive(ConversationFixture fixture, String? status) {
  final session = _w1Session(fixture);
  if (status == null) {
    session.remove('runStatus');
  } else {
    session['runStatus'] = status;
  }
}

void _hint(FakeGateway gateway, String type) =>
    gateway.socket('/api/hints')!.push({'type': type});

void _checksHint(FakeGateway gateway, [String sessionId = 's-nightly']) =>
    gateway.socket('/api/hints')!.push({
      'type': 'run_checks_changed',
      'sessionId': sessionId,
    });

/// A `sessions_changed` hint after a session's run facts changed carries its
/// new activity time on the session list too.
void _touchSession(ConversationFixture fixture, [String id = 's-nightly']) {
  final session = fixture.workTab.sessions.firstWhere(
    (item) => item['id'] == id,
  );
  session['updatedAt'] = ((session['updatedAt'] as int?) ?? 0) + 1000;
}

Uri _location(ProviderContainer container) =>
    container.read(routerProvider).routeInformationProvider.value.uri;

Finder _inCard(Finder matching) =>
    find.descendant(of: find.byKey(_cardKey), matching: matching);

WorkCard _workCard(WidgetTester tester) =>
    tester.widget<WorkCard>(find.byKey(_cardKey));

ResultIndicator _indicator(WidgetTester tester) =>
    tester.widget<ResultIndicator>(_inCard(find.byType(ResultIndicator)));

double _cardOpacity(WidgetTester tester, Key key) => tester
    .widgetList<Opacity>(
      find.descendant(of: find.byKey(key), matching: find.byType(Opacity)),
    )
    .first
    .opacity;

Future<void> _pumpUntil(
  WidgetTester tester,
  Finder finder, {
  Duration? step,
}) async {
  for (var i = 0; i < 120 && finder.evaluate().isEmpty; i++) {
    await tester.pump(step ?? Duration.zero);
  }
  expect(finder, findsOneWidget);
}

Future<(FakeGateway, ProviderContainer)> _pump(
  WidgetTester tester,
  ConversationFixture fixture, {
  void Function(FakeGateway gateway)? configure,
  List overrides = const [],
  double width = 375,
  double height = 1600,
  bool reduceMotion = true,
  bool settle = true,
}) async {
  final gateway = fixture.install();
  configure?.call(gateway);
  final container = await pumpApp(
    tester,
    gateway: gateway,
    width: width,
    height: height,
    location: '/chat?open=pot:p-butler',
    overrides: [
      clockProvider.overrideWithValue(() => fixedNow),
      ...overrides.cast(),
    ],
    reduceMotion: reduceMotion,
    settle: settle,
  );
  return (gateway, container);
}

void main() {
  testWidgets(
    'a live waiting work card uses the session status without reading a '
    'snapshot, stream or read receipt',
    (tester) async {
      final fixture = ConversationFixture();
      var snapshotReads = 0;
      final (gateway, _) = await _pump(
        tester,
        fixture,
        configure: (gateway) {
          gateway.json['GET /api/sessions/s-nightly/snapshot'] = (_) {
            snapshotReads++;
            return {
              'run': {'id': 'r1', 'status': 'succeeded'},
            };
          };
        },
      );
      expect(_workCard(tester).status, ResultStatus.needsInput);
      expect(_indicator(tester).status, ResultStatus.needsInput);
      expect(
        _inCard(
          find.textContaining('Waiting for your answer', findRichText: true),
        ),
        findsOneWidget,
      );
      expect(snapshotReads, 0);
      expect(gateway.sent('POST', '/api/sessions/s-nightly/read'), isEmpty);
      expect(gateway.sent('GET', '/api/sessions/s-nightly/control'), isEmpty);
      expect(
        gateway.sent('POST', '/api/sessions/s-nightly/control/acquire'),
        isEmpty,
      );
      expect(
        gateway.sockets.where(
          (socket) => socket.target.path.contains('s-nightly'),
        ),
        isEmpty,
      );
    },
  );

  testWidgets(
    'a succeeded run shows neutral completion from the authoritative run '
    'facts, not settledAt or a green check',
    (tester) async {
      final fixture = ConversationFixture();
      _setLive(fixture, null);
      _w1Session(fixture)['settledAt'] = 123;
      var snapshotReads = 0;
      final (_, _) = await _pump(
        tester,
        fixture,
        configure: (gateway) {
          gateway.json['GET /api/sessions/s-nightly/snapshot'] = (_) {
            snapshotReads++;
            return {
              'run': {'id': 'r1', 'status': 'succeeded'},
              'interactions': <Object?>[],
              'history': <Object?>[],
            };
          };
        },
      );
      expect(snapshotReads, 1);
      expect(_workCard(tester).status, ResultStatus.partial);
      expect(_indicator(tester).status, ResultStatus.partial);
      expect(_inCard(find.byType(ProgressRing)), findsNothing);
      expect(
        _inCard(find.textContaining('Run finished', findRichText: true)),
        findsOneWidget,
      );
      expect(
        _inCard(find.textContaining('Settled', findRichText: true)),
        findsNothing,
      );
      expect(
        _inCard(find.textContaining('Completed', findRichText: true)),
        findsNothing,
      );
    },
  );

  testWidgets(
    'opening a work card reads the latest snapshot before showing actions',
    (tester) async {
      final fixture = ConversationFixture();
      final snapshot = Completer<ApiResponse>();
      final (_, container) = await _pump(
        tester,
        fixture,
        settle: false,
        configure: (gateway) {
          gateway.json.remove('GET /api/sessions/s-nightly/snapshot');
          gateway.routes.insert(0, (request) {
            if (request.method == 'GET' &&
                request.path == '/api/sessions/s-nightly/snapshot') {
              return snapshot.future;
            }
            return null;
          });
        },
      );
      await _pumpUntil(
        tester,
        find.byKey(_cardKey),
        step: const Duration(milliseconds: 10),
      );
      await tester.tap(find.byKey(_cardKey));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));
      expect(_location(container).path, '/work');
      expect(_location(container).queryParameters['open'], 's-nightly');
      expect(find.byKey(const Key('composer-field')), findsNothing);
      expect(find.byKey(const Key('stop-button')), findsNothing);

      snapshot.complete(
        reply(200, {
          'session': sessionJson(
            's-nightly',
            'Check the nightly test',
            node: 'CI-runner',
            workspace: 'ci:pirc',
            runStatus: 'waiting_input',
          ),
          'run': {'id': 'r1', 'status': 'waiting_input'},
          'history': <Object?>[],
          'interactions': <Object?>[],
          'watermark': {'epoch': 0, 'sequence': 0},
        }),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('composer-field')), findsOneWidget);
      expect(find.byKey(const Key('stop-button')), findsOneWidget);
    },
  );

  testWidgets(
    'explicit structured details can render a confirmed success and breakdown',
    (tester) async {
      final fixture = ConversationFixture();
      _setLive(fixture, null);
      await _pump(
        tester,
        fixture,
        overrides: [
          workRunFactsProvider.overrideWith(
            (ref, sessionId) async => const WorkRunFacts(
              runId: 'r1',
              status: 'succeeded',
              resultDetails: WorkResultDetails(
                provenSuccess: true,
                passed: 32,
                failed: 0,
              ),
            ),
          ),
        ],
      );
      expect(_workCard(tester).status, ResultStatus.completed);
      expect(_indicator(tester).status, ResultStatus.completed);
      expect(
        _inCard(find.textContaining('Completed', findRichText: true)),
        findsOneWidget,
      );
      expect(_inCard(find.text('32 passed, 0 failed')), findsOneWidget);
      expect(
        _inCard(find.textContaining('Run finished', findRichText: true)),
        findsNothing,
      );
    },
  );

  testWidgets(
    'explicit partial counts keep the neutral card and show the breakdown',
    (tester) async {
      final fixture = ConversationFixture();
      _setLive(fixture, null);
      await _pump(
        tester,
        fixture,
        overrides: [
          workRunFactsProvider.overrideWith(
            (ref, sessionId) async => const WorkRunFacts(
              runId: 'r1',
              status: 'succeeded',
              resultDetails: WorkResultDetails(passed: 32, failed: 3),
            ),
          ),
        ],
      );
      expect(_workCard(tester).status, ResultStatus.partial);
      expect(_indicator(tester).status, ResultStatus.partial);
      expect(
        _inCard(find.textContaining('Run finished', findRichText: true)),
        findsOneWidget,
      );
      expect(_inCard(find.text('32 passed, 3 failed')), findsOneWidget);
      expect(_inCard(find.byType(ProgressRing)), findsNothing);
    },
  );

  testWidgets(
    'a failed run shows its error symbol, real reason and opens the work',
    (tester) async {
      final fixture = ConversationFixture();
      _setLive(fixture, null);
      final (gateway, container) = await _pump(
        tester,
        fixture,
        configure: (gateway) {
          gateway.json['GET /api/sessions/s-nightly/snapshot'] = (_) => {
            'session': sessionJson(
              's-nightly',
              'Check the nightly test',
              node: 'CI-runner',
              workspace: 'ci:pirc',
            ),
            'run': {
              'id': 'r1',
              'status': 'failed',
              'failureReason': 'The model stopped: overloaded',
            },
            'interactions': <Object?>[],
            'history': <Object?>[],
          };
        },
      );
      expect(_workCard(tester).status, ResultStatus.failed);
      expect(_indicator(tester).status, ResultStatus.failed);
      expect(_indicator(tester).size, ProgressRingSize.inline);
      expect(_indicator(tester).liveRegion, isTrue);
      expect(_indicator(tester).semanticLabel, 'Run failed');
      expect(
        _inCard(find.textContaining('Run failed', findRichText: true)),
        findsOneWidget,
      );
      expect(
        _inCard(find.text('The model stopped: overloaded')),
        findsOneWidget,
      );
      expect(gateway.sent('POST', '/api/sessions/s-nightly/read'), isEmpty);
      expect(gateway.sent('POST', '/api/sessions/s-nightly/commands'), isEmpty);
      await tester.tap(find.byKey(_cardKey));
      await tester.pumpAndSettle();
      expect(_location(container).path, '/work');
      expect(_location(container).queryParameters['open'], 's-nightly');
      expect(gateway.sent('POST', '/api/sessions/s-nightly/commands'), isEmpty);
    },
  );

  testWidgets('cancelled and interrupted confirmed runs show the abort state', (
    tester,
  ) async {
    final fixture = ConversationFixture();
    _setLive(fixture, null);
    var snapshot = <String, Object?>{
      'run': {'id': 'r1', 'status': 'cancelled'},
      'interactions': <Object?>[],
    };
    final (gateway, _) = await _pump(
      tester,
      fixture,
      configure: (gateway) {
        gateway.json['GET /api/sessions/s-nightly/snapshot'] = (_) => snapshot;
      },
    );
    expect(_workCard(tester).status, ResultStatus.cancelled);
    expect(_indicator(tester).status, ResultStatus.cancelled);
    expect(
      _inCard(find.textContaining('Stopped', findRichText: true)),
      findsOneWidget,
    );

    snapshot = {
      'run': {'id': 'r1', 'status': 'interrupted'},
      'interactions': <Object?>[],
    };
    _touchSession(fixture);
    _hint(gateway, 'sessions_changed');
    await tester.pumpAndSettle();
    expect(_workCard(tester).status, ResultStatus.cancelled);
    expect(
      _inCard(find.textContaining('Interrupted', findRichText: true)),
      findsOneWidget,
    );
  });

  testWidgets('an unknown result offers a query entry that only re-reads', (
    tester,
  ) async {
    final fixture = ConversationFixture();
    _setLive(fixture, null);
    var failed = true;
    var snapshotReads = 0;
    final (gateway, _) = await _pump(
      tester,
      fixture,
      configure: (gateway) {
        gateway.json['GET /api/sessions/s-nightly/snapshot'] = (_) {
          snapshotReads++;
          if (failed) return apiError(503, 'node_offline');
          return {
            'run': {'id': 'r1', 'status': 'succeeded'},
            'interactions': <Object?>[],
          };
        };
      },
    );
    expect(snapshotReads, 1);
    expect(_workCard(tester).status, ResultStatus.unknown);
    expect(_indicator(tester).status, ResultStatus.unknown);
    expect(
      _inCard(find.textContaining('Result unknown', findRichText: true)),
      findsOneWidget,
    );
    expect(_inCard(find.byType(ProgressRing)), findsNothing);

    failed = false;
    await tester.tap(find.text('Check again'));
    await tester.pumpAndSettle();

    expect(snapshotReads, 2);
    expect(_workCard(tester).status, ResultStatus.partial);
    expect(
      _inCard(find.textContaining('Run finished', findRichText: true)),
      findsOneWidget,
    );
    expect(find.text('Check again'), findsNothing);
    for (final path in [
      '/api/sessions/s-nightly/commands',
      '/api/sessions/s-nightly/read',
      '/api/pot-works/w1/take-over',
      '/api/threads/t-butler/messages',
    ]) {
      expect(gateway.sent('POST', path), isEmpty, reason: path);
    }
  });

  testWidgets(
    'a hint socket reconnect re-reads an unknown result without resending',
    (tester) async {
      final fixture = ConversationFixture();
      _setLive(fixture, null);
      var failed = true;
      var snapshotReads = 0;
      final (gateway, _) = await _pump(
        tester,
        fixture,
        configure: (gateway) {
          gateway.json['GET /api/sessions/s-nightly/snapshot'] = (_) {
            snapshotReads++;
            if (failed) return apiError(503, 'node_offline');
            return {
              'run': {'id': 'r1', 'status': 'succeeded'},
              'interactions': <Object?>[],
            };
          };
        },
      );
      expect(_workCard(tester).status, ResultStatus.unknown);
      expect(snapshotReads, 1);

      failed = false;
      final hints = gateway.socket('/api/hints')!;
      hints.serverClose(1006);
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();

      expect(
        gateway.sockets.where((socket) => socket.target.path == '/api/hints'),
        hasLength(2),
      );
      expect(snapshotReads, 2);
      expect(_workCard(tester).status, ResultStatus.partial);
      expect(
        _inCard(find.textContaining('Run finished', findRichText: true)),
        findsOneWidget,
      );
      expect(gateway.sent('POST', '/api/sessions/s-nightly/commands'), isEmpty);
    },
  );

  testWidgets('a pending interaction in the snapshot means waiting', (
    tester,
  ) async {
    final fixture = ConversationFixture();
    _setLive(fixture, null);
    await _pump(
      tester,
      fixture,
      configure: (gateway) {
        gateway.json['GET /api/sessions/s-nightly/snapshot'] = (_) => {
          'run': {'id': 'r1', 'status': 'running'},
          'interactions': [
            {'id': 'q1', 'status': 'pending'},
          ],
        };
      },
    );
    expect(_workCard(tester).status, ResultStatus.needsInput);
    expect(_indicator(tester).status, ResultStatus.needsInput);
    expect(
      _inCard(
        find.textContaining('Waiting for your answer', findRichText: true),
      ),
      findsOneWidget,
    );
  });

  testWidgets('two works interleave; one finishing never changes the other', (
    tester,
  ) async {
    final fixture = ConversationFixture();
    fixture.workTab.sessions.add(
      sessionJson(
        's-second',
        'Second work',
        node: 'CI-runner',
        runStatus: 'running',
        updatedAt: at(10, 48),
      ),
    );
    fixture.messages.add(
      messageJson(
        6,
        '',
        authorKind: 'system',
        card: {'kind': 'work', 'workId': 'w2', 'sessionId': 's-second'},
        createdAt: at(10, 48),
      ),
    );
    _setLive(fixture, 'running');
    var firstSnapshotReads = 0;
    final (gateway, _) = await _pump(
      tester,
      fixture,
      configure: (gateway) {
        gateway.json['GET /api/pot-works/w2'] = (_) => {
          'work': {
            'id': 'w2',
            'potId': 'p-tester',
            'sessionId': 's-second',
            'workspaceId': 'ci:pirc',
            'title': 'Second work',
            'state': 'open',
          },
        };
        gateway.json['GET /api/sessions/s-nightly/snapshot'] = (_) {
          firstSnapshotReads++;
          return {
            'run': {'id': 'r1', 'status': 'succeeded'},
            'interactions': <Object?>[],
          };
        };
      },
    );
    const secondKey = ValueKey('card-work-w2');
    expect(_workCard(tester).status, ResultStatus.running);
    expect(
      tester.widget<WorkCard>(find.byKey(secondKey)).status,
      ResultStatus.running,
    );
    expect(firstSnapshotReads, 0);

    _setLive(fixture, null);
    _hint(gateway, 'sessions_changed');
    await tester.pumpAndSettle();

    expect(_workCard(tester).status, ResultStatus.partial);
    expect(firstSnapshotReads, 1);
    expect(
      tester.widget<WorkCard>(find.byKey(secondKey)).status,
      ResultStatus.running,
    );
    expect(
      tester
          .widget<ResultIndicator>(
            find.descendant(
              of: find.byKey(secondKey),
              matching: find.byType(ResultIndicator),
            ),
          )
          .status,
      ResultStatus.running,
    );
  });

  testWidgets('retrying the same work starts a fresh round identity', (
    tester,
  ) async {
    final fixture = ConversationFixture();
    _setLive(fixture, 'running');
    var snapshot = <String, Object?>{
      'run': {'id': 'r1', 'status': 'succeeded'},
      'interactions': <Object?>[],
    };
    final (gateway, _) = await _pump(
      tester,
      fixture,
      configure: (gateway) {
        gateway.json['GET /api/sessions/s-nightly/snapshot'] = (_) => snapshot;
      },
    );
    Key roundKey() => _indicator(tester).key!;
    final first = roundKey();
    expect(_workCard(tester).status, ResultStatus.running);

    _setLive(fixture, null);
    _hint(gateway, 'sessions_changed');
    await tester.pumpAndSettle();
    expect(_workCard(tester).status, ResultStatus.partial);
    expect(roundKey(), first);

    _setLive(fixture, 'running');
    _hint(gateway, 'sessions_changed');
    await tester.pumpAndSettle();
    expect(_workCard(tester).status, ResultStatus.running);
    final second = roundKey();
    expect(second, isNot(first));

    snapshot = {
      'run': {
        'id': 'r2',
        'status': 'failed',
        'failureReason': 'Second run failed',
      },
      'interactions': <Object?>[],
    };
    _setLive(fixture, null);
    _hint(gateway, 'sessions_changed');
    await tester.pumpAndSettle();
    expect(_workCard(tester).status, ResultStatus.failed);
    expect(roundKey(), second);
    expect(_inCard(find.text('Second run failed')), findsOneWidget);
  });

  testWidgets(
    'the card is one semantic button and its label follows the facts',
    (tester) async {
      final semantics = tester.ensureSemantics();
      final fixture = ConversationFixture();
      _setLive(fixture, null);
      var snapshot = <String, Object?>{
        'run': {'id': 'r1', 'status': 'failed', 'failureReason': 'Exit code 1'},
        'interactions': <Object?>[],
      };
      final (gateway, _) = await _pump(
        tester,
        fixture,
        configure: (gateway) {
          gateway.json['GET /api/sessions/s-nightly/snapshot'] = (_) =>
              snapshot;
        },
      );
      const failedLabel =
          'Check the nightly test, Coordinated by Tester · CI-runner, '
          'Exit code 1\nRun failed';
      final node = tester.getSemantics(find.bySemanticsLabel(failedLabel));
      final data = node.getSemanticsData();
      expect(data.label, failedLabel);
      expect(data.hasAction(ui.SemanticsAction.tap), isTrue);
      expect(find.bySemanticsLabel(failedLabel), findsOneWidget);
      expect(find.bySemanticsLabel('Check the nightly test'), findsNothing);
      expect(find.bySemanticsLabel('Exit code 1'), findsNothing);

      snapshot = {
        'run': {'id': 'r1', 'status': 'succeeded'},
        'interactions': <Object?>[],
      };
      _touchSession(fixture);
      _hint(gateway, 'sessions_changed');
      await tester.pumpAndSettle();
      const finishedLabel =
          'Check the nightly test, Coordinated by Tester · CI-runner\n'
          'Run finished';
      expect(find.bySemanticsLabel(finishedLabel), findsOneWidget);
      expect(find.bySemanticsLabel(failedLabel), findsNothing);
      semantics.dispose();
    },
  );

  testWidgets(
    'an unknown result has a separate query action semantics target',
    (tester) async {
      final semantics = tester.ensureSemantics();
      final fixture = ConversationFixture();
      _setLive(fixture, null);
      await _pump(
        tester,
        fixture,
        configure: (gateway) {
          gateway.json['GET /api/sessions/s-nightly/snapshot'] = (_) =>
              apiError(503, 'node_offline');
        },
      );
      expect(find.bySemanticsLabel('Check again'), findsOneWidget);
      expect(
        find.bySemanticsLabel(
          'Check the nightly test, Coordinated by Tester · CI-runner\n'
          'Result unknown',
        ),
        findsOneWidget,
      );
      semantics.dispose();
    },
  );
  testWidgets(
    'an unrelated sessions_changed hint does not re-read idle work snapshots',
    (tester) async {
      final fixture = ConversationFixture();
      fixture.workTab.sessions.add(
        sessionJson(
          's-second',
          'Second work',
          node: 'CI-runner',
          updatedAt: at(10, 48),
        ),
      );
      fixture.messages.add(
        messageJson(
          6,
          '',
          authorKind: 'system',
          card: {'kind': 'work', 'workId': 'w2', 'sessionId': 's-second'},
          createdAt: at(10, 48),
        ),
      );
      _setLive(fixture, null);
      var w1Reads = 0;
      var w2Reads = 0;
      final (gateway, _) = await _pump(
        tester,
        fixture,
        configure: (gateway) {
          gateway.json['GET /api/pot-works/w2'] = (_) => {
            'work': {
              'id': 'w2',
              'potId': 'p-tester',
              'sessionId': 's-second',
              'workspaceId': 'ci:pirc',
              'title': 'Second work',
              'state': 'open',
            },
          };
          gateway.json['GET /api/sessions/s-nightly/snapshot'] = (_) {
            w1Reads++;
            return {
              'run': {'id': 'r1', 'status': 'succeeded'},
              'interactions': <Object?>[],
            };
          };
          gateway.json['GET /api/sessions/s-second/snapshot'] = (_) {
            w2Reads++;
            return {
              'run': {'id': 'r2', 'status': 'succeeded'},
              'interactions': <Object?>[],
            };
          };
        },
      );
      const secondKey = ValueKey('card-work-w2');
      expect(_workCard(tester).status, ResultStatus.partial);
      expect(
        tester.widget<WorkCard>(find.byKey(secondKey)).status,
        ResultStatus.partial,
      );
      expect((w1Reads, w2Reads), (1, 1));

      final sessionsReads = gateway.sent('GET', '/api/sessions').length;
      _touchSession(fixture, 's-ipad');
      _hint(gateway, 'sessions_changed');
      await tester.pumpAndSettle();
      expect(
        gateway.sent('GET', '/api/sessions').length,
        greaterThan(sessionsReads),
      );
      expect((w1Reads, w2Reads), (1, 1));

      // An unrelated hint with no session-list change still leaves them alone.
      _hint(gateway, 'sessions_changed');
      await tester.pumpAndSettle();
      expect((w1Reads, w2Reads), (1, 1));

      // The target session's own activity changed: only its snapshot reloads.
      _touchSession(fixture);
      _hint(gateway, 'sessions_changed');
      await tester.pumpAndSettle();
      expect((w1Reads, w2Reads), (2, 1));
      expect(_workCard(tester).status, ResultStatus.partial);
      expect(
        tester.widget<WorkCard>(find.byKey(secondKey)).status,
        ResultStatus.partial,
      );
    },
  );

  testWidgets(
    'a failed refresh turns a previous terminal outcome into unknown, and '
    'Check again recovers it',
    (tester) async {
      final fixture = ConversationFixture();
      _setLive(fixture, null);
      var fail = false;
      var reads = 0;
      var snapshot = <String, Object?>{
        'run': {'id': 'r1', 'status': 'succeeded'},
        'interactions': <Object?>[],
      };
      final (gateway, _) = await _pump(
        tester,
        fixture,
        configure: (gateway) {
          gateway.json['GET /api/sessions/s-nightly/snapshot'] = (_) {
            reads++;
            if (fail) return apiError(503, 'node_offline');
            return snapshot;
          };
        },
      );
      expect(reads, 1);
      expect(_workCard(tester).status, ResultStatus.partial);
      expect(
        _inCard(find.textContaining('Run finished', findRichText: true)),
        findsOneWidget,
      );

      fail = true;
      _touchSession(fixture);
      _hint(gateway, 'sessions_changed');
      await tester.pumpAndSettle();
      expect(reads, 2);
      expect(_workCard(tester).status, ResultStatus.unknown);
      expect(_indicator(tester).status, ResultStatus.unknown);
      expect(
        _inCard(find.textContaining('Result unknown', findRichText: true)),
        findsOneWidget,
      );
      expect(
        _inCard(find.textContaining('Run finished', findRichText: true)),
        findsNothing,
      );
      expect(find.text('Check again'), findsOneWidget);

      fail = false;
      snapshot = {
        'run': {
          'id': 'r1',
          'status': 'failed',
          'failureReason': 'Refreshed failure',
        },
        'interactions': <Object?>[],
      };
      await tester.tap(find.text('Check again'));
      await tester.pumpAndSettle();
      expect(reads, 3);
      expect(_workCard(tester).status, ResultStatus.failed);
      expect(_inCard(find.text('Refreshed failure')), findsOneWidget);
      expect(find.text('Check again'), findsNothing);
      expect(gateway.sent('POST', '/api/sessions/s-nightly/commands'), isEmpty);
    },
  );

  testWidgets(
    'a work card inserted by a new message unfolds once; history stays static',
    (tester) async {
      final fixture = ConversationFixture();
      fixture.workTab.sessions.add(
        sessionJson(
          's-second',
          'Second work',
          node: 'CI-runner',
          runStatus: 'waiting_input',
          updatedAt: at(10, 50),
        ),
      );
      final (gateway, _) = await _pump(
        tester,
        fixture,
        reduceMotion: false,
        settle: false,
        height: 1200,
        configure: (gateway) {
          gateway.json['GET /api/pot-works/w2'] = (_) => {
            'work': {
              'id': 'w2',
              'potId': 'p-tester',
              'sessionId': 's-second',
              'workspaceId': 'ci:pirc',
              'title': 'Second work',
              'state': 'open',
            },
          };
        },
      );
      await _pumpUntil(
        tester,
        find.byKey(_cardKey),
        step: const Duration(milliseconds: 10),
      );
      expect(_cardOpacity(tester, _cardKey), 1);
      expect(tester.getSize(find.byKey(_cardKey)).height, greaterThan(0));

      fixture.messages.add(
        messageJson(
          6,
          '',
          authorKind: 'system',
          card: {'kind': 'work', 'workId': 'w2', 'sessionId': 's-second'},
          createdAt: at(10, 50),
        ),
      );
      _hint(gateway, 'threads_changed');
      const newKey = ValueKey('card-work-w2');
      await _pumpUntil(
        tester,
        find.byKey(newKey),
        step: const Duration(milliseconds: 1),
      );
      final firstHeight = tester.getSize(find.byKey(newKey)).height;
      final firstOpacity = _cardOpacity(tester, newKey);
      expect(firstOpacity, lessThan(1));
      expect(firstHeight, greaterThanOrEqualTo(0));

      await tester.pump(const Duration(milliseconds: 150));
      final midHeight = tester.getSize(find.byKey(newKey)).height;
      final midOpacity = _cardOpacity(tester, newKey);
      expect(midHeight, greaterThan(firstHeight));
      expect(midOpacity, greaterThan(firstOpacity));
      expect(midOpacity, lessThan(1));

      await tester.pump(const Duration(milliseconds: 150));
      final fullHeight = tester.getSize(find.byKey(newKey)).height;
      expect(fullHeight, greaterThan(midHeight));
      expect(_cardOpacity(tester, newKey), 1);
      expect(_cardOpacity(tester, _cardKey), 1);
    },
  );

  testWidgets('a backfilled older work card is static when it first appears', (
    tester,
  ) async {
    final fixture = ConversationFixture();
    fixture.messages = [
      messageJson(5, 'Anything new?', authorKind: 'user', createdAt: at(9)),
    ];
    final (gateway, _) = await _pump(tester, fixture);
    expect(find.byKey(_cardKey), findsNothing);

    fixture.messages.insert(
      0,
      messageJson(
        4,
        '',
        authorKind: 'system',
        card: {'kind': 'work', 'workId': 'w1', 'sessionId': 's-nightly'},
        createdAt: at(8),
      ),
    );
    _hint(gateway, 'threads_changed');
    await _pumpUntil(tester, find.byKey(_cardKey));
    expect(_cardOpacity(tester, _cardKey), 1);
    expect(tester.getSize(find.byKey(_cardKey)).height, greaterThan(0));
  });

  testWidgets('history and recycled work-card rows stay at the end state', (
    tester,
  ) async {
    final fixture = ConversationFixture();
    fixture.messages = [
      messageJson(
        1,
        '',
        authorKind: 'system',
        card: {'kind': 'work', 'workId': 'w1', 'sessionId': 's-nightly'},
        createdAt: at(8),
      ),
      for (var i = 2; i <= 45; i++)
        messageJson(
          i,
          'History message $i',
          authorId: 'p-butler',
          createdAt: at(8, i),
        ),
    ];
    final (_, _) = await _pump(tester, fixture, height: 600);
    expect(find.byKey(_cardKey), findsNothing);

    final scrollable = find.descendant(
      of: find.byKey(const ValueKey('thread-list')),
      matching: find.byType(Scrollable),
    );
    final position = tester.state<ScrollableState>(scrollable).position;
    position.jumpTo(position.maxScrollExtent);
    await _pumpUntil(tester, find.byKey(_cardKey));
    expect(_cardOpacity(tester, _cardKey), 1);
    expect(tester.getSize(find.byKey(_cardKey)).height, greaterThan(0));

    position.jumpTo(0);
    await tester.pump();
    expect(find.byKey(_cardKey), findsNothing);
    position.jumpTo(position.maxScrollExtent);
    await _pumpUntil(tester, find.byKey(_cardKey));
    expect(_cardOpacity(tester, _cardKey), 1);
    expect(tester.getSize(find.byKey(_cardKey)).height, greaterThan(0));
  });

  testWidgets('a verified round shows the green check and real counts', (
    tester,
  ) async {
    final fixture = ConversationFixture();
    _setLive(fixture, null);
    final (gateway, _) = await _pump(
      tester,
      fixture,
      configure: (gateway) {
        setRunChecksCapability(gateway);
        gateway.json['GET /api/sessions/s-nightly/snapshot'] = (_) => {
          'run': {
            'id': 'r1',
            'status': 'succeeded',
            'verification': verifiedRoundJson(passed: 32),
          },
          'interactions': <Object?>[],
        };
      },
    );
    expect(
      gateway.socket('/api/hints')!.target.queryParameters,
      contains('runChecks'),
    );
    expect(_workCard(tester).status, ResultStatus.completed);
    expect(_indicator(tester).status, ResultStatus.completed);
    expect(_indicator(tester).semanticLabel, 'Checks passed');
    expect(_indicator(tester).liveRegion, isTrue);
    expect(_inCard(find.byType(ProgressRing)), findsOneWidget);
    expect(
      _inCard(find.textContaining('Checks passed', findRichText: true)),
      findsOneWidget,
    );
    expect(_inCard(find.text('32 passed, 0 failed')), findsOneWidget);
    expect(
      _inCard(find.textContaining('Run finished', findRichText: true)),
      findsNothing,
    );
    expect(find.bySemanticsLabel(RegExp(r'Checks passed')), findsOneWidget);
    expect(
      gateway.sent('POST', '/api/sessions/s-nightly/checks'),
      isEmpty,
      reason: 'the card never checks again by itself',
    );
  });

  testWidgets('an older Gateway without runChecks keeps the neutral result', (
    tester,
  ) async {
    final fixture = ConversationFixture();
    _setLive(fixture, null);
    await _pump(
      tester,
      fixture,
      configure: (gateway) {
        gateway.json['GET /api/sessions/s-nightly/snapshot'] = (_) => {
          'run': {
            'id': 'r1',
            'status': 'succeeded',
            'verification': verifiedRoundJson(passed: 32),
          },
          'interactions': <Object?>[],
        };
      },
    );
    expect(_workCard(tester).status, ResultStatus.partial);
    expect(_inCard(find.byType(ProgressRing)), findsNothing);
    expect(
      _inCard(find.textContaining('Run finished', findRichText: true)),
      findsOneWidget,
    );
    expect(
      _inCard(find.textContaining('Checks passed', findRichText: true)),
      findsNothing,
    );
    expect(_inCard(find.textContaining('32 passed')), findsNothing);
  });

  testWidgets(
    'a checks round updates in place through run_checks_changed; checking '
    'and verified share identity, a new round gets a new one',
    (tester) async {
      final fixture = ConversationFixture();
      _setLive(fixture, null);
      var snapshot = <String, Object?>{
        'run': {
          'id': 'r1',
          'status': 'succeeded',
          'verification': verificationRoundJson(
            id: 'round-1',
            seq: 1,
            outcome: 'checking',
            checks: [checkSpecJson()],
          ),
        },
        'interactions': <Object?>[],
      };
      var reads = 0;
      final (gateway, _) = await _pump(
        tester,
        fixture,
        configure: (gateway) {
          setRunChecksCapability(gateway);
          gateway.json['GET /api/sessions/s-nightly/snapshot'] = (_) {
            reads++;
            return snapshot;
          };
        },
      );
      expect(reads, 1);
      expect(_workCard(tester).status, ResultStatus.running);
      expect(_indicator(tester).status, ResultStatus.running);
      expect(_indicator(tester).semanticLabel, 'Running checks');
      expect(
        _inCard(find.textContaining('Running checks', findRichText: true)),
        findsOneWidget,
      );
      final checkingKey = _indicator(tester).key;
      expect(_workCard(tester).identity, contains('round-1'));

      snapshot = {
        'run': {
          'id': 'r1',
          'status': 'succeeded',
          'verification': verifiedRoundJson(id: 'round-1', seq: 1),
        },
        'interactions': <Object?>[],
      };
      _checksHint(gateway, 's-nightly');
      await tester.pumpAndSettle();
      expect(reads, 2);
      expect(_workCard(tester).status, ResultStatus.completed);
      expect(_indicator(tester).status, ResultStatus.completed);
      expect(_indicator(tester).key, checkingKey);
      expect(_inCard(find.text('32 passed, 0 failed')), findsOneWidget);

      snapshot = {
        'run': {
          'id': 'r1',
          'status': 'succeeded',
          'verification': verificationRoundJson(
            id: 'round-2',
            seq: 2,
            outcome: 'checking',
            checks: [checkSpecJson()],
          ),
        },
        'interactions': <Object?>[],
      };
      _checksHint(gateway, 's-nightly');
      await tester.pumpAndSettle();
      expect(reads, 3);
      expect(_workCard(tester).status, ResultStatus.running);
      expect(_indicator(tester).key, isNot(checkingKey));
      expect(_workCard(tester).identity, contains('round-2'));
      expect(gateway.sent('POST', '/api/sessions/s-nightly/checks'), isEmpty);
    },
  );

  testWidgets('a checks hint is scoped to one session and never resends', (
    tester,
  ) async {
    final fixture = ConversationFixture();
    fixture.workTab.sessions.add(
      sessionJson(
        's-second',
        'Second work',
        node: 'CI-runner',
        updatedAt: at(10, 48),
      ),
    );
    fixture.messages.add(
      messageJson(
        6,
        '',
        authorKind: 'system',
        card: {'kind': 'work', 'workId': 'w2', 'sessionId': 's-second'},
        createdAt: at(10, 48),
      ),
    );
    _setLive(fixture, null);
    var firstReads = 0;
    var secondReads = 0;
    final (gateway, _) = await _pump(
      tester,
      fixture,
      configure: (gateway) {
        setRunChecksCapability(gateway);
        gateway.json['GET /api/pot-works/w2'] = (_) => {
          'work': {
            'id': 'w2',
            'potId': 'p-tester',
            'sessionId': 's-second',
            'workspaceId': 'ci:pirc',
            'title': 'Second work',
            'state': 'open',
          },
        };
        gateway.json['GET /api/sessions/s-nightly/snapshot'] = (_) {
          firstReads++;
          return {
            'run': {
              'id': 'r1',
              'status': 'succeeded',
              'verification': verifiedRoundJson(runId: 'r1'),
            },
            'interactions': <Object?>[],
          };
        };
        gateway.json['GET /api/sessions/s-second/snapshot'] = (_) {
          secondReads++;
          return {
            'run': {
              'id': 'r2',
              'status': 'succeeded',
              'verification': verificationRoundJson(
                id: 'round-b',
                runId: 'r2',
                outcome: 'checksFailed',
                checks: [checkSpecJson()],
                results: [checkResultJson(state: 'failed', exitCode: 1)],
              ),
            },
            'interactions': <Object?>[],
          };
        };
      },
    );
    expect((firstReads, secondReads), (1, 1));
    expect(_workCard(tester).status, ResultStatus.completed);
    const secondKey = ValueKey('card-work-w2');
    expect(
      tester.widget<WorkCard>(find.byKey(secondKey)).status,
      ResultStatus.partial,
    );

    _checksHint(gateway, 's-second');
    await tester.pumpAndSettle();
    expect((firstReads, secondReads), (1, 2));
    expect(_workCard(tester).status, ResultStatus.completed);

    _checksHint(gateway, 's-nightly');
    await tester.pumpAndSettle();
    expect((firstReads, secondReads), (2, 2));
    expect(
      tester.widget<WorkCard>(find.byKey(secondKey)).status,
      ResultStatus.partial,
    );
    expect(gateway.sent('POST', '/api/sessions/s-nightly/checks'), isEmpty);
    expect(gateway.sent('POST', '/api/sessions/s-second/checks'), isEmpty);
  });

  testWidgets(
    'a refresh hides the previous round until its new snapshot arrives',
    (tester) async {
      final fixture = ConversationFixture();
      _setLive(fixture, null);
      final next = Completer<ApiResponse>();
      var first = true;
      final (gateway, _) = await _pump(
        tester,
        fixture,
        configure: (gateway) {
          setRunChecksCapability(gateway);
          gateway.json.remove('GET /api/sessions/s-nightly/snapshot');
          gateway.routes.insert(0, (request) {
            if (request.method != 'GET' ||
                request.path != '/api/sessions/s-nightly/snapshot') {
              return null;
            }
            if (first) {
              first = false;
              return reply(200, {
                'run': {
                  'id': 'r1',
                  'status': 'succeeded',
                  'verification': verifiedRoundJson(passed: 32),
                },
                'interactions': <Object?>[],
              });
            }
            return next.future;
          });
        },
      );
      expect(_inCard(find.text('32 passed, 0 failed')), findsOneWidget);

      _checksHint(gateway, 's-nightly');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1));
      expect(
        _inCard(find.textContaining('Checks passed', findRichText: true)),
        findsNothing,
      );
      expect(_inCard(find.text('32 passed, 0 failed')), findsNothing);
      expect(_inCard(find.byType(ProgressRing)), findsNothing);
      expect(find.byKey(_cardKey), findsOneWidget);

      next.complete(
        reply(200, {
          'run': {
            'id': 'r1',
            'status': 'succeeded',
            'verification': verificationRoundJson(
              id: 'round-2',
              seq: 2,
              outcome: 'checking',
              checks: [checkSpecJson()],
            ),
          },
          'interactions': <Object?>[],
        }),
      );
      await tester.pumpAndSettle();
      expect(_workCard(tester).status, ResultStatus.running);
      expect(_indicator(tester).semanticLabel, 'Running checks');
      expect(_inCard(find.textContaining('32 passed')), findsNothing);
    },
  );

  testWidgets(
    'the checking ring closes into the check in place on verified; a failed '
    'round never passes through it',
    (tester) async {
      final fixture = ConversationFixture();
      _setLive(fixture, null);
      var snapshot = <String, Object?>{
        'run': {
          'id': 'r1',
          'status': 'succeeded',
          'verification': verificationRoundJson(
            id: 'round-1',
            seq: 1,
            outcome: 'checking',
            checks: [checkSpecJson()],
          ),
        },
        'interactions': <Object?>[],
      };
      final (gateway, _) = await _pump(
        tester,
        fixture,
        settle: false,
        reduceMotion: false,
        configure: (gateway) {
          setRunChecksCapability(gateway);
          gateway.json['GET /api/sessions/s-nightly/snapshot'] = (_) =>
              snapshot;
        },
      );
      await _pumpUntil(
        tester,
        find.textContaining('Running checks', findRichText: true),
        step: const Duration(milliseconds: 10),
      );
      expect(_workCard(tester).status, ResultStatus.running);
      expect(_indicator(tester).status, ResultStatus.running);
      expect(_inCard(find.byType(ProgressRing)), findsOneWidget);
      final key = _indicator(tester).key;
      await tester.pump(const Duration(milliseconds: 450));

      snapshot = {
        'run': {
          'id': 'r1',
          'status': 'succeeded',
          'verification': verifiedRoundJson(id: 'round-1', seq: 1),
        },
        'interactions': <Object?>[],
      };
      _checksHint(gateway, 's-nightly');
      for (
        var i = 0;
        i < 120 && _workCard(tester).status != ResultStatus.completed;
        i++
      ) {
        await tester.pump(const Duration(milliseconds: 5));
      }
      expect(_workCard(tester).status, ResultStatus.completed);
      expect(_indicator(tester).status, ResultStatus.completed);
      expect(_indicator(tester).key, key);
      expect(_inCard(find.text('32 passed, 0 failed')), findsOneWidget);
      expect(
        _inCard(find.textContaining('Checks passed', findRichText: true)),
        findsOneWidget,
      );
      expect(find.bySemanticsLabel(RegExp('Checks passed')), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 1800));
      expect(
        tester.widget<ProgressRing>(_inCard(find.byType(ProgressRing))).status,
        ProgressRingStatus.completed,
      );

      snapshot = {
        'run': {
          'id': 'r1',
          'status': 'succeeded',
          'verification': verificationRoundJson(
            id: 'round-2',
            seq: 2,
            outcome: 'checksFailed',
            checks: [checkSpecJson()],
            results: [checkResultJson(state: 'failed', exitCode: 1)],
          ),
        },
        'interactions': <Object?>[],
      };
      _checksHint(gateway, 's-nightly');
      for (
        var i = 0;
        i < 120 && _workCard(tester).status != ResultStatus.partial;
        i++
      ) {
        await tester.pump(const Duration(milliseconds: 5));
      }
      expect(_workCard(tester).status, ResultStatus.partial);
      expect(_indicator(tester).status, ResultStatus.partial);
      expect(_indicator(tester).key, isNot(key));
      expect(_inCard(find.byType(ProgressRing)), findsNothing);
      expect(
        _inCard(find.textContaining('Checks passed', findRichText: true)),
        findsNothing,
      );
      await tester.pump(const Duration(milliseconds: 500));
    },
  );

  testWidgets('a round for another run is never shown as this run\'s success', (
    tester,
  ) async {
    final fixture = ConversationFixture();
    _setLive(fixture, null);
    final (gateway, _) = await _pump(
      tester,
      fixture,
      configure: (gateway) {
        setRunChecksCapability(gateway);
        gateway.json['GET /api/sessions/s-nightly/snapshot'] = (_) => {
          'run': {
            'id': 'r2',
            'status': 'succeeded',
            'verification': verifiedRoundJson(
              id: 'round-old',
              runId: 'r1',
              passed: 99,
            ),
          },
          'interactions': <Object?>[],
        };
      },
    );
    expect(_workCard(tester).status, ResultStatus.unknown);
    expect(_indicator(tester).status, ResultStatus.unknown);
    expect(
      _inCard(find.textContaining('Checks passed', findRichText: true)),
      findsNothing,
    );
    expect(_inCard(find.textContaining('99 passed')), findsNothing);
    expect(
      _inCard(find.textContaining('Checks unknown', findRichText: true)),
      findsOneWidget,
    );
    expect(gateway.sent('POST', '/api/sessions/s-nightly/checks'), isEmpty);
  });
}
