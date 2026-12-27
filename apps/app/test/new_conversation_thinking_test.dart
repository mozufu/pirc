import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/harness.dart';
import 'support/work_fixtures.dart';

Future<FakeGateway> _open(WidgetTester tester) async {
  final gateway = WorkFixture().install();
  gateway.json['GET /api/models'] = (_) => {
    'models': [
      {
        'provider': 'anthropic',
        'id': 'opus',
        'name': 'Opus',
        'thinkingLevels': ['low', 'medium', 'high', 'max'],
      },
      {
        'provider': 'local',
        'id': 'small',
        'name': 'Small',
        'thinkingLevels': ['low', 'high'],
      },
      {
        'provider': 'local',
        'id': 'tiny',
        'name': 'Tiny',
        'thinkingLevels': <String>[],
      },
    ],
    'defaultModel': {'provider': 'anthropic', 'id': 'opus'},
  };
  await pumpApp(
    tester,
    gateway: gateway,
    width: 1300,
    location: '/work?open=new',
    reduceMotion: true,
  );
  await tester.enterText(
    find.byKey(const Key('new-conversation-field')),
    'Start here',
  );
  await tester.pumpAndSettle();
  return gateway;
}

Future<void> _pick(
  WidgetTester tester,
  String chip,
  String row,
  String choice,
) async {
  await tester.tap(find.widgetWithText(TextButton, chip));
  await tester.pumpAndSettle();
  await tester.tap(find.widgetWithText(ListTile, row));
  await tester.pumpAndSettle();
  await tester.tap(find.widgetWithText(ListTile, choice).last);
  await tester.pumpAndSettle();
}

void main() {
  appTest('the thinking row works with the default model', (tester) async {
    await _open(tester);
    await _pick(tester, 'Default model', 'Thinking', 'High');
    expect(find.text('Default model · High'), findsOneWidget);
  });

  appTest('a level chosen first is fitted to the chosen model', (tester) async {
    await _open(tester);
    await _pick(tester, 'Default model', 'Thinking', 'Max');
    await _pick(tester, 'Default model · Max', 'Model', 'Small');
    expect(find.text('Small · High'), findsOneWidget);
    await _pick(tester, 'Small · High', 'Model', 'Tiny');
    expect(find.widgetWithText(TextButton, 'Tiny'), findsOneWidget);
  });
}
