// When the network returns or the app comes back to the front, both sockets
// try at once instead of waiting out the backoff (which grows to 20 s).
//
// Each case lets the Gateway be away long enough for the backoff to reach its
// cap, brings the Gateway back right after a failed attempt, gives one signal
// and measures how long the app stays without its socket: the hint socket, or
// the event stream of an open work.
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/connection.dart';
import 'package:pirc_app/src/connection/hints.dart';
import 'package:pirc_client/pirc_client.dart';

import 'support/harness.dart';
import 'support/session_fixture.dart';
import 'support/work_fixtures.dart';

const _hints = '/api/hints';
const _events = '/api/events';
const _step = Duration(milliseconds: 100);

void _lifecycle(WidgetTester tester, List<AppLifecycleState> states) {
  states.forEach(tester.binding.handleAppLifecycleStateChanged);
}

/// Counts the socket connects of each path, refused ones included.
class _Counting extends FakeGateway {
  final connects = <String, int>{};

  @override
  Transport transport(TransportConfig config, TokenStore? tokens) =>
      _CountingTransport(super.transport(config, tokens), this);
}

class _CountingTransport implements Transport {
  _CountingTransport(this._inner, this._gateway);
  final Transport _inner;
  final _Counting _gateway;

  @override
  TransportConfig get config => _inner.config;

  @override
  Future<ApiResponse> send(ApiRequest request) => _inner.send(request);

  @override
  Future<EventSocket> connectEvents(Uri target) {
    _gateway.connects.update(target.path, (n) => n + 1, ifAbsent: () => 1);
    return _inner.connectEvents(target);
  }

  @override
  void close() => _inner.close();
}

class _Away {
  _Away(this.tester, {this.path = _hints, this.location = '/work'});
  final WidgetTester tester;
  final String path;
  final String location;
  final gateway = WorkFixture().install(_Counting()) as _Counting;
  final network = FakeNetworkHint();
  late final ProviderContainer container;

  int get _opened => gateway.sockets.where((s) => s.target.path == path).length;

  Future<void> start() async {
    if (path == _events) {
      FixtureSession('joined-mid-stream.json').install(gateway);
    }
    container = await pumpApp(
      tester,
      gateway: gateway,
      location: location,
      reduceMotion: true,
      network: network,
    );
    await tester.pump(const Duration(seconds: 15));
    expect(container.read(hintsProvider), EventConnectionState.connected);
    expect(_opened, 1);
  }

  /// The network goes: the sockets break and every connect fails.
  Future<void> leave() async {
    network.set(false);
    for (final socket in [...gateway.sockets]) {
      gateway.connectErrors[socket.target.path] = const TransportException(
        'unreachable',
      );
      socket.serverClose(1006);
    }
    // Long enough for the wait to reach its 20 s cap.
    await tester.pump(const Duration(seconds: 90));
  }

  /// The next attempt has just failed, then the Gateway is reachable again.
  Future<void> reachableAfterAFailure() async {
    final before = gateway.connects[path];
    while (gateway.connects[path] == before) {
      await tester.pump(_step);
    }
    gateway.connectErrors.clear();
  }

  /// Seconds until the socket is open again.
  Future<double> secondsUntilOpen() async {
    for (var i = 0; i <= 400; i++) {
      if (_opened > 1) return i / 10;
      await tester.pump(_step);
    }
    return double.infinity;
  }
}

void main() {
  appTest('control: without a signal the app waits out the backoff', (
    tester,
  ) async {
    final away = _Away(tester);
    await away.start();
    await away.leave();
    await away.reachableAfterAFailure();
    final waited = await away.secondsUntilOpen();
    expect(waited, inInclusiveRange(18, 21));
  });

  appTest('control: retryNow reconnects at once', (tester) async {
    final away = _Away(tester);
    await away.start();
    await away.leave();
    await away.reachableAfterAFailure();
    away.container.read(hintsProvider.notifier).retryNow();
    final waited = await away.secondsUntilOpen();
    expect(waited, lessThanOrEqualTo(1));
  });

  appTest('connectivity regained: retry early', (tester) async {
    final away = _Away(tester);
    await away.start();
    await away.leave();
    await away.reachableAfterAFailure();
    away.network.set(true);
    final waited = await away.secondsUntilOpen();
    expect(waited, lessThanOrEqualTo(1), reason: 'early retry');
  });

  appTest('connectivity regained: the events of an open work retry early', (
    tester,
  ) async {
    final away = _Away(tester, path: _events, location: '/work?open=s2');
    await away.start();
    await away.leave();
    await away.reachableAfterAFailure();
    away.network.set(true);
    final waited = await away.secondsUntilOpen();
    expect(waited, lessThanOrEqualTo(1), reason: 'early retry');
  });

  appTest('the app comes back to the front: retry early', (tester) async {
    final away = _Away(tester);
    await away.start();
    _lifecycle(tester, [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]);
    await away.leave();
    await away.reachableAfterAFailure();
    _lifecycle(tester, [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]);
    final waited = await away.secondsUntilOpen();
    expect(waited, lessThanOrEqualTo(1), reason: 'early retry');
  });

  appTest('a cold start without a network: retry when it returns', (
    tester,
  ) async {
    final gateway = WorkFixture().install()
      ..sendError = const TransportException('unreachable');
    final network = FakeNetworkHint(online: false);
    final container = await pumpApp(
      tester,
      gateway: gateway,
      location: '/work',
      reduceMotion: true,
      network: network,
      settle: false,
    );
    await tester.pump(const Duration(seconds: 90));
    int tries() => gateway.sent('GET', '/api/capabilities').length;
    final before = tries();
    for (var i = 0; i < 400 && tries() == before; i++) {
      await tester.pump(_step);
    }
    await tester.pump(_step);
    gateway.sendError = null;
    network.set(true);
    var waited = 0;
    while (container.read(connectionProvider).phase != ConnectionPhase.online &&
        waited < 400) {
      await tester.pump(_step);
      waited++;
    }
    expect(waited / 10, lessThanOrEqualTo(1), reason: 'early retry');
  });

  appTest('signals that keep coming move the retry at most once a second', (
    tester,
  ) async {
    final away = _Away(tester);
    await away.start();
    await away.leave();
    final before = away.gateway.connects[_hints]!;
    // Ten returns of the network within one second.
    for (var i = 0; i < 10; i++) {
      away.network.set(true);
      await tester.pump(const Duration(milliseconds: 20));
      away.network.set(false);
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(away.gateway.connects[_hints]! - before, lessThanOrEqualTo(2));
  });

  appTest('a break shorter than three seconds shows no banner', (tester) async {
    final away = _Away(tester);
    await away.start();
    away.gateway.socket(_hints)!.serverClose(1006);
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Reconnecting…'), findsNothing);
    await tester.pump(const Duration(seconds: 3));
    expect(away.container.read(hintsProvider), EventConnectionState.connected);
    expect(find.text('Reconnecting…'), findsNothing);
  });

  appTest('a longer break shows the banner after three seconds', (
    tester,
  ) async {
    final away = _Away(tester);
    await away.start();
    // The Gateway goes; the network stays.
    away.gateway.connectErrors[_hints] = const TransportException(
      'unreachable',
    );
    away.gateway.socket(_hints)!.serverClose(1006);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(find.text('Reconnecting…'), findsOneWidget);
  });
}
