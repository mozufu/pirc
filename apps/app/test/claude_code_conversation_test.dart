import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_app/src/connection/storage.dart';

import 'support/claude_code.dart';
import 'support/harness.dart';

final _field = find.byKey(const Key('composer-field'));
final _chip = find.byKey(const Key('model-button'));
final _notice = find.byKey(const ValueKey('claude-code-notice'));
final _toggle = find.byKey(const ValueKey('when-toggle'));
const _noticeText =
    'This conversation runs your own Claude Code on laptop. Some pirc tools '
    'are not available in it.';

Future<ClaudeCodeConversation> _open(
  WidgetTester tester,
  ClaudeCodeConversation conversation, {
  double width = 1300,
  String location = '/work?open=s2',
  Saved? saved,
}) async {
  await pumpApp(
    tester,
    gateway: conversation.gateway,
    width: width,
    location: location,
    saved: saved,
    reduceMotion: true,
  );
  return conversation;
}

Future<void> _type(WidgetTester tester, String text) async {
  await tester.tap(_field);
  await tester.pump();
  await tester.enterText(_field, text);
  await tester.pumpAndSettle();
}

Future<void> _send(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('send-button')));
  await tester.pumpAndSettle();
}

Finder _tab(String label) => find.descendant(
  of: find.byKey(const ValueKey('panels')),
  matching: find.text(label),
);

Map<String, Object?> _approval(String id, String title, String message) => {
  'id': id,
  'kind': 'confirm',
  'runnerEpoch': 1,
  'status': 'pending',
  'request': {'title': title, 'message': message},
};

const _ask = 'Read-only mode: allow this action?';
const _dangerous = 'Auto mode: allow a potentially dangerous action?';
const _lost = 'Start a new Claude Code session?';
const _lostMessage =
    'Claude Code no longer has the transcript of this conversation, so it '
    'cannot continue where it left off. The history in pirc stays, but a new '
    'session will not remember it.';

/// One card of each kind, a turn that failed at the limit, what a turn used
/// and the notice about a key.
ClaudeCodeConversation _withEntries() {
  final conversation = ClaudeCodeConversation();
  final snapshot = conversation.session.snapshot;
  snapshot['interactions'] = [
    _approval(
      'read',
      _ask,
      'File read (read, in /srv/notes):\n\n/etc/hosts\n\n'
          'Reason: Claude Code asks to read /etc/hosts',
    ),
    _approval(
      'run',
      _dangerous,
      'Command (bash, in /srv/notes):\n\ngit push -f\n\n'
          'Reason: Claude Code asks to run a command',
    ),
    _approval('lost', _lost, _lostMessage),
  ];
  (snapshot['history']! as List).addAll([
    {
      'role': 'assistant',
      'content': <Object?>[],
      'stopReason': 'error',
      'errorMessage':
          'Claude Code is not signed in on this node, or its sign-in expired. '
          'Open a terminal on the node and sign in there. (401)',
      'timestamp': 1100,
    },
    {
      'role': 'custom',
      'customType': 'claude-code.usage',
      'display': true,
      'content': 'Claude Code: 12500 input tokens.',
      'details': {
        'inputTokens': 500,
        'outputTokens': 1200,
        'cacheReadTokens': 11000,
        'cacheWriteTokens': 1000,
        'estimatedCostUsd': 0.0421,
      },
      'timestamp': 1200,
    },
  ]);
  snapshot['notifications'] = [
    {
      'id': 'key',
      'method': 'notify',
      'notifyType': 'warning',
      'message':
          'This run uses an API key (ANTHROPIC_API_KEY), and is billed to it '
          'rather than to a Claude subscription.',
      'receivedAt': 1300,
    },
    {
      'id': 'limit',
      'method': 'notify',
      'notifyType': 'warning',
      'message': "Claude Code's usage limit is reached.",
      'receivedAt': 1400,
    },
    {
      'id': 'other',
      'method': 'notify',
      'notifyType': 'error',
      'message': 'Claude Code stopped: error_max_turns',
      'receivedAt': 1500,
    },
  ];
  return conversation;
}

