import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_client/pirc_client.dart';

import 'support/claude_code.dart';
import 'support/harness.dart';
import 'support/work_fixtures.dart';

final _item = find.byKey(const ValueKey('claude-code-model'));
final _field = find.byKey(const Key('new-conversation-field'));

/// The Work fixture with a catalog, both nodes online and a first send that
/// reaches [accept].
FakeGateway _gateway({Object? Function(ApiRequest)? accept}) {
  final gateway = WorkFixture().install();
  gateway.json['GET /api/nodes'] = (_) => {
    'nodes': [
      {'id': 'laptop', 'role': 'node'},
      {'id': 'ci', 'role': 'node'},
    ],
  };
  gateway.json['GET /api/models'] = (_) => {
    'models': [
      {
        'provider': 'openai',
        'id': 'gpt',
        'name': 'GPT',
        'thinkingLevels': ['low', 'high'],
      },
    ],
  };
  gateway.routes.add((request) {
    if (!request.path.startsWith('/api/conversation-submissions/')) return null;
    final parts = request.path.split('/');
    final step = parts.last;
    final operation = step == 'prepare'
        ? (request.json! as Map)['operationId'] as String
        : parts[3];
    if (step == 'accept' && accept != null) {
      final refused = accept(request);
      if (refused is ApiResponse) return refused;
    }
    return reply(200, {
      'preparation': {
        'operationId': operation,
        'state': 'preparing',
        'workspaceId': 'laptop:travel',
      },
    });
  });
  return gateway;
}

Future<void> _open(
  WidgetTester tester,
  FakeGateway gateway, {
  double width = 1300,
  Saved? saved,
  String workspace = 'Travel',
}) async {
  await pumpApp(
    tester,
    gateway: gateway,
    width: width,
    location: '/work?open=new',
    saved: saved,
    reduceMotion: true,
  );
  await tester.tap(find.byKey(const Key('workspace-row')));
  await tester.pumpAndSettle();
  await tester.tap(find.text(workspace).last);
  await tester.pumpAndSettle();
  await tester.enterText(_field, 'Start here');
  await tester.pumpAndSettle();
}

Future<void> _openModels(
  WidgetTester tester, {
  String chip = 'Default model',
}) async {
  await tester.tap(find.widgetWithText(TextButton, chip));
  await tester.pumpAndSettle();
  await tester.tap(find.widgetWithText(ListTile, 'Model'));
  await tester.pumpAndSettle();
}

List<Map<String, Object?>> _submissions(FakeGateway gateway) => [
  for (final request in gateway.sent(
    'POST',
    '/api/conversation-submissions/prepare',
  ))
    (request.json! as Map).cast<String, Object?>(),
];

void main() {
  appTest('an older Gateway offers no Claude Code and is not asked', (
    tester,
  ) async {
    final gateway = _gateway();
    await _open(tester, gateway);
    await _openModels(tester);
    expect(find.text('GPT'), findsOneWidget);
    expect(_item, findsNothing);
    expect(find.text('Claude Code'), findsNothing);
    expect(
      gateway.requests.where((r) => r.path.startsWith('/api/claude-code')),
      isEmpty,
    );
  });

  appTest('switched off, there is no group and no node is asked', (
    tester,
  ) async {
    final gateway = _gateway();
    installClaudeCode(gateway, enabled: false, states: {'laptop': 'ready'});
    await _open(tester, gateway);
    await _openModels(tester);
    expect(_item, findsNothing);
    expect(gateway.sent('GET', '/api/claude-code/nodes/laptop'), isEmpty);
  });

  appTest('a node that is not ready offers no group', (tester) async {
    final gateway = _gateway();
    installClaudeCode(gateway, states: {'laptop': 'not_signed_in'});
    await _open(tester, gateway);
    await _openModels(tester);
    expect(_item, findsNothing);
    expect(find.text('Claude Code'), findsNothing);
  });

  appTest('a ready node offers Claude Code, which has no thinking level and '
      'is sent as claude-code/default', (tester) async {
    final gateway = _gateway();
    installClaudeCode(gateway, states: {'laptop': 'ready'});
    await _open(tester, gateway);

    // A thinking level picked before does not follow.
    await tester.tap(find.widgetWithText(TextButton, 'Default model'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, 'Model'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, 'GPT'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'GPT'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, 'Thinking'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, 'High'));
    await tester.pumpAndSettle();

    await _openModels(tester, chip: 'GPT · High');
    expect(find.text('Claude Code'), findsOneWidget);
    expect(find.text('Its own default model'), findsOneWidget);
    expect(find.text('Runs on laptop'), findsOneWidget);
    await tester.tap(_item);
    await tester.pumpAndSettle();

    // The chip names the program and nothing else.
    expect(find.widgetWithText(TextButton, 'Claude Code'), findsOneWidget);
    expect(find.textContaining('Unavailable'), findsNothing);
    expect(find.textContaining('Not connected'), findsNothing);
    await tester.tap(find.widgetWithText(TextButton, 'Claude Code'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(ListTile, 'Thinking'), findsNothing);
    await tester.tapAt(const Offset(8, 8));
    await tester.pumpAndSettle();

    expect(gateway.sent('GET', '/api/claude-code/nodes/laptop'), hasLength(1));
    await tester.tap(find.byTooltip('Send'));
    await tester.pumpAndSettle();
    final submission = _submissions(gateway).single['submission']! as Map;
    expect(submission['model'], {'provider': 'claude-code', 'id': 'default'});
    expect(submission['thinking'], isNull);
  });

  appTest('a node that stopped being ready is named, and the next send is a '
      'new one', (tester) async {
    final gateway = _gateway(
      accept: (_) => apiError(
        409,
        'claude_code_node_unready',
        'Sign in to Claude Code on this node',
      ),
    );
    installClaudeCode(gateway, states: {'laptop': 'ready'});
    await _open(tester, gateway);
    await _openModels(tester);
    await tester.tap(_item);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Send'));
    await tester.pumpAndSettle();
    expect(
      find.text('Open a terminal on this node and sign in there'),
      findsOneWidget,
    );

    // Another model, then Send: nothing waits under the refused operation.
    await _openModels(tester, chip: 'Claude Code');
    await tester.tap(find.widgetWithText(ListTile, 'GPT'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Send'));
    await tester.pumpAndSettle();
    final sent = _submissions(gateway);
    expect(sent, hasLength(2));
    expect(sent[1]['operationId'], isNot(sent[0]['operationId']));
  });

  for (final (code, message, shown) in [
    (
      'claude_code_disabled',
      'Run Claude Code is switched off',
      '「執行 Claude Code」已關閉',
    ),
    (
      'claude_code_work_only',
      'Claude Code runs Work conversations only',
      'Claude Code 只能執行工作對話',
    ),
    (
      'claude_code_node_unready',
      'Update Claude Code on this node',
      '請更新這台主機上的 Claude Code',
    ),
  ]) {
    appTest('$code reads in Traditional Chinese', (tester) async {
      final gateway = _gateway(accept: (_) => apiError(409, code, message));
      installClaudeCode(gateway, states: {'laptop': 'ready'});
      await _open(
        tester,
        gateway,
        width: 375,
        saved: Saved(
          prefs: {
            PrefKeys.gatewayUrl: 'https://gateway.test/',
            PrefKeys.language: 'zh-TW',
          },
        ),
      );
      await tester.tap(find.widgetWithText(TextButton, '預設模型'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, '模型'));
      await tester.pumpAndSettle();
      await tester.tap(_item);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('送出'));
      await tester.pumpAndSettle();
      expect(find.text(shown), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
