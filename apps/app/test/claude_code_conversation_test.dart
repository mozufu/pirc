import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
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
    await _type(tester, 'Hi');
    expect(tester.widget<TextButton>(_chip).onPressed, isNotNull);
    expect(_toggle, findsOneWidget);
    await tester.tap(find.byTooltip('Approval mode'));
    await tester.pumpAndSettle();
    expect(find.text('Auto'), findsOneWidget);
    expect(find.text('Read only'), findsOneWidget);
    expect(find.text('Ask'), findsNothing);
  });

  appTest('approval offers Ask and Full access only', (tester) async {
    final conversation = await _open(tester, ClaudeCodeConversation());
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
    await tester.tap(_field);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('核准模式'));
    await tester.pumpAndSettle();
    expect(find.text('詢問'), findsOneWidget);
    expect(find.text('完全存取'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
