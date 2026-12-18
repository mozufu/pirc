import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/l10n/app_localizations.dart';
import 'package:pirc_app/src/chat/thread_view.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/render_bridge.dart';
import 'package:pirc_app/src/work/composer/composer.dart';

import 'support/chat_fixtures.dart';
import 'support/harness.dart';
import 'support/session_fixture.dart';
import 'support/work_fixtures.dart';

const _binding = {
  'version': 1,
  'membership': {'revision': 3, 'legacyWorkspaceId': 'm3air:notes'},
  'execution': {
    'generation': 7,
    'workspaceId': 'm3air:notes',
    'nodeId': null,
    'modeId': 'default',
  },
};

const _models = [
  {
    'provider': 'anthropic',
    'id': 'opus',
    'name': 'Opus',
    'reasoning': true,
    'thinkingLevels': ['low', 'medium', 'high', 'max'],
  },
];

Future<void> _openWork(WidgetTester tester) async {
  final session = FixtureSession('joined-mid-stream.json');
  final sessionJson = session.snapshot['session']! as Map;
  sessionJson['binding'] = _binding;
  session.snapshot['agent'] = {
    'model': {'provider': 'anthropic', 'id': 'opus'},
    'thinkingLevel': 'medium',
  };
  final gateway = session.install();
  gateway.json['GET /api/models'] = (_) => {'models': _models};
  gateway.json['GET /api/workspaces'] = (_) => {
    'workspaces': [
      {
        'id': 'm3air:notes',
        'hostId': 'h',
        'displayName': 'Notes',
        'mode': 'default',
        'kind': 'directory',
      },
    ],
  };
  gateway.json['GET /api/modes'] = (_) => {
    'modes': [
      {'id': 'default', 'label': 'Coding', 'project_config': false},
    ],
  };
  gateway.json['GET /api/nodes'] = (_) => {
    'nodes': [
      {'id': 'h', 'workspaces': <Object?>[]},
    ],
  };
  gateway.json['GET /api/pots'] = (_) => {'pots': <Object?>[]};
  gateway.json['GET /api/pot-works'] = (_) => {'works': <Object?>[]};
  gateway.json['GET /api/model-approvals'] = (_) => {'approvals': <Object?>[]};
  gateway.json['GET /api/effect-approvals'] = (_) => {
    'effectApprovals': <Object?>[],
  };
  await pumpApp(
    tester,
    gateway: gateway,
    width: 375,
    height: 812,
    location: '/work?open=s2',
    overrides: [clockProvider.overrideWithValue(() => fixedNow)],
  );
}

Future<Map<String, int>> _countBuilds(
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

Widget _threadApp(Widget child) => MaterialApp(
  theme: appTheme(Brightness.light),
  locale: const Locale('zh'),
  supportedLocales: AppLocalizations.supportedLocales,
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  home: Scaffold(body: child),
);

void main() {
  appTest('typing in the work composer does not rebuild the composer', (
    tester,
  ) async {
    await _openWork(tester);
    final field = find.byKey(const Key('composer-field'));
    await tester.tap(field);
    await tester.pump();
    expect(find.byType(SessionComposer), findsOneWidget);

    final counts = await _countBuilds(tester, () async {
      for (final text in ['H', 'He', 'Hel', 'Hell', 'Hello']) {
        await tester.enterText(field, text);
        await tester.pump();
      }
    });
    expect(
      counts['SessionComposer'] ?? 0,
      0,
      reason: 'draft changes only update the send button and the field',
    );
    expect(counts['ComposerDock'] ?? 0, 0);
    expect(tester.widget<TextField>(field).controller!.text, 'Hello');
    expect(find.byTooltip('Send'), findsOneWidget);
  });

  appTest(
    'typing in a thread composer only rebuilds when send availability changes',
    (tester) async {
      final fixture = ConversationFixture();
      final gateway = fixture.install();
      await pumpApp(
        tester,
        gateway: gateway,
        width: 375,
        height: 812,
        location: '/chat?open=pot:p-butler',
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
      );
      final field = find.byKey(const ValueKey('thread-composer-field'));
      await tester.tap(field);
      await tester.pump();
      final counts = await _countBuilds(tester, () async {
        for (final text in ['H', 'He', 'Hel', 'Hell', 'Hello']) {
          await tester.enterText(field, text);
          await tester.pump();
        }
      });
      expect(counts['ThreadComposer'] ?? 0, lessThanOrEqualTo(1));
      expect(tester.widget<TextField>(field).controller!.text, 'Hello');
    },
  );
  testWidgets('a normal thread send still clears the field', (tester) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _threadApp(
        ThreadComposer(
          hint: 'Message',
          onSend: (_) async => true,
          controller: controller,
        ),
      ),
    );
    final field = find.byKey(const ValueKey('thread-composer-field'));
    await tester.enterText(field, 'Hello');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('thread-send')));
    await tester.pump();
    await tester.pump();
    expect(controller.text, isEmpty);
  });

  testWidgets('a delayed thread send keeps a new Chinese draft', (
    tester,
  ) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    final request = Completer<bool>();
    final sent = <String>[];
    await tester.pumpWidget(
      _threadApp(
        ThreadComposer(
          hint: 'Message',
          onSend: (body) {
            sent.add(body);
            return request.future;
          },
          controller: controller,
        ),
      ),
    );
    final field = find.byKey(const ValueKey('thread-composer-field'));
    await tester.tap(field);
    await tester.pump();
    await tester.enterText(field, 'First message');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('thread-send')));
    await tester.pump();
    expect(sent, ['First message']);

    // The next text is still being composed by a Chinese input method when
    // the previous send's receipt arrives.
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: 'ni',
        selection: TextSelection.collapsed(offset: 2),
        composing: TextRange(start: 0, end: 2),
      ),
    );
    await tester.pump();
    expect(controller.text, 'ni');
    expect(controller.value.composing, const TextRange(start: 0, end: 2));

    request.complete(true);
    await tester.pump();
    await tester.pump();
    expect(controller.text, 'ni');
    expect(controller.value.composing, const TextRange(start: 0, end: 2));
  });

  testWidgets(
    'a delayed thread send keeps a draft edited back to the same text',
    (tester) async {
      final controller = TextEditingController();
      addTearDown(controller.dispose);
      final request = Completer<bool>();
      await tester.pumpWidget(
        _threadApp(
          ThreadComposer(
            hint: 'Message',
            onSend: (_) => request.future,
            controller: controller,
          ),
        ),
      );
      final field = find.byKey(const ValueKey('thread-composer-field'));
      await tester.enterText(field, 'Draft');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('thread-send')));
      await tester.pump();
      await tester.enterText(field, 'Draft next');
      await tester.pump();
      await tester.enterText(field, 'Draft');
      await tester.pump();
      request.complete(true);
      await tester.pump();
      await tester.pump();
      expect(controller.text, 'Draft');
    },
  );
}
