import 'package:pirc_client/pirc_client.dart';
import 'package:test/test.dart';

import 'support/fakes.dart';

(ApiClient, FakeTransport) _answering(Object? json, {int status = 200}) {
  final transport = FakeTransport(onSend: (_) async => reply(status, json));
  return (ApiClient(transport), transport);
}

void main() {
  group('command domains', () {
    test(
      'reads the list, the built-in hosts and the machines behind',
      () async {
        final (api, transport) = _answering({
          'domains': ['docs.example.com', '*.example.org'],
          'revision': 4,
          'builtIn': ['github.com'],
          'maximum': 100,
          'nodes': [
            {'id': 'laptop', 'reason': 'offline'},
            {'id': 'build', 'reason': 'outdated'},
            {'id': 'other', 'reason': 'something new'},
          ],
        });
        final list = await CommandDomainsApi(api).get();
        final request = transport.requests.single;
        expect(request.method, 'GET');
        expect(request.path, '/api/pots/settings/command-domains');
        expect(list.domains, ['docs.example.com', '*.example.org']);
        expect(list.revision, 4);
        expect(list.builtIn, ['github.com']);
        expect(list.maximum, 100);
        expect(
          [for (final node in list.nodes) (node.id, node.state)],
          [
            ('laptop', CommandDomainNodeState.offline),
            ('build', CommandDomainNodeState.outdated),
            ('other', CommandDomainNodeState.unconfirmed),
          ],
        );
      },
    );

    test('a change puts the whole list with the revision', () async {
      final (api, transport) = _answering({'domains': [], 'revision': 5});
      await CommandDomainsApi(api).set(['a.example.com'], revision: 4);
      final request = transport.requests.single;
      expect(request.method, 'PUT');
      expect(request.path, CommandDomainsApi.path);
      expect(request.json, {
        'domains': ['a.example.com'],
        'revision': 4,
      });
    });

    test('is offered only when announced with a version', () {
      bool offered(Object? features) => Capabilities.fromJson({
        'features': features,
      }).supportsPotCommandDomains;
      Map<String, Object?> feature(Object? version) => {
        'potCommandDomains': {
          'supported': true,
          'enabled': true,
          'version': version,
        },
      };
      expect(offered(feature(1)), isTrue);
      expect(offered(feature(0)), isFalse);
      expect(offered(const <String, Object?>{}), isFalse);
    });
  });
}
