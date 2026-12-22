import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/connection.dart';
import 'package:pirc_app/src/work/session_controller.dart';
import 'package:pirc_client/pirc_client.dart';

import 'support/harness.dart';
import 'support/session_fixture.dart';

const _binding = {
  'version': 1,
  'membership': {'revision': 3, 'legacyWorkspaceId': 'm3air:notes'},
  'execution': {
    'generation': 7,
    'workspaceId': 'm3air:notes',
    'nodeId': null,
    'modeId': 'default',
  },
};

const _models = [
  {
    'provider': 'anthropic',
    'id': 'opus',
    'name': 'Opus',
    'reasoning': true,
    'thinkingLevels': ['low', 'medium', 'high', 'max'],
  },
];

Map<String, Object?> _runChecksCapabilities() {
  final base = capabilitiesJson();
  return {
    ...base,
    'features': {
      ...(base['features']! as Map<String, Object?>),
      'runChecks': {'supported': true, 'enabled': true, 'version': 1},
    },
  };
}

Map<String, Object?> _round({
  String roundId = 'round-1',
  String runId = 'run-1',
  int seq = 1,
  String outcome = 'checking',
  String? reason,
  String trigger = 'runEnded',
  List<Map<String, Object?>> results = const [],
}) => {
  'roundId': roundId,
  'runId': runId,
  'seq': seq,
  'trigger': trigger,
  'outcome': outcome,
  'reason': ?reason,
  'settingsRevision': 1,
  'timeoutSeconds': 600,
  'startedAt': 100,
  if (outcome != 'checking') 'finishedAt': 900,
  'checks': [
    {'name': 'Tests', 'command': 'cargo test'},
  ],
  'results': results,
};

Map<String, Object?> _copy(Map<String, Object?> json) =>
    jsonDecode(jsonEncode(json)) as Map<String, Object?>;

class _RunChecksGateway extends FakeGateway {
  _RunChecksGateway({super.capabilities});

  /// Snapshot replies to use before the fixture's current snapshot.
  final snapshotReplies = <Future<ApiResponse> Function()>[];

  @override
  Future<ApiResponse> answer(ApiRequest request) async {
    if (request.method == 'GET' &&
        request.path == '/api/sessions/s2/snapshot' &&
        snapshotReplies.isNotEmpty) {
      requests.add(request);
      return snapshotReplies.removeAt(0)();
    }
    return super.answer(request);
  }
}

class _RunChecksWork {
  _RunChecksWork({Map<String, Object?>? capabilities})
    : gateway = _RunChecksGateway(
        capabilities: capabilities ?? _runChecksCapabilities(),
      ) {
    final s = FixtureSession('joined-mid-stream.json');
    session = s;
    (s.snapshot['session']! as Map)['binding'] = _binding;
    s.snapshot['agent'] = {
      'model': {'provider': 'anthropic', 'id': 'opus'},
      'thinkingLevel': 'medium',
    };
    s.snapshot['run'] = {
      'id': 'run-1',
      'status': 'succeeded',
      'startedAt': 1000,
      'endedAt': 2000,
    };
    s.install(gateway);
    gateway.json['GET /api/models'] = (_) => {'models': _models};
  }

  final _RunChecksGateway gateway;
  late final FixtureSession session;

  int _nextSequence = 5;

  int snapshots() => gateway.sent('GET', '/api/sessions/s2/snapshot').length;

  int checkWrites() => gateway.sent('POST', '/api/sessions/s2/checks').length;

  int commandWrites() =>
      gateway.sent('POST', '/api/sessions/s2/commands').length;

  int controlAcquires() =>
      gateway.sent('POST', '/api/sessions/s2/control/acquire').length;

  int eventSockets() => gateway.sockets
      .where((socket) => socket.target.path == '/api/events')
      .length;

  int hintSockets() => gateway.sockets
      .where((socket) => socket.target.path == '/api/hints')
      .length;

  int activeEventSockets() => gateway.sockets
      .where(
        (socket) =>
            socket.target.path == '/api/events' && !socket.closedByClient,
      )
      .length;

