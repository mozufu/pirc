import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/work/composer/composer.dart';
import 'package:pirc_app/src/work/composer/dock.dart';
import 'package:pirc_app/src/work/questions.dart';
import 'package:pirc_app/src/work/session_controller.dart';
import 'package:pirc_app/src/work/work_conversation.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/harness.dart';
import 'support/session_fixture.dart';
import 'support/work_fixtures.dart';

const _sessionId = 's1';

Future<(FixtureSession, FakeGateway, ProviderContainer)> _open(
  WidgetTester tester,
) async {
  final session = FixtureSession('streaming-turn.json');
  final gateway = session.install();
  final container = await pumpApp(
    tester,
    gateway: gateway,
    width: 375,
    height: 900,
    location: '/work?open=$_sessionId',
    overrides: [clockProvider.overrideWithValue(() => fixedNow)],
  );
  return (session, gateway, container);
}

FakeEventSocket _events(FakeGateway gateway) => gateway.socket('/api/events')!;

Future<void> _pumpEvent(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 16));
}

Map<String, Object?> _delta(int sequence, String text) => {
  'sessionId': _sessionId,
  'epoch': 2,
  'sequence': sequence,
  'type': 'pi_event',
  'timestamp': 10000 + sequence,
  'data': {
    'type': 'message_update',
    'assistantMessageEvent': {
      'type': 'text_delta',
      'contentIndex': 0,
      'delta': text,
    },
  },
};

Map<String, Object?> _piEvent(int sequence, Map<String, Object?> data) => {
  'sessionId': _sessionId,
  'epoch': 2,
  'sequence': sequence,
  'type': 'pi_event',
  'timestamp': 10000 + sequence,
  'data': data,
};

Future<Map<String, int>> _buildsDuring(
  WidgetTester tester,
  Future<void> Function() action,
) async {
  final counts = <String, int>{};
  debugOnRebuildDirtyWidget = (element, _) {
    final name = element.widget.runtimeType.toString();
    counts[name] = (counts[name] ?? 0) + 1;
  };
  try {
    await action();
  } finally {
    debugOnRebuildDirtyWidget = null;
  }
  return counts;
}

