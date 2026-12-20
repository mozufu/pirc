import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/router.dart';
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

Uri _location(ProviderContainer container) =>
    container.read(routerProvider).routeInformationProvider.value.uri;

Finder _inCard(Finder matching) =>
    find.descendant(of: find.byKey(_cardKey), matching: matching);

WorkCard _workCard(WidgetTester tester) =>
    tester.widget<WorkCard>(find.byKey(_cardKey));

ResultIndicator _indicator(WidgetTester tester) =>
    tester.widget<ResultIndicator>(_inCard(find.byType(ResultIndicator)));

Future<(FakeGateway, ProviderContainer)> _pump(
  WidgetTester tester,
  ConversationFixture fixture, {
  void Function(FakeGateway gateway)? configure,
  double width = 375,
  double height = 1600,
}) async {
  final gateway = fixture.install();
  configure?.call(gateway);
  final container = await pumpApp(
    tester,
    gateway: gateway,
    width: width,
    height: height,
    location: '/chat?open=pot:p-butler',
    overrides: [clockProvider.overrideWithValue(() => fixedNow)],
    reduceMotion: true,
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

  testWidgets('a reconnect hint re-reads an unknown result without resending', (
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
    expect(_workCard(tester).status, ResultStatus.unknown);
    expect(snapshotReads, 1);

    failed = false;
    _hint(gateway, 'sessions_changed');
    await tester.pumpAndSettle();

    expect(snapshotReads, 2);
    expect(_workCard(tester).status, ResultStatus.partial);
    expect(
      _inCard(find.textContaining('Run finished', findRichText: true)),
      findsOneWidget,
    );
    expect(gateway.sent('POST', '/api/sessions/s-nightly/commands'), isEmpty);
  });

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
}