  FakeEventSocket? hintSocketOrNull() {
    for (final socket in gateway.sockets.reversed) {
      if (socket.target.path == '/api/hints') return socket;
    }
    return null;
  }

  FakeEventSocket hintSocket() => hintSocketOrNull()!;

  FakeEventSocket sessionSocket() => gateway.sockets.lastWhere(
    (socket) =>
        socket.target.path == '/api/events' &&
        socket.target.queryParameters['sessionId'] == 's2',
  );

  void setVerification(Map<String, Object?>? verification) {
    final run = session.snapshot['run']! as Map<String, Object?>;
    if (verification == null) {
      run.remove('verification');
    } else {
      run['verification'] = verification;
    }
  }

  void pushChecksHint([String sessionId = 's2']) {
    hintSocket().push({'type': 'run_checks_changed', 'sessionId': sessionId});
  }

  void pushRound({String roundId = 'round-1', String outcome = 'checking'}) {
    sessionSocket().push({
      'sessionId': 's2',
      'epoch': 1,
      'sequence': _nextSequence++,
      'type': 'run_checks_round',
      'timestamp': 0,
      'data': {
        'sessionId': 's2',
        'runId': 'run-1',
        'roundId': roundId,
        'outcome': outcome,
      },
    });
  }
}

Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() condition, {
  int times = 50,
}) async {
  for (var i = 0; i < times && !condition(); i++) {
    await tester.pump();
  }
}

CheckOutcome? _outcome(ProviderContainer container) =>
    container.read(sessionControllerProvider('s2')).state?.run?.checkOutcome;

CheckRound? _verification(ProviderContainer container) =>
    container.read(sessionControllerProvider('s2')).state?.run?.verification;

// A checking round animates continuously. Wait for the live streams, not
// for the progress ring to stop scheduling frames.
Future<ProviderContainer> _openChecking(
  WidgetTester tester,
  _RunChecksWork work,
) async {
  final container = await pumpApp(
    tester,
    gateway: work.gateway,
    location: '/work?open=s2',
    settle: false,
  );
  await _pumpUntil(
    tester,
    () => work.activeEventSockets() == 1 && work.hintSocketOrNull() != null,
  );
  await tester.pump();
  expect(_outcome(container), CheckOutcome.checking);
  return container;
}

