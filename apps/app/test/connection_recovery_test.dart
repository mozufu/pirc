import 'dart:async';
import 'dart:convert';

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

class _RecoveryGateway extends FakeGateway {
  final nextSnapshotReplies = <Completer<ApiResponse>>[];

  @override
  Future<ApiResponse> answer(ApiRequest request) async {
    if (request.method == 'GET' &&
        request.path == '/api/sessions/s2/snapshot' &&
        nextSnapshotReplies.isNotEmpty) {
      requests.add(request);
      return nextSnapshotReplies.removeAt(0).future;
    }
    return super.answer(request);
  }
}

class _RecoveryWork {
  _RecoveryWork() : gateway = _RecoveryGateway() {
    final s = FixtureSession('joined-mid-stream.json');
    session = s;
    (s.snapshot['session']! as Map)['binding'] = _binding;
    s.snapshot['agent'] = {
      'model': {'provider': 'anthropic', 'id': 'opus'},
      'thinkingLevel': 'medium',
    };
    final history = s.snapshot['history']! as List;
    for (var i = 0; i < 24; i++) {
      history.add({
        'role': 'user',
        'content': 'History item $i',
        'timestamp': 1100 + i,
      });
    }
    s.install(gateway);
    gateway.json['GET /api/models'] = (_) => {'models': _models};
  }

  final _RecoveryGateway gateway;
  late final FixtureSession session;

  int snapshots() => gateway.sent('GET', '/api/sessions/s2/snapshot').length;
}

void main() {
  appTest('a delayed old reload cannot replace the new snapshot', (
    tester,
  ) async {
    final work = _RecoveryWork();
    final container = await pumpApp(
      tester,
      gateway: work.gateway,
      location: '/work?open=s2',
    );
    final sessions = sessionControllerProvider('s2');
    expect(container.read(sessions).state, isNotNull);
    final stale = Completer<ApiResponse>();
    work.gateway.nextSnapshotReplies.add(stale);
    final before = work.snapshots();
    final oldReload = container.read(sessions.notifier).reload();
    await tester.pump();
    expect(work.snapshots(), before + 1);

    // A same-account reconnect replaces the transport and reads a fresh
    // snapshot while the old reload is still pending.
    (work.session.snapshot['history']! as List).add({
      'role': 'user',
      'content': 'Fresh after reconnect',
      'timestamp': 3000,
    });
    await container.read(connectionProvider.notifier).start();
    await tester.pump();
    await tester.pumpAndSettle();
    expect(work.snapshots(), before + 2);
    expect(
      container
          .read(sessions)
          .state!
          .messages
          .any((m) => m.content.contains('Fresh after reconnect')),
      isTrue,
    );

    // The old reload finishes late with the old snapshot: it must not
    // overwrite the fresh view.
    final staleJson =
        jsonDecode(jsonEncode(work.session.snapshot)) as Map<String, Object?>;
    (staleJson['history']! as List).removeLast();
    stale.complete(reply(200, staleJson));
    await oldReload;
    await tester.pumpAndSettle();
    final current = container.read(sessions);
    expect(
      current.state!.messages.any(
        (m) => m.content.contains('Fresh after reconnect'),
      ),
      isTrue,
    );

    // The stale reload also cleared its in-flight flag, so a later reload
    // still works.
    await container.read(sessions.notifier).reload();
    await tester.pumpAndSettle();
    expect(work.snapshots(), before + 3);
  });

  appTest('a delayed old reload error cannot trip a fatal gate', (
    tester,
  ) async {
    final work = _RecoveryWork();
    final container = await pumpApp(
      tester,
      gateway: work.gateway,
      location: '/work?open=s2',
    );
    final sessions = sessionControllerProvider('s2');
    final stale = Completer<ApiResponse>();
    work.gateway.nextSnapshotReplies.add(stale);
    final oldReload = container.read(sessions.notifier).reload();
    await tester.pump();

    (work.session.snapshot['history']! as List).add({
      'role': 'user',
      'content': 'Fresh after reconnect',
      'timestamp': 3000,
    });
    await container.read(connectionProvider.notifier).start();
    await tester.pump();
    await tester.pumpAndSettle();
    expect(container.read(connectionProvider).phase, ConnectionPhase.online);

    stale.complete(apiError(426, 'client_upgrade_required', 'too old'));
    await oldReload;
    await tester.pump();
    expect(container.read(connectionProvider).phase, ConnectionPhase.online);
    expect(container.read(connectionProvider).connection?.account, 'ana');
    expect(
      container
          .read(sessions)
          .state!
          .messages
          .any((m) => m.content.contains('Fresh after reconnect')),
      isTrue,
    );
  });

  appTest('a hint socket reconnect keeps the same session stream', (
    tester,
  ) async {
    final work = _RecoveryWork();
    final container = await pumpApp(
      tester,
      gateway: work.gateway,
      location: '/work?open=s2',
    );
    int eventSockets() => work.gateway.sockets
        .where((socket) => socket.target.path == '/api/events')
        .length;
    expect(eventSockets(), 1);
    final snapshotsBefore = work.snapshots();
    work.gateway.connectErrors['/api/hints'] = const TransportException('away');
    work.gateway.socket('/api/hints')!.serverClose(4400);
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(find.text('Reconnecting…'), findsOneWidget);
    work.gateway.connectErrors.clear();
    await tester.pump(const Duration(seconds: 25));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(eventSockets(), 1);
    expect(work.snapshots(), snapshotsBefore);
    expect(container.read(sessionControllerProvider('s2')).state, isNotNull);
  });
}
