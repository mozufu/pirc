import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/storage.dart';

import 'package:pirc_app/src/preferences.dart';
import 'support/claude_code.dart';
import 'support/harness.dart';

final _field = find.byKey(const Key('composer-field'));
final _chip = find.byKey(const Key('model-button'));
final _notice = find.byKey(const ValueKey('antigravity-notice'));
const _model = {'provider': 'antigravity', 'id': 'default'};

Map<String, Object?> _approval(String id, String title, String message) => {
  'id': id,
  'kind': 'confirm',
  'runnerEpoch': 1,
  'status': 'pending',
  'request': {'title': title, 'message': message},
};

const _ask = 'Read-only mode: allow this action?';
const _lost = 'Start a new Antigravity session?';
const _lostMessage =
    'Antigravity no longer has the transcript of this conversation, so it '
    'cannot continue where it left off. The history in pirc stays, but a new '
    'session will not remember it.';

/// One card of each kind, a turn that failed for want of a sign-in, what a
/// turn used and the adapter's notices.
ClaudeCodeConversation _withEntries() {
  final conversation = ClaudeCodeConversation(model: _model);
  final snapshot = conversation.session.snapshot;
  snapshot['interactions'] = [
    _approval(
      'run',
      _ask,
      'Command (bash, in /srv/notes):\n\ngit push -f\n\n'
          'Reason: Antigravity asks to run a command',
    ),
    _approval(
      'change',
      _ask,
      'File change (write, in /srv/notes):\n\n/srv/notes/a\n\n'
          'Reason: Antigravity asks to change /srv/notes/a',
    ),
    _approval(
      'search',
      _ask,
      'Web search (web_search, in /srv/notes):\n\n{"query":"q"}\n\n'
          'Reason: Antigravity asks to search the web',
    ),
    _approval('lost', _lost, _lostMessage),
  ];
  (snapshot['history']! as List).addAll([
    {
      'role': 'assistant',
      'content': <Object?>[],
      'stopReason': 'error',
      'errorMessage':
          'Antigravity is not signed in on this node, or its sign-in expired. '
          'Sign in in a terminal on the node: pirc-node antigravity login',
      'timestamp': 1100,
    },
    {
      'role': 'custom',
      'customType': 'antigravity.usage',
      'display': true,
      'content': 'Antigravity: 12500 input tokens.',
      'details': {
        'inputTokens': 12500,
        'outputTokens': 1200,
        'cacheReadTokens': 11000,
        'cacheWriteTokens': 0,
        'thoughtTokens': 0,
      },
      'timestamp': 1200,
    },
  ]);
  snapshot['notifications'] = [
    {
      'id': 'ended',
      'method': 'notify',
      'notifyType': 'warning',
      'message':
          'pirc ended a command Antigravity left running: it keeps none '
          'between messages.',
      'receivedAt': 1300,
    },
    {
      'id': 'refused',
      'method': 'notify',
      'notifyType': 'warning',
      'message':
          "pirc refused Antigravity's schedule: Antigravity conversations do "
          'not offer it.',
      'receivedAt': 1400,
    },
  ];
  return conversation;
}

