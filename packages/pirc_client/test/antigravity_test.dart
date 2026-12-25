import 'package:pirc_client/pirc_client.dart';
import 'package:test/test.dart';

import 'support/fakes.dart';

void main() {
  test('the switch is turned on with the accepted notice, and a node state is '
      'read', () async {
    var enabled = false;
    final transport = FakeTransport(
      onSend: (request) async => switch ('${request.method} ${request.path}') {
        'GET /api/antigravity' || 'PUT /api/antigravity' => reply(200, {
          'enabled': enabled,
          'noticeVersion': 1,
        }),
        'GET /api/antigravity/nodes/build%20box' => reply(200, {
          'nodeId': 'build box',
          'state': 'not_signed_in',
          'version': '1.6.4',
          'signInCommand': 'pirc-node antigravity login',
          'account': 'ana',
        }),
        _ => reply(200, {'state': 'something_new'}),
      },
    );
    final antigravity = AntigravityApi(ApiClient(transport));
    final off = await antigravity.current();
    expect(off.enabled, false);
    expect(off.noticeVersion, antigravityNoticeVersion);
    enabled = true;
    expect((await antigravity.setEnabled(true)).enabled, true);
    expect(transport.requests.last.json, {
      'enabled': true,
      'noticeVersion': antigravityNoticeVersion,
    });
    enabled = false;
    await antigravity.setEnabled(false);
    expect(transport.requests.last.json, {'enabled': false});

    final signedOut = await antigravity.node('build box');
    expect(signedOut.state, AntigravityState.notSignedIn);
    expect(signedOut.version, '1.6.4');
    expect(signedOut.signInCommand, 'pirc-node antigravity login');
    expect(signedOut.account, 'ana');
    expect(signedOut.ready, false);
    // A state from a newer Gateway is not mistaken for ready.
    final unknown = await antigravity.node('other');
    expect(unknown.state, isNull);
    expect(unknown.ready, false);
  });

  test('only features.antigravity says the Gateway has it', () {
    Capabilities of(Object? feature) => Capabilities.fromJson({
      'apiVersion': apiVersion,
      'features': {'antigravity': ?feature},
    });
    expect(of(null).supportsAntigravity, false);
    expect(
      of({
        'supported': true,
        'enabled': false,
        'version': 1,
      }).supportsAntigravity,
      true,
    );
    expect(of({'supported': true}).supportsAntigravity, false);
  });

  test('the Antigravity reference is never a gone model', () {
    expect(isAntigravity('antigravity', 'default'), true);
    expect(isAntigravity('antigravity', 'pro'), false);
    expect(modelGone('antigravity', 'default', const []), isNull);
    expect(modelGone('antigravity', 'pro', const []), ModelGone.providerOff);
  });

  test('a refusal to start names the node state', () {
    expect(
      antigravityStateOfRefusal(
        'Antigravity could not be checked on this node',
      ),
      AntigravityState.couldNotCheck,
    );
    expect(antigravityStateOfRefusal('The selected Node is offline'), isNull);
  });

  test('a turn usage entry keeps its figures', () {
    Message? message(Object? details) => piMessage({
      'role': 'custom',
      'customType': 'antigravity.usage',
      'display': true,
      'content': 'Antigravity: 1500 input tokens.',
      'details': details,
      'timestamp': 1,
    });
    final usage = message({
      'inputTokens': 1500,
      'outputTokens': 20,
      'cacheReadTokens': 1000,
      'thoughtTokens': 5,
    })!;
    expect(usage.systemKind, 'antigravity-usage');
    expect(usage.antigravityUsage!.inputTokens, 1500);
    expect(usage.antigravityUsage!.outputTokens, 20);
    expect(usage.antigravityUsage!.cacheReadTokens, 1000);
    // Without details the entry stays the plain one, with its text.
    final plain = message(null)!;
    expect(plain.systemKind, 'custom');
    expect(plain.content, 'Antigravity: 1500 input tokens.');
  });
}
