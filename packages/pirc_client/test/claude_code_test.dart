import 'package:pirc_client/pirc_client.dart';
import 'package:test/test.dart';

import 'support/fakes.dart';

void main() {
  test('the switch and a node state are read and written', () async {
    final transport = FakeTransport(
      onSend: (request) async => switch ('${request.method} ${request.path}') {
        'GET /api/claude-code' => reply(200, {'enabled': false}),
        'PUT /api/claude-code' => reply(200, {'enabled': true}),
        'GET /api/claude-code/nodes/build%20box' => reply(200, {
          'nodeId': 'build box',
          'state': 'too_old',
          'version': '2.1.0',
        }),
        _ => reply(200, {'state': 'something_new'}),
      },
    );
    final claude = ClaudeCodeApi(ApiClient(transport));
    expect(await claude.enabled(), false);
    expect(await claude.setEnabled(true), true);
    expect(transport.requests.last.json, {'enabled': true});
    final old = await claude.node('build box');
    expect(old.state, ClaudeCodeState.tooOld);
    expect(old.version, '2.1.0');
    expect(old.ready, false);
    // A state from a newer Gateway is not mistaken for ready.
    final unknown = await claude.node('other');
    expect(unknown.state, isNull);
    expect(unknown.ready, false);
  });

  test('only features.claudeCode says the Gateway has it', () {
    Capabilities of(Object? feature) => Capabilities.fromJson({
      'apiVersion': apiVersion,
      'features': {'claudeCode': ?feature},
    });
    expect(of(null).supportsClaudeCode, false);
    expect(
      of({
        'supported': true,
        'enabled': false,
        'version': 1,
      }).supportsClaudeCode,
      true,
    );
    expect(of({'supported': true}).supportsClaudeCode, false);
  });

  test('the Claude Code reference is never a gone model', () {
    expect(isClaudeCode('claude-code', 'default'), true);
    expect(isClaudeCode('claude-code', 'opus'), false);
    expect(modelGone('claude-code', 'default', const []), isNull);
    expect(modelGone('claude-code', 'opus', const []), ModelGone.providerOff);
  });

  test('a refusal to start names the node state', () {
    expect(
      claudeCodeStateOfRefusal('Sign in to Claude Code on this node'),
      ClaudeCodeState.notSignedIn,
    );
    expect(claudeCodeStateOfRefusal('The selected Node is offline'), isNull);
  });

  test('a turn usage entry keeps its figures', () {
    Message? message(Object? details) => piMessage({
      'role': 'custom',
      'customType': 'claude-code.usage',
      'display': true,
      'content': 'Claude Code: 1500 input tokens.',
      'details': details,
      'timestamp': 1,
    });
    final usage = message({
      'inputTokens': 100,
      'outputTokens': 20,
      'cacheReadTokens': 1000,
      'cacheWriteTokens': 400,
      'estimatedCostUsd': 0.0123,
    })!;
    expect(usage.systemKind, 'claude-code-usage');
    expect(usage.claudeUsage!.totalInputTokens, 1500);
    expect(usage.claudeUsage!.outputTokens, 20);
    expect(usage.claudeUsage!.estimatedCostUsd, 0.0123);
    expect(
      message({'estimatedCostUsd': null})!.claudeUsage!.estimatedCostUsd,
      isNull,
    );
    // Without details the entry stays the plain one, with its text.
    final plain = message(null)!;
    expect(plain.systemKind, 'custom');
    expect(plain.content, 'Claude Code: 1500 input tokens.');
  });
}
