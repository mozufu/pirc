// a Gateway and a Node that keep the control lease the way the
// real ones do, so that a widget test can move control under the open app.
//
// Two rows, as in production:
//  - `node` is the authoritative lease (crates/pirc-node/src/store/mod.rs:
//    `acquire_lease`, `validate_lease`, `heartbeat_lease`, `release_lease`; all
//    of them are deleted when the Node starts);
//  - `mirror` is the Gateway's copy (crates/pirc-gateway/src/db.rs:
//    `mirror_lease`, `validate_lease`, `clear_remote_lease`), written only after
//    a successful answer of the Node (routes.rs: `acquire`, `heartbeat`,
//    `release`).
// A command passes both, and the Node checks its lease again after the wait for
// the agent (crates/pirc-node/src/runner/mod.rs: `dispatch_configured`).

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/work/session_controller.dart';
import 'package:pirc_client/pirc_client.dart';

import 'harness.dart';
import 'session_fixture.dart';

const thisApp = 'this-app';
const _base = '/api/sessions/s2';

class LeaseRow {
  LeaseRow(this.clientId, this.generation, this.expiresAt);
  LeaseRow.copy(LeaseRow other)
    : this(other.clientId, other.generation, other.expiresAt);
  final String clientId;
  final int generation;
  int expiresAt;
}

class ControlledSession {
  ControlledSession(this.tester) {
    (session.snapshot['session']! as Map)['binding'] = {
      'version': 1,
      'membership': {'revision': 3, 'legacyWorkspaceId': 'm3air:notes'},
      'execution': {
        'generation': 7,
        'workspaceId': 'm3air:notes',
        'nodeId': null,
        'modeId': 'default',
      },
    };
    gateway = session.install();
    for (final path in ['control', 'control/acquire', 'control/heartbeat']) {
      gateway.json.remove('GET $_base/$path');
      gateway.json.remove('POST $_base/$path');
    }
    gateway.json.remove('POST $_base/control/release');
    gateway.routes.add(_answer);
  }

  final WidgetTester tester;
  final session = FixtureSession('joined-mid-stream.json');
  late final FakeGateway gateway;
  late final ProviderContainer container;

  static const ttl = 30000;
  LeaseRow? node;
  LeaseRow? mirror;

  /// While set, a command waits here between the Node's two lease checks, as it
  /// does for an agent that has to start.
  Completer<void>? agentStart;

  /// Control routes fail to connect while set.
  bool controlUnreachable = false;

  /// Commands fail to connect while set.
  bool commandUnreachable = false;

  /// The next acquire reaches the Node, and its answer is lost on the way back
  /// to the Gateway's client.
  bool dropNextAcquireReply = false;

  /// While set, a file waits here on its way to the Gateway.
  Completer<void>? uploadHold;

  /// While set, the answer to an accepted command waits here on its way back.
  Completer<void>? answerHold;

  final actedAt = <String, int>{};
  final accepted = <Map>[];
  final refused = <Map>[];
  int _sequence = 10;

  int get now => tester.binding.clock.now().millisecondsSinceEpoch;

  static ApiResponse _lost() => apiError(
    409,
    'lost_control',
    'Control lease is missing, expired, or superseded',
  );

  bool _valid(LeaseRow? row, String clientId, int generation) =>
      row != null &&
      row.clientId == clientId &&
      row.generation == generation &&
      row.expiresAt > now;

  FutureOr<ApiResponse?> _answer(ApiRequest request) {
    final control = request.path.startsWith('$_base/control');
    if (control && controlUnreachable) {
      throw const TransportException('connection refused');
    }
    final body = request.json is Map ? request.json! as Map : const {};
    final client = body['clientId'] is String ? body['clientId'] as String : '';
    final generation = body['generation'] is int
        ? body['generation'] as int
        : 0;
    switch ('${request.method} ${request.path}') {
      case 'GET $_base/control':
        final held = mirror;
        return reply(200, {
          'lease': held == null
              ? null
              : {
                  ..._json(held),
                  'expired': held.expiresAt <= now,
                  'holder': _holder(held.clientId),
                },
        });
      case 'POST $_base/control/acquire':
        final taken = acquire(client, force: body['force'] == true);
        if (dropNextAcquireReply) {
          dropNextAcquireReply = false;
          throw const TransportException('connection reset');
        }
        return taken == null ? _lost() : reply(200, {'lease': _json(taken)});
      case 'POST $_base/control/heartbeat':
        return heartbeat(client, generation)
            ? reply(200, {'lease': _json(mirror!)})
            : _lost();
      case 'POST $_base/control/release':
        return release(client, generation) ? reply(204) : _lost();
      case 'POST $_base/uploads':
        return _upload();
      case 'POST $_base/commands':
        if (commandUnreachable) {
          throw const TransportException('connection refused');
        }
        return _command(body, client, generation);
    }
    return null;
  }