void main() {
  appTest('an immediate reload shares the scheduled first open', (
    tester,
  ) async {
    final work = _RunChecksWork();
    final container = await pumpApp(
      tester,
      gateway: work.gateway,
      location: '/work',
    );
    final provider = sessionControllerProvider('s2');
    final subscription = container.listen(provider, (_, _) {});
    addTearDown(subscription.close);
    unawaited(container.read(provider.notifier).reload());
    await tester.pumpAndSettle();
    expect(work.snapshots(), 1);
    expect(work.eventSockets(), 1);
    expect(work.controlAcquires(), 1);
  });

  appTest(
    'a hint while the first snapshot is pending is coalesced into one stream '
    'and one control attempt',
    (tester) async {
      final work = _RunChecksWork();
      work.setVerification(_round(roundId: 'round-checking'));
      final stale = _copy(work.session.snapshot);
      final initial = Completer<ApiResponse>();
      work.gateway.snapshotReplies.add(() => initial.future);
      final container = await pumpApp(
        tester,
        gateway: work.gateway,
        location: '/work?open=s2',
        settle: false,
      );
      await _pumpUntil(
        tester,
        () => work.snapshots() == 1 && work.hintSocketOrNull() != null,
      );
      expect(work.snapshots(), 1);
      expect(work.eventSockets(), 0);
      expect(work.controlAcquires(), 0);

      // The hint arrives before the first snapshot completes.
      work.setVerification(
        _round(roundId: 'round-verified', outcome: 'verified'),
      );
      work.pushChecksHint();
      await tester.pump();
      await tester.pump();
      expect(
        work.snapshots(),
        1,
        reason: 'a hint waits for the read already in flight',
      );
      expect(work.eventSockets(), 0);
      expect(work.controlAcquires(), 0);

      initial.complete(reply(200, stale));
      await _pumpUntil(
        tester,
        () =>
            work.snapshots() == 2 &&
            _outcome(container) == CheckOutcome.verified,
      );
      await tester.pumpAndSettle();
      expect(work.snapshots(), 2);
      expect(_outcome(container), CheckOutcome.verified);
      expect(_verification(container)?.id, 'round-verified');
      expect(work.eventSockets(), 1);
      expect(work.activeEventSockets(), 1);
      expect(work.controlAcquires(), 1);
      expect(work.checkWrites(), 0);
      expect(work.commandWrites(), 0);
    },
  );

  appTest(
    'a hint during a reconnect snapshot open does not start another stream '
    'or control attempt',
    (tester) async {
      final work = _RunChecksWork();
      final container = await pumpApp(
        tester,
        gateway: work.gateway,
        location: '/work?open=s2',
      );
      expect(work.eventSockets(), 1);
      expect(work.controlAcquires(), 1);

      work.setVerification(_round(roundId: 'round-checking'));
      final stale = _copy(work.session.snapshot);
      final reconnect = Completer<ApiResponse>();
      work.gateway.snapshotReplies.add(() => reconnect.future);
      await container.read(connectionProvider.notifier).start();
      await _pumpUntil(
        tester,
        () => work.snapshots() == 2 && work.hintSockets() >= 2,
      );
      expect(work.snapshots(), 2);
      expect(work.activeEventSockets(), 0);

      work.setVerification(
        _round(roundId: 'round-verified', outcome: 'verified'),
      );
      work.pushChecksHint();
      await tester.pump();
      await tester.pump();
      expect(
        work.snapshots(),
        2,
        reason: 'the reconnect snapshot read is still in flight',
      );
      expect(work.activeEventSockets(), 0);
      expect(work.controlAcquires(), 1);

      reconnect.complete(reply(200, stale));
      await _pumpUntil(
        tester,
        () =>
            work.snapshots() == 3 &&
            _outcome(container) == CheckOutcome.verified,
      );
      await tester.pumpAndSettle();
      expect(work.snapshots(), 3);
      expect(_outcome(container), CheckOutcome.verified);
      expect(_verification(container)?.id, 'round-verified');
      expect(work.activeEventSockets(), 1);
      expect(work.controlAcquires(), 2);
      expect(work.checkWrites(), 0);
      expect(work.commandWrites(), 0);
    },
  );

  appTest('a hint after a failed first snapshot stays read only', (
    tester,
  ) async {
    final work = _RunChecksWork();
    var failing = true;
    work.gateway.json['GET /api/sessions/s2/snapshot'] = (_) => failing
        ? apiError(503, 'node_offline', 'The node is offline')
        : work.session.snapshot;
    final container = await pumpApp(
      tester,
      gateway: work.gateway,
      location: '/work?open=s2',
    );
    expect(work.snapshots(), 1);
    expect(work.eventSockets(), 0);
    expect(work.controlAcquires(), 0);
    expect(container.read(sessionControllerProvider('s2')).error, isNotNull);

    failing = false;
    work.setVerification(
      _round(roundId: 'round-verified', outcome: 'verified'),
    );
    work.pushChecksHint();
    await tester.pump();
    await tester.pump();
    await tester.pumpAndSettle();
    expect(
      work.snapshots(),
      1,
      reason: 'a hint does not open a session whose first snapshot failed',
    );
    expect(work.eventSockets(), 0);
    expect(work.controlAcquires(), 0);
    expect(work.checkWrites(), 0);
    expect(work.commandWrites(), 0);

    // The explicit Try again path still opens the session and its stream.
    await container.read(sessionControllerProvider('s2').notifier).reload();
    await tester.pumpAndSettle();
    expect(work.snapshots(), 2);
    expect(work.eventSockets(), 1);
    expect(work.controlAcquires(), 1);
  });

  appTest(
    'a run_checks_changed hint refreshes only its session and never polls or '
    'writes',
    (tester) async {
      final work = _RunChecksWork();
      final container = await pumpApp(
        tester,
        gateway: work.gateway,
        location: '/work?open=s2',
      );
      expect(
        work.hintSocket().target.queryParameters['runChecks'],
        '1',
        reason: 'a Gateway announcing runChecks is asked for its hint',
      );
      expect(_outcome(container), CheckOutcome.unverified);

      final reads = work.snapshots();
      work.pushChecksHint('another-session');
      await tester.pump();
      await tester.pump();
      expect(work.snapshots(), reads, reason: 'the hint names one session');

      work.setVerification(_round(roundId: 'round-checking'));
      work.pushChecksHint();
      await _pumpUntil(tester, () => work.snapshots() == reads + 1);
      await tester.pump();
      expect(work.snapshots(), reads + 1);
      expect(_outcome(container), CheckOutcome.checking);
      expect(_verification(container)?.id, 'round-checking');

      final beforeIdle = work.snapshots();
      await tester.pump(const Duration(seconds: 5));
      await tester.pump();
      expect(work.snapshots(), beforeIdle, reason: 'no polling');
      expect(work.checkWrites(), 0);
      expect(work.commandWrites(), 0);
    },
  );

  appTest(
    'a run_checks_round event rereads the snapshot and a late result cannot '
    'replace the newest round',
    (tester) async {
      final work = _RunChecksWork();
      work.setVerification(_round(roundId: 'round-1'));
      final container = await _openChecking(tester, work);

      final reads = work.snapshots();
      work.setVerification(
        _round(
          roundId: 'round-2',
          seq: 2,
          outcome: 'verified',
          results: [
            {
              'name': 'Tests',
              'command': 'cargo test',
              'state': 'passed',
              'exitCode': 0,
              'durationMs': 1200,
            },
          ],
        ),
      );
      work.pushRound(roundId: 'round-2', outcome: 'verified');
      await _pumpUntil(tester, () => work.snapshots() == reads + 1);
      await tester.pump();
      expect(_outcome(container), CheckOutcome.verified);
      expect(_verification(container)?.id, 'round-2');

      // An older round's result arrives late; the snapshot still names the
      // newest round, so the state stays verified.
      work.pushRound(roundId: 'round-1', outcome: 'checksFailed');
      await _pumpUntil(tester, () => work.snapshots() == reads + 2);
      await tester.pump();
      expect(_outcome(container), CheckOutcome.verified);
      expect(_verification(container)?.id, 'round-2');

      // A superseded round is unknown and offers Check again, never a pass.
      work.setVerification(
        _round(
          roundId: 'round-2',
          seq: 2,
          outcome: 'unknown',
          reason: 'superseded',
        ),
      );
      work.pushChecksHint();
      await _pumpUntil(tester, () => work.snapshots() == reads + 3);
      await tester.pump();
      expect(_outcome(container), CheckOutcome.unknown);
      expect(_verification(container)?.reason, CheckReason.superseded);
      expect(_outcome(container)?.canCheckAgain, isTrue);
      expect(work.checkWrites(), 0);
      expect(work.commandWrites(), 0);
    },
  );

  appTest('a refresh requested while a snapshot read is in flight reads again '
      'instead of keeping the stale round', (tester) async {
    final work = _RunChecksWork();
    work.setVerification(_round(roundId: 'round-checking'));
    final container = await _openChecking(tester, work);
    final stale = _copy(work.session.snapshot);
    final first = Completer<ApiResponse>();
    work.gateway.snapshotReplies.add(() => first.future);
    final reads = work.snapshots();

    work.pushChecksHint();
    await _pumpUntil(tester, () => work.snapshots() == reads + 1);
    expect(work.snapshots(), reads + 1);

    // The round ends before the stale read returns.
    work.setVerification(
      _round(roundId: 'round-verified', outcome: 'verified'),
    );
    work.pushRound(roundId: 'round-verified', outcome: 'verified');
    await tester.pump();
    expect(
      work.snapshots(),
      reads + 1,
      reason: 'one read at a time while the first is still pending',
    );

    first.complete(reply(200, stale));
    await _pumpUntil(tester, () => work.snapshots() == reads + 2);
    await tester.pump();
    expect(_outcome(container), CheckOutcome.verified);
    expect(_verification(container)?.id, 'round-verified');
    expect(work.checkWrites(), 0);
  });

  appTest('the session reload API coalesces overlapping reads for the latest '
      'snapshot', (tester) async {
    final work = _RunChecksWork();
    work.setVerification(_round(roundId: 'round-checking'));
    final container = await _openChecking(tester, work);
    final stale = _copy(work.session.snapshot);
    final first = Completer<ApiResponse>();
    work.gateway.snapshotReplies.add(() => first.future);
    final reads = work.snapshots();

    final reload = container.read(sessionControllerProvider('s2').notifier);
    final pending = reload.reload();
    await _pumpUntil(tester, () => work.snapshots() == reads + 1);
    work.setVerification(
      _round(roundId: 'round-verified', outcome: 'verified'),
    );
    final second = reload.reload();
    await tester.pump();
    first.complete(reply(200, stale));

    await Future.wait([pending, second]);
    await tester.pumpAndSettle();
    expect(work.snapshots(), reads + 2);
    expect(_outcome(container), CheckOutcome.verified);
    expect(_verification(container)?.id, 'round-verified');
  });

  appTest(
    'a hint socket reconnect rereads a session that has run checks hints',
    (tester) async {
      final work = _RunChecksWork();
      final container = await pumpApp(
        tester,
        gateway: work.gateway,
        location: '/work?open=s2',
      );
      work.setVerification(_round(roundId: 'round-checking'));
      work.pushChecksHint();
      await _pumpUntil(
        tester,
        () => _outcome(container) == CheckOutcome.checking,
      );
      await tester.pump();
      final reads = work.snapshots();

      work.setVerification(
        _round(roundId: 'round-verified', outcome: 'verified'),
      );
      work.hintSocket().serverClose(1006);
      await tester.pump();
      expect(container.read(connectionProvider).phase, ConnectionPhase.online);
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(work.snapshots(), reads + 1);
      expect(_outcome(container), CheckOutcome.verified);
      expect(_verification(container)?.id, 'round-verified');
    },
  );

  appTest(
    'offline retry reads a fresh verification snapshot without polling or '
    'writing',
    (tester) async {
      final work = _RunChecksWork();
      final container = await pumpApp(
        tester,
        gateway: work.gateway,
        location: '/work?open=s2',
      );
      work.gateway.sendError = const TransportException('down');
      await container.read(connectionProvider.notifier).start();
      await tester.pump();
      expect(container.read(connectionProvider).phase, ConnectionPhase.offline);
      await tester.pump();
      final readsWhileOffline = work.snapshots();
      await tester.pump(const Duration(seconds: 5));
      expect(work.snapshots(), readsWhileOffline, reason: 'no polling offline');

      work.setVerification(
        _round(roundId: 'round-verified', outcome: 'verified'),
      );
      work.gateway.sendError = null;
      container.read(connectionProvider.notifier).retryNow();
      await tester.pump();
      await tester.pumpAndSettle();
      expect(container.read(connectionProvider).phase, ConnectionPhase.online);
      expect(_outcome(container), CheckOutcome.verified);
      final settledReads = work.snapshots();
      await tester.pump(const Duration(seconds: 5));
      expect(work.snapshots(), settledReads, reason: 'no polling online');
      expect(work.checkWrites(), 0);
      expect(work.commandWrites(), 0);
    },
  );

  appTest(
    'an older backend is not asked for run checks hints or shown verification',
    (tester) async {
      final work = _RunChecksWork(
        capabilities: capabilitiesJson(hintKinds: baseHintKinds),
      );
      final container = await pumpApp(
        tester,
        gateway: work.gateway,
        location: '/work?open=s2',
      );
      final kinds = work.hintSocket().target.queryParameters.keys.toSet();
      expect(kinds, baseHintKinds);
      expect(kinds, isNot(contains('runChecks')));
      expect(_outcome(container), CheckOutcome.unverified);
      final reads = work.snapshots();
      await tester.pump(const Duration(seconds: 3));
      expect(work.snapshots(), reads);
      expect(work.checkWrites(), 0);
      expect(work.commandWrites(), 0);
    },
  );
}