void main() {
  appTest('the chip names Antigravity alone and opens nothing, and the '
      'conversation says once where it runs', (tester) async {
    final conversation = ClaudeCodeConversation(model: _model);
    await pumpApp(
      tester,
      gateway: conversation.gateway,
      width: 1300,
      location: '/work?open=s2',
      reduceMotion: true,
    );
    expect(_notice, findsOneWidget);
    expect(
      find.text(
        'This conversation runs your own Antigravity CLI on laptop. Some pirc '
        'tools are not available in it.',
      ),
      findsOneWidget,
    );
    await tester.tap(_field);
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: _chip, matching: find.text('Antigravity')),
      findsOneWidget,
    );
    expect(tester.widget<TextButton>(_chip).onPressed, isNull);
    expect(find.textContaining('Thinking'), findsNothing);
    expect(find.textContaining('Not connected'), findsNothing);
    ProviderScope.containerOf(
      tester.element(find.byType(MaterialApp)),
    ).read(approvalShieldProvider.notifier).select(ApprovalShield.always);
    await tester.pump();
    await tester.tap(find.byTooltip('Approval mode'));
    await tester.pumpAndSettle();
    expect(find.text('Ask'), findsOneWidget);
    expect(find.text('Full access'), findsOneWidget);
    expect(find.text('Auto'), findsNothing);
  });

  appTest('a message sent while it runs is queued', (tester) async {
    final conversation = ClaudeCodeConversation(running: true, model: _model);
    await pumpApp(
      tester,
      gateway: conversation.gateway,
      width: 375,
      location: '/work?open=s2',
      reduceMotion: true,
    );
    await tester.tap(_field);
    await tester.pump();
    await tester.enterText(_field, 'Then check B');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('when-toggle')), findsNothing);
    await tester.tap(find.byKey(const Key('send-button')));
    await tester.pumpAndSettle();
    expect(conversation.payloads.single, {
      'type': 'follow_up',
      'message': 'Then check B',
    });
  });

  appTest('the panels are Files, Git, Terminal and Checkpoints', (
    tester,
  ) async {
    await pumpApp(
      tester,
      gateway: ClaudeCodeConversation(model: _model).gateway,
      width: 1300,
      location: '/work?open=s2&side=panel:tasks',
      reduceMotion: true,
    );
    Finder tab(String label) => find.descendant(
      of: find.byKey(const ValueKey('panels')),
      matching: find.text(label),
    );
    for (final label in ['Files', 'Git', 'Terminal', 'Checkpoints']) {
      expect(tab(label), findsOneWidget, reason: label);
    }
    for (final label in ['Tasks', 'Browser', 'Context', 'More']) {
      expect(tab(label), findsNothing, reason: label);
    }
  });

  for (final (language, width, texts) in [
    (
      'en',
      1300.0,
      [
        'Antigravity asks to change /srv/notes/a',
        'Web search (web_search, in /srv/notes)',
        _lostMessage,
        'Antigravity: 12,500 input tokens (11,000 from its cache), 1,200 '
            'output tokens.',
        'Sign in in a terminal on the node: pirc-node antigravity login',
        'pirc ended a command Antigravity left running',
        'pirc refused Antigravity’s schedule: Antigravity conversations do '
            'not offer it.',
      ],
    ),
    (
      'zh-TW',
      375.0,
      [
        '要開始新的 Antigravity 工作階段嗎？',
        'Antigravity 要求執行指令',
        'Antigravity 要求修改 /srv/notes/a',
        '搜尋網路（web_search，位於 /srv/notes）',
        'Antigravity 要求搜尋網路',
        'Antigravity：輸入 12,500 個 token（其中 11,000 個來自快取），輸出 1,200 個 '
            'token。',
        '請在該主機的終端機登入：pirc-node antigravity login',
        'pirc 結束了 Antigravity 留下的執行中指令',
        'pirc 拒絕了 Antigravity 的 schedule：Antigravity 對話不提供這個工具。',
      ],
    ),
  ]) {
    appTest('cards, the usage line and the notices are in the app\'s words '
        'in $language', (tester) async {
      await pumpApp(
        tester,
        gateway: _withEntries().gateway,
        width: width,
        height: 3000,
        location: '/work?open=s2',
        reduceMotion: true,
        saved: Saved(
          prefs: {
            PrefKeys.gatewayUrl: 'https://gateway.test/',
            PrefKeys.language: language,
          },
        ),
      );
      for (final text in texts) {
        expect(find.textContaining(text), findsOneWidget, reason: text);
      }
      // No card names a mode this conversation does not have.
      expect(find.textContaining('Read-only mode'), findsNothing);
      expect(find.textContaining('唯讀模式'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }
}