  Future<ApiResponse> _upload() async {
    final wait = uploadHold;
    if (wait != null) await wait.future;
    return reply(200, {
      'upload': {'id': 'u1'},
    });
  }

  Future<ApiResponse> _command(Map body, String client, int generation) async {
    final payload = body['payload'] as Map;
    final stop = payload['type'] == 'stop';
    if (!stop) {
      if (!_valid(mirror, client, generation) ||
          !_valid(node, client, generation)) {
        refused.add(body);
        return _lost();
      }
      actedAt[client] = now;
      final wait = agentStart;
      if (wait != null) {
        await wait.future;
        // The Node asks the Gateway about the command first
        // (crates/pirc-node/src/command_environment.rs: `require_current`).
        if (!_valid(mirror, client, generation)) {
          refused.add(body);
          return apiError(
            409,
            'command_authority_unavailable',
            "The command's current authority could not be confirmed; it was "
                'not sent to the agent',
          );
        }
      }
      if (!_valid(node, client, generation)) {
        refused.add(body);
        return _lost();
      }
    }
    accepted.add(body);
    final answer = answerHold;
    if (answer != null) await answer.future;
    return reply(202, {
      'command': {
        'id': body['commandId'],
        'sessionId': 's2',
        'status': 'accepted',
      },
    });
  }

  Map<String, Object?> _json(LeaseRow lease) => {
    'clientId': lease.clientId,
    'generation': lease.generation,
    'expiresAt': lease.expiresAt,
  };

  Map<String, Object?> _holder(String clientId) => {
    'name': clientId == thisApp ? 'Firefox' : 'Pixel 9',
    'kind': clientId == thisApp ? 'browser' : 'device',
    'lastActionAt': actedAt[clientId],
  };

  LeaseRow? acquire(String clientId, {bool force = false}) {
    final held = node;
    if (held != null &&
        held.expiresAt > now &&
        held.clientId != clientId &&
        !force) {
      return null;
    }
    node = LeaseRow(clientId, (held?.generation ?? 0) + 1, now + ttl);
    mirror = LeaseRow.copy(node!);
    _publish(clientId);
    return mirror;
  }

  bool heartbeat(String clientId, int generation) {
    if (!_valid(mirror, clientId, generation) ||
        !_valid(node, clientId, generation)) {
      return false;
    }
    node!.expiresAt = now + ttl;
    mirror = LeaseRow.copy(node!);
    return true;
  }

  bool release(String clientId, int generation) {
    if (!_valid(mirror, clientId, generation) ||
        !_valid(node, clientId, generation)) {
      return false;
    }
    node = null;
    mirror = null;
    _publish(null);
    return true;
  }

  /// The Node starts again: its leases are gone, and the Gateway drops its
  /// copy when the link closes (`interrupt_remote_session` in
  /// crates/pirc-gateway/src/db.rs). No page is told about it.
  void restartNode() => node = mirror = null;

  /// The Gateway starts again: it deletes its own copy.
  void restartGateway() => mirror = null;

  /// Tells the screen, unless its connection is down.
  void push(String type, Map<String, Object?> data) {
    final socket = gateway.socket('/api/events');
    if (socket == null || socket.closeCode != null) return;
    socket.push(<String, Object?>{
      'sessionId': 's2',
      'epoch': 1,
      'sequence': ++_sequence,
      'type': type,
      'timestamp': now,
      'data': data,
    });
  }

  void _publish(String? clientId) => push('control_changed', {
    'clientId': clientId,
    'holder': clientId == null ? null : _holder(clientId),
  });

  Future<void> open({double width = 1300, List overrides = const []}) async {
    container = await pumpApp(
      tester,
      gateway: gateway,
      width: width,
      location: '/work?open=s2',
      saved: Saved(
        prefs: {
          PrefKeys.gatewayUrl: 'https://gateway.test/',
          PrefKeys.clientId: thisApp,
        },
      ),
      overrides: [
        clockProvider.overrideWithValue(() => tester.binding.clock.now()),
        ...overrides,
      ],
    );
  }

  Future<void> elapse(Duration time) async {
    for (var second = 0; second < time.inSeconds; second++) {
      await tester.pump(const Duration(seconds: 1));
    }
  }

  static final composer = find.byKey(const Key('composer-field'));

  Future<void> type(String text) async {
    await tester.enterText(composer, text);
    await tester.pump();
  }

  /// One press of Send. It does not wait for the app to settle, because a
  /// command may still be on its way.
  Future<void> press() async {
    await tester.tap(find.byTooltip('Send'));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  String get draft => tester.widget<TextField>(composer).controller!.text;

  SessionView get view => container.read(sessionControllerProvider('s2'));

  List<Object?> get acceptedTexts => [
    for (final body in accepted) (body['payload'] as Map)['message'],
  ];
}

/// Every sentence the screen shows, to see whether something is told at all.
Set<String> visibleText(WidgetTester tester) => {
  for (final text in tester.widgetList<Text>(find.byType(Text)))
    text.data ?? text.textSpan?.toPlainText() ?? '',
};
