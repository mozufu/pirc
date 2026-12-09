import 'package:pirc_client/pirc_client.dart';
import 'package:test/test.dart';

import 'support/fakes.dart';

Map<String, Object?> _document(int version) => {
  'apiVersion': version,
  'server': {'version': '2.0.0'},
  'features': {
    'firstSend': {'supported': true, 'enabled': true, 'version': 2},
  },
};

void main() {
  test('connect reads the capability document first', () async {
    final requests = <ApiRequest>[];
    final api = ApiClient(
      FakeTransport(
        onSend: (request) async {
          requests.add(request);
          return reply(200, _document(2));
        },
      ),
    );
    final capabilities = await api.connect();
    expect(requests.single.path, '/api/capabilities');
    expect(capabilities.apiVersion, apiVersion);
  });

  test('connect refuses a Gateway with another API version', () async {
    final api = ApiClient(
      FakeTransport(onSend: (_) async => reply(200, _document(3))),
    );
    await expectLater(api.connect(), throwsA(isA<ClientUpgradeRequired>()));
  });

  test('a 426 from the Gateway is an upgrade request', () async {
    final api = ApiClient(
      FakeTransport(
        onSend: (_) async => reply(426, {
          'error': {
            'code': 'client_upgrade_required',
            'message': 'This version of the app is out of date.',
          },
        }),
      ),
    );
    await expectLater(api.connect(), throwsA(isA<ClientUpgradeRequired>()));
  });

  test('onFatal hears a 401 or 426 from any route, and nothing else', () async {
    final heard = <PircException>[];
    final statuses = {'/a': 401, '/b': 426, '/c': 403, '/d': 404, '/e': 200};
    final api = ApiClient(
      FakeTransport(
        onSend: (request) async => reply(statuses[request.path]!, {
          'error': {'code': 'x', 'message': 'm'},
        }),
      ),
      onFatal: heard.add,
    );
    for (final path in statuses.keys) {
      try {
        await api.get(path);
      } on ApiError {
        // Each caller still gets its own error.
      }
    }
    // A raw send (recordings, uploads) is covered too.
    await api.send(const ApiRequest.get('/a'));
    expect(heard.map((e) => e.runtimeType), [
      PairingRequired,
      ClientUpgradeRequired,
      PairingRequired,
    ]);
  });

  group('hint kinds in the capability document', () {
    const wanted = {...baseHintKinds, 'updates', 'devices'};

    test('are read when the Gateway lists them', () {
      final capabilities = Capabilities.fromJson({
        ..._document(2),
        'hintKinds': ['pots', 'updates', 'someFutureKind', 7],
      });
      expect(capabilities.hintKinds, {'pots', 'updates', 'someFutureKind'});
      // Only the kinds both sides know.
      expect(capabilities.hintKindsFor(wanted), {'pots', 'updates'});
    });

    test('fall back to the base kinds when the Gateway lists none', () {
      final capabilities = Capabilities.fromJson(_document(2));
      expect(capabilities.hintKinds, isNull);
      expect(capabilities.hintKindsFor(wanted), baseHintKinds);
      expect(baseHintKinds, isNot(contains('updates')));
      expect(baseHintKinds, isNot(contains('devices')));
      expect(hintKinds, containsAll(baseHintKinds));
    });

    test('never leave the socket without a kind', () {
      final capabilities = Capabilities.fromJson({
        ..._document(2),
        'hintKinds': ['someFutureKind'],
      });
      expect(capabilities.hintKindsFor(wanted), baseHintKinds);
    });
  });
}
