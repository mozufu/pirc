import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:test/test.dart';

import 'support/fakes.dart';

class _Harness {
  _Harness(FakeAsync async) {
    transport = FakeTransport(
      onConnect: (_) async {
        if (failures.isNotEmpty) throw failures.removeAt(0);
        final socket = FakeEventSocket();
        sockets.add(socket);
        if (closeImmediately != null) socket.serverClose(closeImmediately!);
        return socket;
      },
    );
    stream = HintStream(
      transport: transport,
      kinds: const {'sessions', 'pots'},
      now: () => async.getClock(DateTime.utc(2026)).now(),
      random: FixedRandom(0),
    );
    stream.signals.listen(signals.add);
  }

  late final FakeTransport transport;
  late final HintStream stream;
  final sockets = <FakeEventSocket>[];
  final signals = <HintSignal>[];
  final failures = <Object>[];

  /// Every socket the Gateway accepts is closed with this code at once.
  int? closeImmediately;

  int get readAgain => signals.whereType<HintsReadAgain>().length;
  List<String> get hints => [
    for (final signal in signals)
      if (signal is HintArrived) signal.type,
  ];
}

void main() {
  test('asks for its kinds and reports hints', () {
    fakeAsync((async) {
      final h = _Harness(async)..stream.start();
      async.flushMicrotasks();
      final target = h.transport.connects.single;
      expect(target.path, '/api/hints');
      expect(target.queryParameters, {'sessions': '1', 'pots': '1'});
      expect(h.stream.state, EventConnectionState.connected);
      expect(h.readAgain, 1, reason: 'the first open reads everything');
      h.sockets.last.push({'type': 'sessions_changed'});
      h.sockets.last.push({'type': 'pots_changed'});
      h.sockets.last.push({'type': 'pi_event', 'epoch': 1, 'sequence': 1});
      async.flushMicrotasks();
      expect(h.hints, ['sessions_changed', 'pots_changed']);
    });
  });

  test('a reconnect asks for a new read', () {
    fakeAsync((async) {
      final h = _Harness(async)..stream.start();
      async.flushMicrotasks();
      h.sockets.last.serverClose(1006);
      async.flushMicrotasks();
      expect(h.stream.state, EventConnectionState.waiting);
      async.elapse(const Duration(milliseconds: 750));
      expect(h.stream.state, EventConnectionState.connected);
      expect(h.readAgain, 2);
    });
  });

  test('close code 1013 connects again at once', () {
    fakeAsync((async) {
      final h = _Harness(async)..stream.start();
      async.flushMicrotasks();
      h.sockets.last.serverClose(backpressureCloseCode, 'resync required');
      async.flushMicrotasks();
      expect(h.sockets, hasLength(2));
      expect(h.stream.state, EventConnectionState.connected);
      expect(h.readAgain, 2);
    });
  });

  test('backs off while the gateway cannot be reached', () {
    fakeAsync((async) {
      final h = _Harness(async)
        ..failures.addAll([
          const TransportException('down'),
          const TransportException('down'),
        ])
        ..stream.start();
      async.flushMicrotasks();
      expect(h.stream.state, EventConnectionState.waiting);
      async.elapse(const Duration(milliseconds: 750));
      expect(h.stream.state, EventConnectionState.waiting);
      async.elapse(const Duration(milliseconds: 1500));
      expect(h.stream.state, EventConnectionState.connected);
      expect(h.readAgain, 1);
    });
  });

  test('4401 and a 401 refusal stop with PairingRequired', () {
    fakeAsync((async) {
      final h = _Harness(async)..stream.start();
      async.flushMicrotasks();
      h.sockets.last.serverClose(4401);
      async.flushMicrotasks();
      expect(h.stream.state, EventConnectionState.stopped);
      expect(
        h.signals.whereType<HintsStopped>().single.error,
        isA<PairingRequired>(),
      );
      async.elapse(const Duration(minutes: 1));
      expect(h.sockets, hasLength(1), reason: 'no retry after a fatal close');

      final refused = _Harness(async)
        ..failures.add(const EventSocketRefused(401, 'no'))
        ..stream.start();
      async.flushMicrotasks();
      expect(
        refused.signals.whereType<HintsStopped>().single.error,
        isA<PairingRequired>(),
      );
    });
  });

  for (final code in [4400, 4403, 4404, 1000, 1006, 1011]) {
    test('a socket closed with $code right after the open backs off', () {
      fakeAsync((async) {
        final h = _Harness(async)
          ..closeImmediately = code
          ..stream.start();
        async.flushMicrotasks();
        expect(h.stream.state, EventConnectionState.waiting);
        expect(h.signals.whereType<HintsStopped>(), isEmpty);
        // Opens at 0, 0.75, 2.25, 5.25, 11.25, 23.25 s ...: it keeps trying
        // and the gaps grow instead of starting over at every open.
        async.elapse(const Duration(seconds: 6));
        expect(h.sockets, hasLength(4));
        async.elapse(const Duration(seconds: 54));
        expect(h.sockets.length, inInclusiveRange(6, 9));
        expect(h.stream.state, isNot(EventConnectionState.stopped));
        unawaited(h.stream.close());
      });
    });
  }

  test('the state leaves connected when the socket closes', () {
    fakeAsync((async) {
      final h = _Harness(async)..stream.start();
      async.flushMicrotasks();
      expect(h.stream.state, EventConnectionState.connected);
      h.sockets.last.serverClose(4400, 'Invalid request');
      async.flushMicrotasks();
      expect(h.stream.state, EventConnectionState.waiting);
      expect(h.signals.whereType<HintConnectionChanged>().map((s) => s.state), [
        EventConnectionState.connecting,
        EventConnectionState.connected,
        EventConnectionState.waiting,
      ]);
      async.elapse(const Duration(milliseconds: 750));
      expect(h.stream.state, EventConnectionState.connected);
      expect(h.sockets, hasLength(2));
    });
  });

  test('the backoff starts over after a socket stayed open', () {
    fakeAsync((async) {
      final h = _Harness(async)..stream.start();
      async.flushMicrotasks();
      h.sockets.last.serverClose(1006);
      async.elapse(const Duration(milliseconds: 750));
      h.sockets.last.serverClose(1006);
      async.flushMicrotasks();
      expect(h.stream.attempts, 2);
      async.elapse(const Duration(milliseconds: 1500));
      expect(h.sockets, hasLength(3));
      async.elapse(const Duration(seconds: 10));
      h.sockets.last.serverClose(1006);
      async.flushMicrotasks();
      expect(h.stream.attempts, 1, reason: 'counting from the last close');
      async.elapse(const Duration(milliseconds: 750));
      expect(h.sockets, hasLength(4));
    });
  });

  test('a refused upgrade other than 401 and 426 is retried', () {
    fakeAsync((async) {
      final h = _Harness(async)
        ..failures.addAll([
          const EventSocketRefused(400, 'bad'),
          const EventSocketRefused(404, 'gone'),
          const EventSocketRefused(503, 'busy'),
        ])
        ..stream.start();
      async.elapse(const Duration(seconds: 10));
      expect(h.signals.whereType<HintsStopped>(), isEmpty);
      expect(h.stream.state, EventConnectionState.connected);
    });
  });
}
