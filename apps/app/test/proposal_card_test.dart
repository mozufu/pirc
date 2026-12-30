import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/preferences.dart';

import 'support/harness.dart';
import 'support/proposal_cards.dart';

Future<String> _cardText(
  WidgetTester tester,
  String language,
  ({FakeGateway gateway, String id}) served,
) async {
  await pumpApp(
    tester,
    gateway: served.gateway,
    saved: Saved(
      prefs: {
        PrefKeys.gatewayUrl: 'https://gateway.test/',
        PrefKeys.language: language,
      },
    ),
    location: '/work?open=${served.id}',
  );
  await tester.pumpAndSettle();
  return tester
      .widgetList<Text>(find.byType(Text))
      .map((text) => text.data ?? '')
      .join('\n');
}

void main() {
  final chinese = <String, List<String>>{
    'memory': [
      '目前的記憶（u1a2）：\nLives in Kyoto and takes the early train.',
      '提議的記憶：\nLives in Tokyo.',
      '你說的話：\n“I moved to Tokyo last week”',
      '你的決定會立即儲存',
    ],
    'calendar': [
      '提議的活動：Quarterly planning',
      '目前的活動：',
      '地點：Room 1',
      '核准後：',
      '2026年10月22日',
      '14:00',
      '15:30',
      'Asia/Taipei',
      '重複：每 2 週，逢週一、週四，共 6 次',
      '提醒：開始前 10、60 分鐘',
      '地點：The large meeting room on the third floor, east wing',
      '說明：Bring the numbers',
      '修改範圍：這一次和之後的每一次',
    ],
    'schedule': [
      'Morning check',
      '位置：laptop 上的 notes（每次執行都開新的工作階段）',
      'cron「0 9 * * 1-5」（Asia/Taipei）；下次 2026年10月22日',
      '模型：anthropic/claude-opus，思考等級 high',
      '通知：只在需要你時',
      'Read the dashboard of last night',
    ],
  };
  final english = <String, List<String>>{
    'memory': ['Current memory (u1a2):', 'Proposed memory:', 'Your words:'],
    'calendar': [
      'Proposed event: Quarterly planning',
      'Repeats: Every 2 weeks, on Mon, Thu, 6 times',
      'Reminders: 10, 60 minutes before',
      'Edit scope: this and following occurrences',
    ],
    'schedule': [
      'Where: notes on laptop (a new session each run)',
      'Notifications: only when it needs you',
    ],
  };

  for (final kind in proposalCards.keys) {
    appTest('a $kind proposal reads in Chinese', (tester) async {
      final text = await _cardText(tester, 'zh-TW', proposalSession(kind));
      for (final part in chinese[kind]!) {
        expect(text, contains(part), reason: part);
      }
      expect(text, isNot(contains('When:')));
      expect(text, isNot(contains('Your words')));
    });

    appTest('a $kind proposal reads in English', (tester) async {
      final text = await _cardText(tester, 'en', proposalSession(kind));
      for (final part in english[kind]!) {
        expect(text, contains(part), reason: part);
      }
    });

    appTest('a $kind card without data shows the sentences sent', (
      tester,
    ) async {
      final text = await _cardText(
        tester,
        'zh-TW',
        proposalSession(kind, withData: false),
      );
      expect(text, contains(proposalCards[kind]!.$2));
    });
  }

  for (final (name, proposal) in [
    (
      'an unknown code',
      {'code': 'wallet_change', 'values': <String, Object?>{}},
    ),
    (
      'a value this app does not know',
      {
        'code': 'memory_change',
        'values': {'action': 'replace', 'quote': 'q', 'expires': '2026-11-01'},
      },
    ),
    (
      'a value that is missing',
      {
        'code': 'memory_change',
        'values': {'action': 'replace'},
      },
    ),
  ]) {
    appTest('$name leaves the sentences sent', (tester) async {
      final text = await _cardText(
        tester,
        'zh-TW',
        proposalSession('memory', proposal: proposal),
      );
      expect(text, contains(memoryMessage));
    });
  }
}
