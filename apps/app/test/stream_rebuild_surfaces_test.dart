import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/notifications/notification_check.dart';
import 'package:pirc_app/src/work/environment/environment_ui.dart';
import 'package:pirc_app/src/work/panels/browser_panel.dart';
import 'package:pirc_app/src/work/panels/terminal_panel.dart';
import 'package:pirc_app/src/work/result_reader.dart';
import 'package:pirc_app/src/work/run_result.dart';
import 'package:pirc_app/src/work/session_controller.dart';
import 'package:pirc_app/src/work/work_conversation.dart';

import 'support/harness.dart';
import 'support/session_fixture.dart';
import 'support/work_fixtures.dart';

/// A streaming reply leaves the surfaces that show none of its text as built.
const _report = {
  'id': 'report',
  'version': 1,
  'title': 'API report',
  'type': 'markdown',
  'content': 'Body',
};

Future<(FakeGateway, ProviderContainer)> _open(
  WidgetTester tester, {
  String? runStatus,
}) async {
  final session = FixtureSession('streaming-turn.json');
  if (runStatus != null) {
    (session.snapshot['run']! as Map)['status'] = runStatus;
  }
  (session.snapshot['history']! as List).add({
    'role': 'assistant',
    'content': [
      {'type': 'text', 'text': '```pirc-artifact\n${jsonEncode(_report)}\n```'},
    ],
    'stopReason': 'stop',
    'timestamp': 100,
  });
  final gateway = session.install();
  final container = await pumpApp(
    tester,
    gateway: gateway,
    width: 375,
    height: 900,
    location: '/work?open=s1',
    overrides: [clockProvider.overrideWithValue(() => fixedNow)],
  );
  return (gateway, container);
}

/// Shows [surface] over the conversation, which keeps the session followed.
Future<void> _show(WidgetTester tester, Widget surface) async {
  final navigator = Navigator.of(
    tester.element(find.byType(WorkConversation)),
    rootNavigator: true,
  );
  unawaited(
    navigator.push(
      MaterialPageRoute<void>(builder: (_) => Material(child: surface)),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
}

/// Pushes a few text deltas and counts the builds of [widget] meanwhile.
Future<int> _buildsDuringDeltas(
  WidgetTester tester,
  FakeGateway gateway,
  ProviderContainer container,
  String widget,
) async {
  var builds = 0;
  debugOnRebuildDirtyWidget = (element, _) {
    if (element.widget.runtimeType.toString() == widget) builds++;
  };
  try {
    for (var i = 0; i < 3; i++) {
      gateway.socket('/api/events')!.push({
        'sessionId': 's1',
        'epoch': 2,
        'sequence': 11 + i,
        'type': 'pi_event',
        'timestamp': 10011 + i,
        'data': {
          'type': 'message_update',
          'assistantMessageEvent': {
            'type': 'text_delta',
            'contentIndex': 0,
            'delta': 'probe$i ',
          },
        },
      });
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 16));
    }
  } finally {
    debugOnRebuildDirtyWidget = null;
  }
  // The deltas did arrive.
  expect(
    container
        .read(sessionControllerProvider('s1'))
        .state!
        .messages
        .last
        .content,
    contains('probe2'),
  );
  return builds;
}

void main() {
  for (final (name, widget, surface) in [
    (
      'the terminals panel',
      'TerminalsPanel',
      const TerminalsPanel(sessionId: 's1'),
    ),
    (
      'a terminal',
      'TerminalPage',
      const TerminalPage(sessionId: 's1', terminalId: 't1', title: 'zsh'),
    ),
    ('the browser panel', 'BrowserPanel', const BrowserPanel(sessionId: 's1')),
    (
      'the result reader',
      'ResultReader',
      ResultReader(sessionId: 's1', artifactId: 'report', onClose: () {}),
    ),
    (
      'the answer sheet',
      'NotificationAnswerSheet',
      NotificationAnswerSheet(
        answer: NotificationAnswer(
          sessionId: 's1',
          interactionId: 'i1',
          title: 'Pick one',
          choices: const [],
          checkedAt: fixedNow.millisecondsSinceEpoch,
        ),
      ),
    ),
  ]) {
    appTest('text deltas do not rebuild $name', (tester) async {
      final (gateway, container) = await _open(tester);
      await _show(tester, surface);
      expect(await _buildsDuringDeltas(tester, gateway, container, widget), 0);
    });
  }

  appTest('text deltas do not rebuild the workspace sheet', (tester) async {
    final (gateway, container) = await _open(tester);
    late WidgetRef ref;
    late BuildContext sheetContext;
    await _show(
      tester,
      Consumer(
        builder: (context, r, _) {
          ref = r;
          sheetContext = context;
          return const SizedBox.expand();
        },
      ),
    );
    unawaited(showWorkspaceSheet(sheetContext, ref, 's1'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(
      await _buildsDuringDeltas(tester, gateway, container, '_WorkspaceSheet'),
      0,
    );
  });

  appTest("text deltas do not rebuild a run's result", (tester) async {
    final (gateway, container) = await _open(tester, runStatus: 'succeeded');
    expect(find.byType(WorkRunResult), findsOneWidget);
    expect(
      await _buildsDuringDeltas(tester, gateway, container, 'WorkRunResult'),
      0,
    );
  });
}
