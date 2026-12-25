import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_client/pirc_client.dart';

import 'support/antigravity.dart';
import 'support/harness.dart';
import 'support/work_fixtures.dart';

final _item = find.byKey(const ValueKey('antigravity-model'));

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
      {'provider': 'openai', 'id': 'gpt', 'name': 'GPT'},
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
  await tester.tap(find.text('Travel').last);
  await tester.pumpAndSettle();
  await tester.enterText(
    find.byKey(const Key('new-conversation-field')),
    'Start here',
  );
  await tester.pumpAndSettle();
}

Future<void> _openModels(
  WidgetTester tester, {
  String chip = 'Default model',
  String row = 'Model',
}) async {
  await tester.tap(find.widgetWithText(TextButton, chip));
  await tester.pumpAndSettle();
  await tester.tap(find.widgetWithText(ListTile, row));
  await tester.pumpAndSettle();
}

void main() {
  appTest('switched off, there is no group and no node is asked', (
    tester,
  ) async {
    final gateway = _gateway();
    installAntigravity(gateway, enabled: false, states: {'laptop': 'ready'});
    await _open(tester, gateway);
    await _openModels(tester);
    expect(_item, findsNothing);
    expect(gateway.sent('GET', '/api/antigravity/nodes/laptop'), isEmpty);
  });

  appTest('a node that is not ready offers no group', (tester) async {
    final gateway = _gateway();
    installAntigravity(gateway, states: {'laptop': 'could_not_check'});
    await _open(tester, gateway);
    await _openModels(tester);
    expect(_item, findsNothing);
  });

  appTest('a ready node offers Antigravity, sent as antigravity/default', (
    tester,
  ) async {
    final gateway = _gateway();
    installAntigravity(gateway, states: {'laptop': 'ready'});
    await _open(tester, gateway);
    await _openModels(tester);
    expect(find.text('Antigravity'), findsOneWidget);
    expect(find.text('Runs on laptop'), findsOneWidget);
    await tester.tap(_item);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextButton, 'Antigravity'), findsOneWidget);
    expect(find.textContaining('Not connected'), findsNothing);
    await tester.tap(find.widgetWithText(TextButton, 'Antigravity'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(ListTile, 'Thinking'), findsNothing);
    await tester.tapAt(const Offset(8, 8));
    await tester.pumpAndSettle();
    expect(gateway.sent('GET', '/api/antigravity/nodes/laptop'), hasLength(1));
    await tester.tap(find.byTooltip('Send'));
    await tester.pumpAndSettle();
    final submission =
        (gateway
                    .sent('POST', '/api/conversation-submissions/prepare')
                    .single
                    .json!
                as Map)['submission']!
            as Map;
    expect(submission['model'], {'provider': 'antigravity', 'id': 'default'});
    expect(submission['thinking'], isNull);
  });

  for (final (code, message, shown) in [
    (
      'antigravity_disabled',
      'Run Antigravity is switched off',
      '「執行 Antigravity」已關閉',
    ),
    (
      'antigravity_work_only',
      'Antigravity runs Work conversations only',
      'Antigravity 只能執行工作對話',
    ),
    (
      'antigravity_node_unready',
      'Sign in to Antigravity on this node',
      '這台主機尚未登入',
    ),
  ]) {
    appTest('$code reads in Traditional Chinese', (tester) async {
      final gateway = _gateway(accept: (_) => apiError(409, code, message));
      installAntigravity(gateway, states: {'laptop': 'ready'});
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
      await _openModels(tester, chip: '預設模型', row: '模型');
      await tester.tap(_item);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('送出'));
      await tester.pumpAndSettle();
      expect(find.text(shown), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
