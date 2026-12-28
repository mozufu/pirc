// A connection that died without either side being told looks open forever.
// The Gateway sends a frame at least every 30 s on a socket that asks for it,
// so 45 s without any frame means the connection is gone.
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/hints.dart';
import 'package:pirc_client/pirc_client.dart';

import 'support/harness.dart';
import 'support/session_fixture.dart';
import 'support/work_fixtures.dart';

const _keepalive = {'type': 'keepalive'};

FakeGateway _gateway({required bool keepalive}) {
  final gateway = WorkFixture().install(
    FakeGateway(capabilities: capabilitiesJson(socketKeepalive: keepalive)),
  );
  FixtureSession('joined-mid-stream.json').install(gateway);
  return gateway;
}

List<FakeEventSocket> _opened(FakeGateway gateway, String path) => [
  for (final socket in gateway.sockets)
    if (socket.target.path == path) socket,
];

void main() {
  for (final path in ['/api/hints', '/api/events']) {
    appTest('$path: 45 s without a frame opens a new socket', (tester) async {
      final gateway = _gateway(keepalive: true);
      final container = await pumpApp(
        tester,
        gateway: gateway,
        location: '/work?open=s2',
        reduceMotion: true,
      );
      final first = _opened(gateway, path).single;
      expect(first.target.queryParameters['keepalive'], '1');

      // Keepalives hold it open.
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(seconds: 30));
        first.push(_keepalive);
        await tester.pump();
      }
      expect(_opened(gateway, path), hasLength(1));

      // From here on nothing arrives, and no close either.
      await tester.pump(const Duration(seconds: 44));
      expect(_opened(gateway, path), hasLength(1));
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
      expect(_opened(gateway, path), hasLength(2));
      expect(first.closedByClient, isTrue);
      expect(container.read(hintsProvider), EventConnectionState.connected);
    });
  }

  appTest('a Gateway that sends no keepalives keeps its quiet sockets', (
    tester,
  ) async {
    final gateway = _gateway(keepalive: false);
    await pumpApp(
      tester,
      gateway: gateway,
      location: '/work?open=s2',
      reduceMotion: true,
    );
    await tester.pump(const Duration(minutes: 5));
    for (final path in ['/api/hints', '/api/events']) {
      expect(_opened(gateway, path), hasLength(1), reason: path);
      expect(
        _opened(gateway, path).single.target.queryParameters,
        isNot(contains('keepalive')),
      );
    }
  });
}