void main() {
  appTest('deltas that arrive within a frame change the timeline once', (
    tester,
  ) async {
    final (_, gateway, container) = await _open(tester);
    var changes = 0;
    final watch = container.listen(sessionControllerProvider(_sessionId), (
      before,
      after,
    ) {
      if (!identical(before?.state, after.state)) changes++;
    });
    addTearDown(watch.close);
    for (var i = 0; i < 40; i++) {
      _events(gateway).push(_delta(11 + i, 'token$i '));
    }
    await _pumpEvent(tester);
    expect(changes, 1);
    final last = watch.read().state!.messages.last;
    expect(
      last.content,
      endsWith([for (var i = 0; i < 40; i++) 'token$i '].join()),
    );
  });

  appTest('held text is applied before the event that follows it', (
    tester,
  ) async {
    final (_, gateway, container) = await _open(tester);
    _events(gateway)
      ..push(_delta(11, 'first '))
      ..push(
        _piEvent(12, {
          'type': 'message_end',
          'message': {
            'role': 'assistant',
            'content': [
              {'type': 'text', 'text': 'The whole answer.'},
            ],
            'timestamp': 10012,
          },
        }),
      );
    await _pumpEvent(tester);
    final messages = container
        .read(sessionControllerProvider(_sessionId))
        .state!
        .messages;
    // Applied the other way round, the text would start a new partial.
    expect(messages.last.content, 'The whole answer.');
    expect(messages.last.isPartial, isFalse);
  });

  appTest('streaming deltas rebuild only the timeline and its streaming row', (
    tester,
  ) async {
    final (_, gateway, _) = await _open(tester);
    const deltaCount = 12;
    final counts = await _buildsDuring(tester, () async {
      for (var i = 0; i < deltaCount; i++) {
        _events(gateway).push(_delta(11 + i, 'token$i '));
        await tester.pump(const Duration(milliseconds: 16));
      }
    });
    expect(
      counts['ConversationScreen'] ?? 0,
      0,
      reason:
          'streaming message deltas must not rebuild the conversation shell',
    );
    expect(
      counts['PircTopBar'] ?? 0,
      0,
      reason: 'the top bar must stay steady while only message text changes',
    );
    expect(
      counts['SessionComposer'] ?? 0,
      0,
      reason: 'the composer must stay steady while only message text changes',
    );
    expect(counts['ComposerDock'] ?? 0, 0);
    expect(
      counts['_ConversationTimeline'] ?? 0,
      deltaCount,
      reason: 'only the timeline body follows message text',
    );
    expect(counts['WorkTimeline'] ?? 0, deltaCount);
    for (final name in ['_TimelineRow', '_EntryMotion', 'MessageSearchRow']) {
      expect(
        counts[name] ?? 0,
        deltaCount,
        reason: '$name must rebuild only for the changed tail row',
      );
    }
    expect(counts['AssistantMessage'] ?? 0, deltaCount);
    expect(
      counts['QuestionCard'] ?? 0,
      0,
      reason: 'the footer row must not rebuild for message-only deltas',
    );
    expect(counts['_QuestionList'] ?? 0, 0);
    expect(find.textContaining('token11', findRichText: true), findsWidgets);
    expect(find.byType(WorkConversation), findsOneWidget);
    expect(find.byType(PircTopBar), findsOneWidget);
  });

  appTest('streaming deltas leave composer props, status and controls fresh', (
    tester,
  ) async {
    final (session, gateway, container) = await _open(tester);
    container
        .read(approvalShieldProvider.notifier)
        .select(ApprovalShield.always);
    await tester.tap(find.byKey(const Key('composer-field')));
    await tester.pump();
    for (var i = 0; i < 5; i++) {
      _events(gateway).push(_delta(11 + i, 'probe$i '));
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(find.textContaining('probe4', findRichText: true), findsWidgets);
    expect(find.text('Fix the parser'), findsOneWidget);

    var composer = tester.widget<SessionComposer>(find.byType(SessionComposer));
    expect(composer.view.state!.run?.status, 'running');
    expect(composer.view.control, ControlState.mine);
    expect(composer.view.state!.queue.map((item) => item.content), ['faster']);
    expect(
      tester.widget<IconButton>(find.byKey(const Key('stop-button'))).onPressed,
      isNotNull,
    );
    var approval = tester.widget<ApprovalModeButton>(
      find.byType(ApprovalModeButton),
    );
    expect(approval.enabled, isTrue);

    _events(gateway).push(
      _piEvent(30, const {
        'type': 'queue_update',
        'steering': ['later'],
        'followUp': <Object?>[],
      }),
    );
    await _pumpEvent(tester);
    expect(
      tester
          .widget<ComposerDock>(find.byType(ComposerDock))
          .state
          .queue
          .map((item) => item.content),
      ['later'],
    );
    composer = tester.widget<SessionComposer>(find.byType(SessionComposer));
    expect(composer.view.state!.queue.map((item) => item.content), ['later']);

    _events(gateway).push(
      _piEvent(31, const {
        'type': 'approval_mode_changed',
        'mode': 'full-access',
      }),
    );
    await _pumpEvent(tester);
    approval = tester.widget<ApprovalModeButton>(
      find.byType(ApprovalModeButton),
    );
    expect(approval.mode, 'full-access');
    expect(approval.enabled, isTrue);

    session.snapshot['run'] = {
      'id': 'run1',
      'sessionId': _sessionId,
      'status': 'stopping',
      'startedAt': 8500,
      'endedAt': null,
      'failureReason': null,
    };
    await container
        .read(sessionControllerProvider(_sessionId).notifier)
        .reload();
    await _pumpEvent(tester);
    composer = tester.widget<SessionComposer>(find.byType(SessionComposer));
    expect(composer.view.state!.run?.status, 'stopping');
    expect(
      tester.widget<IconButton>(find.byKey(const Key('stop-button'))).onPressed,
      isNull,
    );
    expect(
      tester
          .widget<ApprovalModeButton>(find.byType(ApprovalModeButton))
          .enabled,
      isFalse,
    );

    session.snapshot['run'] = {
      'id': 'run1',
      'sessionId': _sessionId,
      'status': 'running',
      'startedAt': 8500,
      'endedAt': null,
      'failureReason': null,
    };
    await container
        .read(sessionControllerProvider(_sessionId).notifier)
        .reload();
    await _pumpEvent(tester);
    expect(
      tester.widget<IconButton>(find.byKey(const Key('stop-button'))).onPressed,
      isNotNull,
    );
    expect(
      tester
          .widget<ApprovalModeButton>(find.byType(ApprovalModeButton))
          .enabled,
      isTrue,
    );

    _events(gateway).push({
      'sessionId': _sessionId,
      'epoch': 2,
      'sequence': 40,
      'type': 'control_changed',
      'timestamp': 10040,
      'data': {
        'clientId': 'other-phone',
        'holder': {'name': 'Pixel 9', 'kind': 'device', 'lastActionAt': 1700},
      },
    });
    await _pumpEvent(tester);
    expect(find.text('Continued on Pixel 9'), findsOneWidget);
    composer = tester.widget<SessionComposer>(find.byType(SessionComposer));
    expect(composer.view.control, ControlState.other);
    approval = tester.widget<ApprovalModeButton>(
      find.byType(ApprovalModeButton),
    );
    expect(approval.enabled, isFalse);

    _events(gateway).push(_delta(41, 'afterControl '));
    await tester.pump(const Duration(milliseconds: 16));
    expect(find.text('Continued on Pixel 9'), findsOneWidget);
    composer = tester.widget<SessionComposer>(find.byType(SessionComposer));
    expect(composer.view.control, ControlState.other);
    expect(
      find.textContaining('afterControl', findRichText: true),
      findsWidgets,
    );
  });
}