void main() {
  appTest('the chip names Claude Code alone and opens nothing, and the '
      'conversation says once where it runs', (tester) async {
    final conversation = await _open(tester, ClaudeCodeConversation());
    expect(_notice, findsOneWidget);
    expect(find.text(_noticeText), findsOneWidget);
    await tester.tap(_field);
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: _chip, matching: find.text('Claude Code')),
      findsOneWidget,
    );
    expect(tester.widget<TextButton>(_chip).onPressed, isNull);
    // No thinking level, and never a gone model.
    expect(find.textContaining('Thinking'), findsNothing);
    expect(find.textContaining('Unavailable'), findsNothing);
    expect(find.textContaining('Not connected'), findsNothing);
    expect(conversation.payloads, isEmpty);
  });

  appTest('a pirc conversation has no notice and keeps its controls', (
    tester,
  ) async {
    await _open(
      tester,
      ClaudeCodeConversation(
        running: true,
        model: const {'provider': 'anthropic', 'id': 'opus'},
      ),
    );
    expect(_notice, findsNothing);
    ProviderScope.containerOf(
      tester.element(find.byType(MaterialApp)),
    ).read(approvalShieldProvider.notifier).select(ApprovalShield.always);
    await tester.pump();
    await _type(tester, 'Hi');
    expect(tester.widget<TextButton>(_chip).onPressed, isNotNull);
    // Steer or Queue is offered on the Send button.
    await tester.tap(find.byTooltip('Send'), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    expect(find.text('Steer'), findsOneWidget);
    expect(find.text('Queue'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Approval mode'));
    await tester.pumpAndSettle();
    expect(find.text('Auto'), findsOneWidget);
    expect(find.text('Read only'), findsOneWidget);
    expect(find.text('Ask'), findsNothing);
  });

  appTest('approval offers Ask and Full access only', (tester) async {
    final conversation = await _open(tester, ClaudeCodeConversation());
    ProviderScope.containerOf(
      tester.element(find.byType(MaterialApp)),
    ).read(approvalShieldProvider.notifier).select(ApprovalShield.always);
    await tester.pump();
    await tester.tap(_field);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Approval mode'));
    await tester.pumpAndSettle();
    expect(find.text('Ask'), findsOneWidget);
    expect(find.text('Full access'), findsOneWidget);
    expect(find.text('Auto'), findsNothing);
    expect(find.text('Read only'), findsNothing);
    await tester.tap(find.text('Full access'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Allow full access'));
    await tester.pumpAndSettle();
    expect(conversation.payloads.last, {
      'type': 'set_approval_mode',
      'mode': 'full-access',
    });
  });

  for (final width in [1300.0, 375.0]) {
    appTest('a message sent while it runs is queued, with no steer choice '
        'at $width', (tester) async {
      final conversation = await _open(
        tester,
        ClaudeCodeConversation(running: true),
        width: width,
      );
      await _type(tester, 'Then check B');
      expect(_toggle, findsNothing);
      expect(find.text('Steer'), findsNothing);
      await tester.longPress(find.byKey(const Key('send-button')));
      await tester.pumpAndSettle();
      expect(find.text('Steer'), findsNothing);
      expect(find.text('Queue'), findsNothing);
      // The long press shows the tooltip and sends nothing by itself.
      expect(conversation.payloads, isEmpty);
      await _send(tester);
      expect(conversation.payloads.single, {
        'type': 'follow_up',
        'message': 'Then check B',
      });
    });
  }

  appTest('the panels are Files, Git, Terminal and Checkpoints', (
    tester,
  ) async {
    await _open(
      tester,
      ClaudeCodeConversation(),
      location: '/work?open=s2&side=panel:files',
    );
    for (final label in ['Files', 'Git', 'Terminal', 'Checkpoints']) {
      expect(_tab(label), findsOneWidget, reason: label);
    }
    for (final label in ['Tasks', 'Browser', 'Context', 'More']) {
      expect(_tab(label), findsNothing, reason: label);
    }
  });

  appTest('a link to a hidden panel opens Files', (tester) async {
    final conversation = await _open(
      tester,
      ClaudeCodeConversation(),
      location: '/work?open=s2&side=panel:tasks',
    );
    expect(_tab('Tasks'), findsNothing);
    expect(_tab('Files'), findsOneWidget);
    expect(
      conversation.gateway.requests.where((r) => r.path.contains('/files')),
      isNotEmpty,
    );
  });

  appTest('the notice and approval read in Traditional Chinese', (
    tester,
  ) async {
    await _open(
      tester,
      ClaudeCodeConversation(),
      width: 375,
      saved: Saved(
        prefs: {
          PrefKeys.gatewayUrl: 'https://gateway.test/',
          PrefKeys.language: 'zh-TW',
        },
      ),
    );
    expect(
      find.text('這個對話在 laptop 上執行你自己的 Claude Code，部分 pirc 工具無法使用。'),
      findsOneWidget,
    );
    ProviderScope.containerOf(
      tester.element(find.byType(MaterialApp)),
    ).read(approvalShieldProvider.notifier).select(ApprovalShield.always);
    await tester.pump();
    await tester.tap(_field);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('核准模式'));
    await tester.pumpAndSettle();
    expect(find.text('詢問'), findsOneWidget);
    expect(find.text('完全存取'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  appTest('cards, the usage line and the notices are in plain words', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1300, 2400);
    await pumpApp(
      tester,
      gateway: _withEntries().gateway,
      width: 1300,
      height: 2400,
      location: '/work?open=s2',
      reduceMotion: true,
    );
    // Neither card names a mode this conversation does not have.
    expect(find.text('Allow this action?'), findsOneWidget);
    expect(find.text('Allow a potentially dangerous action?'), findsOneWidget);
    expect(find.textContaining('Read-only mode'), findsNothing);
    expect(find.textContaining('Auto mode'), findsNothing);
    expect(
      find.textContaining('File read (read, in /srv/notes)'),
      findsOneWidget,
    );
    expect(find.text(_lost), findsOneWidget);
    expect(find.text(_lostMessage), findsOneWidget);
    expect(
      find.text(
        'Claude Code: 12,500 input tokens (11,000 from its cache), 1,200 '
        r'output tokens. Its own estimate of the cost so far: $0.0421, not a '
        'bill.',
      ),
      findsOneWidget,
    );
    expect(
      find.text(
        'This run uses an API key (ANTHROPIC_API_KEY), and is billed to it '
        'rather than to a Claude subscription.',
      ),
      findsOneWidget,
    );
  });

  appTest('cards, the usage line and the notices read in Traditional '
      'Chinese', (tester) async {
    await pumpApp(
      tester,
      gateway: _withEntries().gateway,
      width: 375,
      height: 3000,
      location: '/work?open=s2',
      reduceMotion: true,
      saved: Saved(
        prefs: {
          PrefKeys.gatewayUrl: 'https://gateway.test/',
          PrefKeys.language: 'zh-TW',
        },
      ),
    );
    for (final text in [
      '要允許這個動作嗎？',
      '要允許這個可能有風險的動作嗎？',
      '要開始新的 Claude Code 工作階段嗎？',
      'Claude Code 要求讀取 /etc/hosts',
      'Claude Code 要求執行指令',
      '讀取檔案（read，位於 /srv/notes）',
      'Claude Code：輸入 12,500 個 token（其中 11,000 個來自快取），輸出 1,200 個 '
          r'token。它自己估算目前的費用是 $0.0421，這不是帳單。',
      '這次執行使用 API 金鑰（ANTHROPIC_API_KEY）',
      '已達到 Claude Code 的用量上限。',
      // What the program said follows the fixed sentence.
      '請在該主機開啟終端機並在那裡登入。 (401)',
      // A text with no fixed form stays as sent.
      'Claude Code stopped: error_max_turns',
    ]) {
      expect(find.textContaining(text), findsOneWidget, reason: text);
    }
    expect(tester.takeException(), isNull);
  });
}
