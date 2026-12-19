import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/chat/thread_replies.dart';
import 'package:pirc_app/src/connection/connection.dart';
import 'package:pirc_app/src/connection/hints.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/platform/media.dart';
import 'package:pirc_app/src/platform/push.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/harness.dart';

typedef _Handler = FutureOr<ApiResponse> Function(ApiRequest request);

class _Gateway extends FakeGateway {
  _Gateway({Map<String, Object?>? capabilities})
    : super(capabilities: capabilities ?? _capabilities());

  _Handler? readHandler;
  _Handler? stopHandler;
  int readCalls = 0;
  int stopCalls = 0;

  bool _isRead(ApiRequest request) =>
      request.method == 'GET' &&
      request.path.startsWith('/api/threads/') &&
      request.path.endsWith('/replies');

  bool _isStop(ApiRequest request) =>
      request.method == 'POST' &&
      RegExp(r'^/api/threads/[^/]+/replies/[^/]+/stop$').hasMatch(request.path);

  @override
  Future<ApiResponse> answer(ApiRequest request) async {
    if (_isRead(request)) {
      requests.add(request);
      readCalls++;
      final handler = readHandler;
      if (handler != null) return await handler(request);
      return reply(200, {'now': 1000, 'replies': <Object?>[]});
    }
    if (_isStop(request)) {
      requests.add(request);
      stopCalls++;
      final handler = stopHandler;
      if (handler != null) return await handler(request);
      return reply(200, {});
    }
    return super.answer(request);
  }
}

Map<String, Object?> _capabilities({
  String account = 'ana',
  bool replies = true,
  bool enabled = true,
  int? version = 1,
}) {
  final caps = capabilitiesJson();
  caps['account'] = {'user': account};
  if (replies) {
    (caps['features']! as Map<String, Object?>)['threadReplies'] = {
      'supported': true,
      'enabled': enabled,
      'version': ?version,
    };
  }
  return caps;
}

Map<String, Object?> _replyJson({
  String id = 'w1',
  String threadId = 't1',
  String potId = 'p1',
  String phase = 'thinking',
  int version = 2,
  String? triggerMessageId = 'm1',
  int createdAt = 100,
  int? startedAt = 110,
  int? expiresAt = 5000,
  int? settledAt,
  List<String> messageIds = const [],
  String? reason,
}) => {
  'id': id,
  'threadId': threadId,
  'potId': potId,
  'triggerMessageId': triggerMessageId,
  'phase': phase,
  'version': version,
  'createdAt': createdAt,
  'startedAt': startedAt,
  'expiresAt': expiresAt,
  'settledAt': settledAt,
  'messageIds': messageIds,
  'reason': reason,
};

Map<String, Object?> _snapshot(int now, List<Map<String, Object?>> replies) => {
  'now': now,
  'replies': replies,
};

ApiResponse _ok(Object? json) => reply(200, json);

Future<void> _pump(WidgetTester tester, [int turns = 3]) async {
  for (var i = 0; i < turns; i++) {
    await tester.pump();
  }
}

Future<void> _wait(WidgetTester tester, bool Function() condition) async {
  for (var i = 0; i < 60; i++) {
    if (condition()) return;
    await tester.pump();
  }
  expect(condition(), isTrue);
}

final _containers = <ProviderContainer>[];

/// Runs [body], then disposes the containers and their timers before the
/// test binding checks for pending timers.
void _dataTest(String name, Future<void> Function(WidgetTester tester) body) {
  testWidgets(name, (tester) async {
    try {
      await body(tester);
    } finally {
      await tester.pumpWidget(const SizedBox());
      _disposeContainers();
      await tester.pump();
    }
  });
}

void _disposeContainers() {
  for (final container in _containers) {
    container.dispose();
  }
  _containers.clear();
}

