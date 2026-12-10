import 'package:pirc_client/pirc_client.dart';
import 'package:test/test.dart';

import 'support/fakes.dart';

final _digest = 'ab' * 32;

Map<String, Object?> _request({Object? binding}) => {
  'id': 'req1',
  'status': 'pending',
  'expiresAt': 2000,
  'serverNow': 1000,
  'deviceName': 'Pixel',
  'capabilities': ['updates:apply'],
  'binding': ?binding,
};

void main() {
  group('a bound management request', () {
    test('carries the kind, digest and summary the Gateway wrote', () {
      final request = ManagementRequest.fromJson(
        _request(
          binding: {
            'kind': 'update_plan',
            'digest': _digest,
            'summary': 'Update to 0.12.0',
          },
        ),
      );
      expect(request.capabilities, ['updates:apply']);
      expect(request.binding?.kind, 'update_plan');
      expect(request.binding?.digest, _digest);
      expect(request.binding?.summary, 'Update to 0.12.0');
    });

    test('an ordinary request has no binding', () {
      expect(ManagementRequest.fromJson(_request()).binding, isNull);
    });

    test('a binding with a missing or mistyped part is not a binding', () {
      for (final broken in [
        {'kind': 'update_plan', 'digest': _digest},
        {'kind': 'update_plan', 'summary': 'x'},
        {'digest': _digest, 'summary': 'x'},
        {'kind': 'update_plan', 'digest': 7, 'summary': 'x'},
        'update_plan',
      ]) {
        expect(
          ManagementRequest.fromJson(_request(binding: broken)).binding,
          isNull,
          reason: '$broken',
        );
      }
    });

    test('the claim names the digest, an ordinary claim does not', () async {
      final transport = FakeTransport(
        onSend: (request) async => reply(200, {
          'token': 'pirc_mgmt_x',
          'expiresAt': 2000,
          'serverNow': 1000,
          'capabilities': ['updates:apply'],
          'binding': {
            'kind': 'export_selection',
            'digest': _digest,
            'summary': 'Export 3 conversations',
          },
        }),
      );
      final api = ManagementApi(ApiClient(transport));
      final bound = await api.claim('req1', 'verifier', digest: _digest);
      expect(
        transport.requests.single.path,
        '/api/native-management/requests/req1/claim',
      );
      expect(transport.requests.single.json, {
        'verifier': 'verifier',
        'digest': _digest,
      });
      expect(bound.binding?.kind, 'export_selection');
      expect(bound.binding?.summary, 'Export 3 conversations');

      await api.claim('req1', 'verifier');
      expect(transport.requests.last.json, {'verifier': 'verifier'});
    });

    test('an ordinary grant has no binding', () {
      final grant = ManagementGrantToken.fromJson({
        'token': 'pirc_mgmt_x',
        'expiresAt': 2000,
        'serverNow': 1000,
        'capabilities': ['providers'],
      });
      expect(grant.binding, isNull);
    });
  });
}
