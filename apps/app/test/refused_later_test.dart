// An open page learns of an expired sign-in or another Gateway version when
// its socket is lost, asks again each minute, and reads the capabilities
// after each reconnect.
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/connection.dart';
import 'package:pirc_client/pirc_client.dart';

import 'support/harness.dart';

/// A gateway whose capability answer the test changes.
class _Gateway extends FakeGateway {
  ApiResponse? instead;

  @override
  Future<ApiResponse> answer(ApiRequest request) async {
    final answered = await super.answer(request);
    return request.path == '/api/capabilities' ? instead ?? answered : answered;
  }
}

void main() {
  for (final (name, refusal, refused) in [
    (
      'an expired sign-in',
      apiError(401, 'pairing_required'),
      ConnectionPhase.signedOut,
    ),
    (
      'a newer Gateway',
      reply(200, capabilitiesJson(apiVersion: apiVersion + 1)),
      ConnectionPhase.upgradeRequired,
    ),
  ]) {
    appTest('$name is said at once and asked about each minute', (
      tester,
    ) async {
      final gateway = _Gateway();
      final container = await pumpApp(tester, gateway: gateway, web: true);
      ConnectionPhase phase() => container.read(connectionProvider).phase;
      expect(phase(), ConnectionPhase.online);

      gateway.instead = refusal;
      gateway.socket('/api/hints')!.serverClose(1006);
      await tester.pumpAndSettle();
      expect(phase(), refused);

      final asked = gateway.sent('GET', '/api/capabilities').length;
      await tester.pump(const Duration(seconds: 61));
      await tester.pumpAndSettle();
      expect(gateway.sent('GET', '/api/capabilities'), hasLength(asked + 1));
      expect(phase(), refused);

      gateway.instead = null;
      await tester.pump(const Duration(seconds: 61));
      await tester.pumpAndSettle();
      expect(phase(), ConnectionPhase.online);
    });
  }

  appTest('a reconnect reads the capabilities again', (tester) async {
    final gateway = _Gateway();
    final container = await pumpApp(tester, gateway: gateway);
    String? version() => container
        .read(connectionProvider)
        .connection
        ?.capabilities
        .serverVersion;
    final before = version();

    gateway.capabilities = {
      ...capabilitiesJson(),
      'server': {'version': '9.9.9'},
    };
    gateway.socket('/api/hints')!.serverClose(1006);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(before, isNot('9.9.9'));
    expect(version(), '9.9.9');
    expect(container.read(connectionProvider).phase, ConnectionPhase.online);
  });
}