Future<ProviderContainer> _open(WidgetTester tester, _Gateway gateway) async {
  SharedPreferences.setMockInitialValues({
    PrefKeys.gatewayUrl: 'https://gateway.test/',
  });
  final prefs = await SharedPreferences.getInstance();
  final container = ProviderContainer(
    retry: noRetry,
    overrides: [
      sharedPreferencesProvider.overrideWithValue(prefs),
      secretStoreProvider.overrideWithValue(
        MemorySecretStore({deviceTokenKey: 'device-token'}),
      ),
      transportFactoryProvider.overrideWithValue(gateway.transport),
      pushPlatformProvider.overrideWithValue(null),
      mediaPlayersProvider.overrideWithValue(null),
      isWebProvider.overrideWithValue(false),
    ],
  );
  await tester.pumpWidget(
    UncontrolledProviderScope(container: container, child: const SizedBox()),
  );
  container.listen(connectionProvider, (_, _) {}, fireImmediately: true);
  container.listen(hintsProvider, (_, _) {}, fireImmediately: true);
  _containers.add(container);
  await _wait(
    tester,
    () =>
        container.read(connectionProvider).phase == ConnectionPhase.online &&
        container.read(hintsProvider) == EventConnectionState.connected,
  );
  return container;
}

List<ThreadReply> _watch(ProviderContainer container, [String id = 't1']) {
  container.listen(threadRepliesProvider(id), (_, _) {}, fireImmediately: true);
  return container.read(threadRepliesProvider(id));
}

