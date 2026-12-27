import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/preferences.dart';

import 'support/activity_fixtures.dart';
import 'support/chat_fixtures.dart';
import 'support/harness.dart';
import 'support/work_fixtures.dart';

void main() {
  appTest('an answered approval does not read as approved', (tester) async {
    final gateway = ActivityFixture().install();
    gateway.json['GET /api/activity'] = (_) => {
      'activity': [
        activityJson(
          'x1',
          'approval_answered',
          'p-butler',
          'The user denied openai/gpt for "Compare"',
          at(9),
        ),
      ],
    };
    final container = await pumpApp(
      tester,
      gateway: gateway,
      location: '/activity',
      reduceMotion: true,
    );
    container.read(languageProvider.notifier).select('zh-TW');
    await tester.pumpAndSettle();
    expect(find.text('已回覆'), findsOneWidget);
    expect(find.text('已核准'), findsNothing);
  });

  appTest('a limit of 150,000 tokens reads 150K', (tester) async {
    final fixture = ConversationFixture();
    fixture.pots[0]['budgetLeft'] = {'tokens': 150000};
    final gateway = fixture.install();
    gateway.json['GET /api/pots/p-butler'] = (_) => {
      'pot': fullPotJson(fixture.pots.first, moneyMicros: null, tokens: 150000),
    };
    await pumpApp(
      tester,
      gateway: gateway,
      location: '/chat?open=t-butler',
      reduceMotion: true,
    );
    expect(find.textContaining('150K'), findsOneWidget);
    expect(find.textContaining('0.1M'), findsNothing);
  });

  appTest('an answer-only pot\'s settings mention no previous step', (
    tester,
  ) async {
    final fixture = PotProfileFixture();
    final gateway = fixture.install();
    gateway.json['GET /api/pots/p-butler'] = (_) => {
      'pot': fullPotJson(fixture.pots.first, reach: 'answer'),
    };
    await pumpApp(
      tester,
      gateway: gateway,
      width: 375,
      height: 3000,
      location: '/chat?open=settings:p-butler',
      reduceMotion: true,
    );
    final off = find.descendant(
      of: find.byKey(const ValueKey('work-models-off')),
      matching: find.byType(Text),
    );
    final said = tester.widget<Text>(off).data!;
    expect(said, contains('“Only answer you” is chosen under'));
    expect(said, isNot(contains('step')));
  });
}