void main() {
  _dataTest('without the capability it shows nothing and never reads', (
    tester,
  ) async {
    final gateway = _Gateway(capabilities: _capabilities(replies: false));
    final container = await _open(tester, gateway);
    expect(_watch(container), isEmpty);
    await _pump(tester);
    expect(gateway.readCalls, 0, reason: 'no capability, no reads');
  });

  _dataTest('capability enables the hint kind and thread-specific hints', (
    tester,
  ) async {
    final gateway = _Gateway();
    var version = 2;
    var phase = 'thinking';
    Completer<ApiResponse>? foregroundRead;
    gateway.readHandler = (_) {
      if (gateway.readCalls == 3) {
        foregroundRead = Completer<ApiResponse>();
        return foregroundRead!.future;
      }
      return _ok(
        _snapshot(1000, [
          _replyJson(version: version, phase: phase, expiresAt: 50000),
        ]),
      );
    };
    final container = await _open(tester, gateway);
    final hints = gateway.socket('/api/hints')!;
    expect(hints.target.queryParameters, containsPair('threadReplies', '1'));
    expect(_watch(container), isEmpty);
    await _wait(tester, () => gateway.readCalls == 1);
    await _pump(tester);
    var replies = container.read(threadRepliesProvider('t1'));
    expect(replies.single.version, 2);
    expect(replies.single.phase, ReplyPhase.thinking);

    // Another thread's hint is not this thread's business.
    hints.push({'type': 'thread_replies_changed', 'threadId': 't2'});
    await _pump(tester);
    expect(gateway.readCalls, 1);

    version = 3;
    phase = 'replying';
    hints.push({'type': 'thread_replies_changed', 'threadId': 't1'});
    await _wait(tester, () => gateway.readCalls == 2);
    await _pump(tester);
    replies = container.read(threadRepliesProvider('t1'));
    expect(replies.single.version, 3);
    expect(replies.single.phase, ReplyPhase.replying);

    // Return to the foreground hides the stale rounds before the read
    // answers, then shows the fresh snapshot.
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await _wait(tester, () => gateway.readCalls == 3);
    await _pump(tester);
    expect(
      container.read(threadRepliesProvider('t1')),
      isEmpty,
      reason: 'old rounds are hidden until the resumed read answers',
    );
    version = 4;
    phase = 'done';
    foregroundRead!.complete(
      _ok(
        _snapshot(2000, [
          _replyJson(
            version: version,
            phase: phase,
            expiresAt: null,
            settledAt: 1900,
          ),
        ]),
      ),
    );
    await _pump(tester);
    replies = container.read(threadRepliesProvider('t1'));
    expect(replies.single.version, 4);
    expect(replies.single.phase, ReplyPhase.done);

    // A hint socket reconnect replays nothing: it reads the snapshot again.
    version = 5;
    hints.serverClose(1006);
    await tester.pump(const Duration(seconds: 2));
    await _wait(tester, () => gateway.readCalls >= 4);
    await _pump(tester);
    expect(container.read(threadRepliesProvider('t1')).single.version, 5);
  });

  _dataTest('capability disabled shows nothing and never reads', (
    tester,
  ) async {
    final gateway = _Gateway(capabilities: _capabilities(enabled: false));
    final container = await _open(tester, gateway);
    expect(_watch(container), isEmpty);
    await _pump(tester);
    expect(gateway.readCalls, 0);
  });

  _dataTest('a missing or older threadReplies version never reads', (
    tester,
  ) async {
    for (final version in [null, 0]) {
      final gateway = _Gateway(capabilities: _capabilities(version: version));
      final container = await _open(tester, gateway);
      expect(_watch(container), isEmpty);
      await _pump(tester);
      expect(gateway.readCalls, 0, reason: 'version $version is unusable');
      await tester.pumpWidget(const SizedBox());
      _disposeContainers();
      await tester.pump();
    }
  });

  _dataTest('expiry uses the gateway clock, clears dots and reads again', (
    tester,
  ) async {
    final gateway = _Gateway();
    final third = Completer<ApiResponse>();
    gateway.readHandler = (_) {
      switch (gateway.readCalls) {
        case 1:
          return _ok(
            _snapshot(1000, [
              _replyJson(version: 2, phase: 'thinking', expiresAt: 3000),
            ]),
          );
        case 2:
          // Same version, later expiry: a renewal raises no version.
          return _ok(
            _snapshot(1500, [
              _replyJson(version: 2, phase: 'thinking', expiresAt: 6000),
            ]),
          );
        default:
          return third.future;
      }
    };
    final container = await _open(tester, gateway);
    _watch(container);
    await _wait(tester, () => gateway.readCalls == 1);
    await _pump(tester);
    expect(container.read(threadRepliesProvider('t1')).single.expiresAt, 3000);

    // Renew before the first expiry. The old timer must not clear the dots.
    await tester.pump(const Duration(milliseconds: 500));
    gateway.socket('/api/hints')!.push({
      'type': 'thread_replies_changed',
      'threadId': 't1',
    });
    await _wait(tester, () => gateway.readCalls == 2);
    await _pump(tester);
    var reply = container.read(threadRepliesProvider('t1')).single;
    expect((reply.version, reply.expiresAt), (2, 6000));

    await tester.pump(const Duration(milliseconds: 2000));
    expect(gateway.readCalls, 2, reason: 'the cancelled expiry did not fire');
    expect(container.read(threadRepliesProvider('t1')), hasLength(1));

    // At the renewed expiry (500ms + 4500ms from the renewal read) the dots
    // clear before the read answers.
    await tester.pump(const Duration(milliseconds: 2500));
    await _wait(tester, () => gateway.readCalls == 3);
    expect(container.read(threadRepliesProvider('t1')), isEmpty);

    third.complete(
      _ok(
        _snapshot(6100, [
          _replyJson(
            version: 3,
            phase: 'done',
            expiresAt: null,
            settledAt: 6000,
            messageIds: ['m2'],
          ),
        ]),
      ),
    );
    await _pump(tester);
    reply = container.read(threadRepliesProvider('t1')).single;
    expect((reply.phase, reply.version), (ReplyPhase.done, 3));
    expect(reply.messageIds, ['m2']);
  });

  _dataTest('a hint read error does not drop the expiry timer', (tester) async {
    final gateway = _Gateway();
    gateway.readHandler = (_) {
      if (gateway.readCalls == 1) {
        return _ok(
          _snapshot(1000, [
            _replyJson(version: 2, phase: 'thinking', expiresAt: 3000),
          ]),
        );
      }
      if (gateway.readCalls == 2) {
        return Future<ApiResponse>.error(const TransportException('temporary'));
      }
      return _ok(
        _snapshot(3100, [
          _replyJson(
            version: 3,
            phase: 'done',
            expiresAt: null,
            settledAt: 3000,
          ),
        ]),
      );
    };
    final container = await _open(tester, gateway);
    _watch(container);
    await _wait(tester, () => gateway.readCalls == 1);
    await _pump(tester);
    expect(container.read(threadRepliesProvider('t1')), hasLength(1));

    gateway.socket('/api/hints')!.push({
      'type': 'thread_replies_changed',
      'threadId': 't1',
    });
    await _wait(tester, () => gateway.readCalls == 2);
    await _pump(tester);
    expect(container.read(threadRepliesProvider('t1')), hasLength(1));
    // The failed hint read neither extended nor cancelled the original timer.
    await tester.pump(const Duration(milliseconds: 2000));
    await _wait(tester, () => gateway.readCalls >= 3);
    await _pump(tester);
    expect(
      container.read(threadRepliesProvider('t1')).single.phase,
      ReplyPhase.done,
    );
  });

  _dataTest('a same-version older expiry is ignored; expired reads hide', (
    tester,
  ) async {
    final gateway = _Gateway();
    gateway.readHandler = (_) {
      if (gateway.readCalls == 1) {
        return _ok(
          _snapshot(1000, [
            _replyJson(version: 2, phase: 'thinking', expiresAt: 9000),
          ]),
        );
      }
      return _ok(
        _snapshot(1500, [
          _replyJson(version: 2, phase: 'thinking', expiresAt: 5000),
        ]),
      );
    };
    final container = await _open(tester, gateway);
    _watch(container);
    await _wait(tester, () => gateway.readCalls == 1);
    await _pump(tester);
    gateway.socket('/api/hints')!.push({
      'type': 'thread_replies_changed',
      'threadId': 't1',
    });
    await _wait(tester, () => gateway.readCalls == 2);
    await _pump(tester);
    expect(
      container.read(threadRepliesProvider('t1')).single.expiresAt,
      9000,
      reason: 'a stale reading cannot shorten a live renewal',
    );
  });

  _dataTest('an already-expired read is hidden and does not loop', (
    tester,
  ) async {
    final gateway = _Gateway();
    gateway.readHandler = (_) => _ok(
      _snapshot(5000, [
        _replyJson(version: 2, phase: 'thinking', expiresAt: 5000),
      ]),
    );
    final container = await _open(tester, gateway);
    _watch(container);
    await _wait(tester, () => gateway.readCalls == 1);
    await _pump(tester);
    expect(container.read(threadRepliesProvider('t1')), isEmpty);
    await tester.pump(const Duration(seconds: 10));
    expect(gateway.readCalls, 1);
  });

  _dataTest('stop locks the round optimistically and never sends twice', (
    tester,
  ) async {
    final gateway = _Gateway();
    final stopCompleter = Completer<ApiResponse>();
    gateway.readHandler = (_) {
      if (gateway.readCalls <= 2) {
        return _ok(
          _snapshot(1000 + gateway.readCalls * 100, [
            _replyJson(version: 2, phase: 'replying', expiresAt: 50000),
          ]),
        );
      }
      return _ok(
        _snapshot(2000, [
          _replyJson(
            version: 4,
            phase: 'stopped',
            expiresAt: null,
            settledAt: 1500,
          ),
        ]),
      );
    };
    gateway.stopHandler = (_) => stopCompleter.future;
    final container = await _open(tester, gateway);
    _watch(container);
    await _wait(tester, () => gateway.readCalls == 1);
    await _pump(tester);
    final reply = container.read(threadRepliesProvider('t1')).single;

    final stopping = container
        .read(threadRepliesProvider('t1').notifier)
        .stop(reply);
    await tester.pump();
    var shown = container.read(threadRepliesProvider('t1')).single;
    expect(shown.phase, ReplyPhase.stopping);
    expect(shown.version, 2, reason: 'no invented version while optimistic');
    expect(gateway.stopCalls, 1);
    expect(gateway.requests.last.path, '/api/threads/t1/replies/w1/stop');
    expect(gateway.requests.last.json, {'version': 2});

    // Pressing stop again while locked sends nothing.
    await container.read(threadRepliesProvider('t1').notifier).stop(shown);
    expect(gateway.stopCalls, 1);

    // A hint read still shows the old version; the lock remains stopping.
    gateway.socket('/api/hints')!.push({
      'type': 'thread_replies_changed',
      'threadId': 't1',
    });
    await _pump(tester);
    expect(
      container.read(threadRepliesProvider('t1')).single.phase,
      ReplyPhase.stopping,
    );

    stopCompleter.complete(
      _ok({
        'reply': _replyJson(version: 3, phase: 'stopping', expiresAt: 50000),
        'result': 'stopping',
        'now': 1600,
      }),
    );
    await stopping;
    await _pump(tester);
    shown = container.read(threadRepliesProvider('t1')).single;
    expect((shown.phase, shown.version), (ReplyPhase.stopping, 3));
    expect(gateway.stopCalls, 1);

    // The host's hint settles it, and a late stop on the terminal is a no-op.
    gateway.socket('/api/hints')!.push({
      'type': 'thread_replies_changed',
      'threadId': 't1',
    });
    await _wait(tester, () => gateway.readCalls >= 3);
    await _pump(tester);
    shown = container.read(threadRepliesProvider('t1')).single;
    expect((shown.phase, shown.version), (ReplyPhase.stopped, 4));
    await container.read(threadRepliesProvider('t1').notifier).stop(shown);
    expect(gateway.stopCalls, 1);
  });

  _dataTest('a finish/cancel race keeps the newer terminal state', (
    tester,
  ) async {
    final gateway = _Gateway();
    final stopCompleter = Completer<ApiResponse>();
    gateway.readHandler = (_) {
      if (gateway.readCalls == 1) {
        return _ok(
          _snapshot(1000, [
            _replyJson(version: 2, phase: 'replying', expiresAt: 50000),
          ]),
        );
      }
      return _ok(
        _snapshot(1200, [
          _replyJson(
            version: 4,
            phase: 'done',
            expiresAt: null,
            settledAt: 1100,
            messageIds: ['m2'],
          ),
        ]),
      );
    };
    gateway.stopHandler = (_) => stopCompleter.future;
    final container = await _open(tester, gateway);
    _watch(container);
    await _wait(tester, () => gateway.readCalls == 1);
    await _pump(tester);
    final reply = container.read(threadRepliesProvider('t1')).single;
    final stopping = container
        .read(threadRepliesProvider('t1').notifier)
        .stop(reply);
    await tester.pump();

    // The run finished while the stop was in flight: the read shows done v4.
    gateway.socket('/api/hints')!.push({
      'type': 'thread_replies_changed',
      'threadId': 't1',
    });
    await _wait(tester, () => gateway.readCalls == 2);
    await _pump(tester);
    var shown = container.read(threadRepliesProvider('t1')).single;
    expect((shown.phase, shown.version), (ReplyPhase.done, 4));

    // The delayed stop answer carries an older state; it cannot replace v4.
    stopCompleter.complete(
      _ok({
        'reply': _replyJson(version: 3, phase: 'stopping', expiresAt: 50000),
        'result': 'too_late',
        'now': 1300,
      }),
    );
    await stopping;
    await _pump(tester);
    shown = container.read(threadRepliesProvider('t1')).single;
    expect((shown.phase, shown.version), (ReplyPhase.done, 4));
    expect(gateway.stopCalls, 1);
  });

  _dataTest('stale reply and stale stop re-query and never resend', (
    tester,
  ) async {
    final gateway = _Gateway();
    gateway.readHandler = (_) {
      if (gateway.readCalls == 1) {
        return _ok(
          _snapshot(1000, [
            _replyJson(version: 2, phase: 'replying', expiresAt: 50000),
          ]),
        );
      }
      return _ok(
        _snapshot(1600, [
          _replyJson(version: 3, phase: 'replying', expiresAt: 50000),
        ]),
      );
    };
    gateway.stopHandler = (_) => reply(409, {
      'error': {
        'code': 'stale_reply',
        'message': 'changed',
        'details': {
          'reply': _replyJson(version: 3, phase: 'replying', expiresAt: 50000),
        },
      },
    });
    final container = await _open(tester, gateway);
    _watch(container);
    await _wait(tester, () => gateway.readCalls == 1);
    await _pump(tester);
    final currentReply = container.read(threadRepliesProvider('t1')).single;

    await container
        .read(threadRepliesProvider('t1').notifier)
        .stop(currentReply);
    await _wait(tester, () => gateway.readCalls >= 2);
    await _pump(tester);
    final shown = container.read(threadRepliesProvider('t1')).single;
    expect((shown.phase, shown.version), (ReplyPhase.replying, 3));
    expect(gateway.stopCalls, 1, reason: 'no replay after stale_reply');

    // A caller holding an old version does not even send a request; it only
    // reads the current state again.
    final old = ThreadReply.fromJson(_replyJson(version: 2));
    final reads = gateway.readCalls;
    await container.read(threadRepliesProvider('t1').notifier).stop(old);
    await _wait(tester, () => gateway.readCalls > reads);
    await _pump(tester);
    expect(gateway.stopCalls, 1);
  });

  _dataTest('a lost stop response only queries the state, with no replay', (
    tester,
  ) async {
    final gateway = _Gateway();
    final afterLoss = Completer<ApiResponse>();
    gateway.readHandler = (_) {
      if (gateway.readCalls == 1) {
        return _ok(
          _snapshot(1000, [
            _replyJson(version: 2, phase: 'replying', expiresAt: 50000),
          ]),
        );
      }
      return afterLoss.future;
    };
    gateway.stopHandler = (_) =>
        Future<ApiResponse>.error(const TransportException('response lost'));
    final container = await _open(tester, gateway);
    _watch(container);
    await _wait(tester, () => gateway.readCalls == 1);
    await _pump(tester);
    final reply = container.read(threadRepliesProvider('t1')).single;

    final stopping = container
        .read(threadRepliesProvider('t1').notifier)
        .stop(reply);
    await _wait(tester, () => gateway.readCalls == 2);
    await _pump(tester);
    // The lost request keeps the round locked while the state is queried.
    var shown = container.read(threadRepliesProvider('t1')).single;
    expect(shown.phase, ReplyPhase.stopping);
    expect(gateway.stopCalls, 1);
    await container.read(threadRepliesProvider('t1').notifier).stop(shown);
    expect(gateway.stopCalls, 1);

    // The query answers the original version: the ambiguous lock is released
    // and the stop is not sent again.
    afterLoss.complete(
      _ok(
        _snapshot(1600, [
          _replyJson(version: 2, phase: 'replying', expiresAt: 50000),
        ]),
      ),
    );
    await stopping;
    await _pump(tester);
    shown = container.read(threadRepliesProvider('t1')).single;
    expect((shown.phase, shown.version), (ReplyPhase.replying, 2));
    expect(gateway.stopCalls, 1);
    await tester.pump(const Duration(seconds: 1));
    expect(gateway.stopCalls, 1);
  });

  _dataTest('an optimistic stop does not extend the expiry timer', (
    tester,
  ) async {
    final gateway = _Gateway();
    final stopAnswer = Completer<ApiResponse>();
    final expiryRead = Completer<ApiResponse>();
    gateway.readHandler = (_) {
      if (gateway.readCalls == 1) {
        return _ok(
          _snapshot(1000, [
            _replyJson(version: 2, phase: 'replying', expiresAt: 2500),
          ]),
        );
      }
      return expiryRead.future;
    };
    gateway.stopHandler = (_) => stopAnswer.future;
    final container = await _open(tester, gateway);
    _watch(container);
    await _wait(tester, () => gateway.readCalls == 1);
    await _pump(tester);
    final reply = container.read(threadRepliesProvider('t1')).single;

    // Stop at 1000ms into the reply's 1500ms remaining lifetime.
    await tester.pump(const Duration(milliseconds: 1000));
    final stopping = container
        .read(threadRepliesProvider('t1').notifier)
        .stop(reply);
    await tester.pump();
    expect(
      container.read(threadRepliesProvider('t1')).single.phase,
      ReplyPhase.stopping,
    );
    expect(gateway.stopCalls, 1);

    // The timer still fires at its original deadline, not 1500ms from stop.
    await tester.pump(const Duration(milliseconds: 500));
    await _wait(tester, () => gateway.readCalls >= 2);
    await _pump(tester);
    expect(container.read(threadRepliesProvider('t1')), isEmpty);

    expiryRead.complete(
      _ok(
        _snapshot(2600, [
          _replyJson(
            version: 4,
            phase: 'stopped',
            expiresAt: null,
            settledAt: 2600,
          ),
        ]),
      ),
    );
    await _pump(tester);
    var shown = container.read(threadRepliesProvider('t1')).single;
    expect((shown.phase, shown.version), (ReplyPhase.stopped, 4));

    // The late stop answer carries an older state and cannot bring it back.
    stopAnswer.complete(
      _ok({
        'reply': _replyJson(version: 3, phase: 'stopping', expiresAt: 50000),
        'result': 'stopping',
        'now': 2700,
      }),
    );
    await stopping;
    await _pump(tester);
    shown = container.read(threadRepliesProvider('t1')).single;
    expect((shown.phase, shown.version), (ReplyPhase.stopped, 4));
    expect(gateway.stopCalls, 1);
  });

  _dataTest('a group stop refusal restores the state without a replay', (
    tester,
  ) async {
    final gateway = _Gateway();
    gateway.readHandler = (_) => _ok(
      _snapshot(1000, [
        _replyJson(version: 2, phase: 'thinking', expiresAt: 50000),
      ]),
    );
    gateway.stopHandler = (_) =>
        apiError(409, 'stop_unsupported', 'Direct only');
    final container = await _open(tester, gateway);
    _watch(container);
    await _wait(tester, () => gateway.readCalls == 1);
    await _pump(tester);
    final reply = container.read(threadRepliesProvider('t1')).single;
    await container.read(threadRepliesProvider('t1').notifier).stop(reply);
    await _pump(tester);
    final shown = container.read(threadRepliesProvider('t1')).single;
    expect((shown.phase, shown.version), (ReplyPhase.thinking, 2));
    expect(gateway.stopCalls, 1);
  });

  _dataTest('another account clears the list and ignores its late read', (
    tester,
  ) async {
    final gateway = _Gateway();
    final oldRead = Completer<ApiResponse>();
    final bobRead = Completer<ApiResponse>();
    gateway.readHandler = (_) {
      if (gateway.readCalls == 1) {
        return _ok(
          _snapshot(1000, [
            _replyJson(version: 2, phase: 'thinking', expiresAt: 50000),
          ]),
        );
      }
      if (gateway.readCalls == 2) return oldRead.future;
      return bobRead.future;
    };
    final container = await _open(tester, gateway);
    _watch(container);
    await _wait(tester, () => gateway.readCalls == 1);
    await _pump(tester);
    expect(container.read(threadRepliesProvider('t1')).single.id, 'w1');

    // A read under ana is still in flight when the account changes to bob.
    gateway.socket('/api/hints')!.push({
      'type': 'thread_replies_changed',
      'threadId': 't1',
    });
    await _wait(tester, () => gateway.readCalls == 2);
    gateway.capabilities = _capabilities(account: 'bob');
    await container.read(connectionProvider.notifier).start();
    await _wait(
      tester,
      () => container.read(connectionProvider).connection?.account == 'bob',
    );
    await _pump(tester);
    expect(container.read(threadRepliesProvider('t1')), isEmpty);
    await _wait(tester, () => gateway.readCalls >= 3);

    // Ana's late answer is ignored; bob's answer owns the list.
    oldRead.complete(
      _ok(
        _snapshot(1400, [
          _replyJson(version: 5, phase: 'replying', expiresAt: 50000),
        ]),
      ),
    );
    await _pump(tester);
    expect(container.read(threadRepliesProvider('t1')), isEmpty);
    bobRead.complete(
      _ok(
        _snapshot(2000, [
          _replyJson(
            id: 'w-bob',
            potId: 'p2',
            version: 1,
            phase: 'received',
            expiresAt: 50000,
          ),
        ]),
      ),
    );
    await _pump(tester);
    expect(container.read(threadRepliesProvider('t1')).single.id, 'w-bob');
  });

  _dataTest('offline stops the expiry timer; reconnect reads fresh state', (
    tester,
  ) async {
    final gateway = _Gateway();
    final reconnectRead = Completer<ApiResponse>();
    gateway.readHandler = (_) {
      if (gateway.readCalls == 1) {
        return _ok(
          _snapshot(1000, [
            _replyJson(version: 2, phase: 'thinking', expiresAt: 3000),
          ]),
        );
      }
      return reconnectRead.future;
    };
    final container = await _open(tester, gateway);
    _watch(container);
    await _wait(tester, () => gateway.readCalls == 1);
    await _pump(tester);
    expect(container.read(threadRepliesProvider('t1')), hasLength(1));

    gateway.sendError = const TransportException('down');
    await container.read(connectionProvider.notifier).start();
    await _pump(tester);
    expect(container.read(connectionProvider).phase, ConnectionPhase.offline);
    expect(
      container.read(threadRepliesProvider('t1')),
      isEmpty,
      reason: 'offline hides the replies',
    );
    // Past the old expiry: no timer ran and no read was made while offline.
    await tester.pump(const Duration(seconds: 5));
    expect(gateway.readCalls, 1);

    gateway.sendError = null;
    container.read(connectionProvider.notifier).retryNow();
    await _wait(
      tester,
      () => container.read(connectionProvider).phase == ConnectionPhase.online,
    );
    await _wait(tester, () => gateway.readCalls >= 2);
    await _pump(tester);
    expect(
      container.read(threadRepliesProvider('t1')),
      isEmpty,
      reason: 'a reconnect hides old rounds until the fresh read answers',
    );
    reconnectRead.complete(
      _ok(
        _snapshot(5000, [
          _replyJson(
            version: 3,
            phase: 'done',
            expiresAt: null,
            settledAt: 5000,
            messageIds: ['m2'],
          ),
        ]),
      ),
    );
    await _pump(tester);
    final shown = container.read(threadRepliesProvider('t1')).single;
    expect((shown.phase, shown.version), (ReplyPhase.done, 3));
  });

  _dataTest('revocation ignores late reads and late stop answers', (
    tester,
  ) async {
    final gateway = _Gateway();
    final lateRead = Completer<ApiResponse>();
    final lateStop = Completer<ApiResponse>();
    gateway.readHandler = (_) {
      if (gateway.readCalls == 1) {
        return _ok(
          _snapshot(1000, [
            _replyJson(version: 2, phase: 'replying', expiresAt: 50000),
          ]),
        );
      }
      return lateRead.future;
    };
    gateway.stopHandler = (_) => lateStop.future;
    final container = await _open(tester, gateway);
    _watch(container);
    await _wait(tester, () => gateway.readCalls == 1);
    await _pump(tester);
    final reply = container.read(threadRepliesProvider('t1')).single;

    final stopping = container
        .read(threadRepliesProvider('t1').notifier)
        .stop(reply);
    await tester.pump();
    gateway.socket('/api/hints')!.push({
      'type': 'thread_replies_changed',
      'threadId': 't1',
    });
    await _wait(tester, () => gateway.readCalls >= 2);
    await _pump(tester);

    // The device token is revoked while both requests are in flight.
    gateway.socket('/api/hints')!.serverClose(4401);
    await _wait(
      tester,
      () =>
          container.read(connectionProvider).phase == ConnectionPhase.unpaired,
    );
    await _pump(tester, 6);
    expect(container.read(threadRepliesProvider('t1')), isEmpty);

    lateRead.complete(
      _ok(
        _snapshot(2000, [
          _replyJson(version: 5, phase: 'replying', expiresAt: 50000),
        ]),
      ),
    );
    lateStop.complete(
      _ok({
        'reply': _replyJson(version: 3, phase: 'stopped', expiresAt: null),
        'result': 'stopped',
        'now': 2100,
      }),
    );
    await stopping;
    await _pump(tester, 6);
    expect(
      container.read(threadRepliesProvider('t1')),
      isEmpty,
      reason: 'neither late answer may repopulate a revoked session',
    );
    expect(gateway.stopCalls, 1);
  });

  _dataTest('a revoked device clears replies and stops all looping', (
    tester,
  ) async {
    final gateway = _Gateway();
    gateway.readHandler = (_) {
      if (gateway.readCalls == 1) {
        return _ok(
          _snapshot(1000, [
            _replyJson(version: 2, phase: 'thinking', expiresAt: 3000),
          ]),
        );
      }
      return apiError(401, 'unauthenticated', 'token revoked');
    };
    final container = await _open(tester, gateway);
    _watch(container);
    await _wait(tester, () => gateway.readCalls == 1);
    await _pump(tester);
    expect(container.read(threadRepliesProvider('t1')), hasLength(1));

    gateway.socket('/api/hints')!.push({
      'type': 'thread_replies_changed',
      'threadId': 't1',
    });
    await _wait(
      tester,
      () =>
          container.read(connectionProvider).phase == ConnectionPhase.unpaired,
    );
    await _pump(tester, 6);
    expect(container.read(threadRepliesProvider('t1')), isEmpty);
    final reads = gateway.readCalls;
    await tester.pump(const Duration(seconds: 10));
    expect(gateway.readCalls, reads, reason: 'no expiry read after revocation');
    expect(gateway.stopCalls, 0);
  });
}
