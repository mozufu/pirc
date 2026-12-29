import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/app.dart' show PairingSuccessFeedback;
import 'package:pirc_app/src/back_resolver.dart';
import 'package:pirc_app/src/chat/chat_list_screen.dart';
import 'package:pirc_app/src/chat/group_conversation_screen.dart';
import 'package:pirc_app/src/connection/connection.dart';
import 'package:pirc_app/src/connection/connection_screens.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/router.dart';
import 'package:pirc_app/src/tab_screen.dart';
import 'package:pirc_app/src/work/work_conversation.dart';
import 'package:pirc_app/src/work/work_list_screen.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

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

FakeGateway _workGateway() {
  final fixture = FixtureSession('joined-mid-stream.json');
  final session = fixture.snapshot['session']! as Map<String, Object?>;
  session['name'] = 'IME work';
  session['binding'] = _binding;
  fixture.snapshot['agent'] = {
    'model': {'provider': 'anthropic', 'id': 'opus'},
    'thinkingLevel': 'medium',
  };
  final gateway = fixture.install();
  gateway.json['GET /api/models'] = (_) => {
    'models': [
      {
        'provider': 'anthropic',
        'id': 'opus',
        'name': 'Opus',
        'reasoning': true,
        'thinkingLevels': ['low', 'medium', 'high', 'max'],
      },
    ],
  };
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
  return gateway;
}

/// Counts rebuilds by widget type while [action] runs.
Future<Map<Type, int>> _rebuildsDuring(
  WidgetTester tester,
  Future<void> Function() action,
) async {
  final counts = <Type, int>{};
  debugOnRebuildDirtyWidget = (element, _) {
    final type = element.widget.runtimeType;
    counts.update(type, (value) => value + 1, ifAbsent: () => 1);
  };
  try {
    await action();
  } finally {
    debugOnRebuildDirtyWidget = null;
  }
  return counts;
}

Future<void> _expectNoImeRebuilds(
  WidgetTester tester, {
  required Type list,
  required Type content,
}) async {
  const shellTypes = <Type>[
    TabScreen,
    AdaptiveScaffold,
    ConnectionFrame,
    PairingSuccessFeedback,
  ];
  final tracked = <Type>{...shellTypes, list, content};
  addTearDown(tester.view.resetViewInsets);

  Future<Map<Type, int>> inset(double height) async {
    tester.view.viewInsets = FakeViewPadding(bottom: height);
    final counts = await _rebuildsDuring(tester, () => tester.pump());
    return {
      for (final entry in counts.entries)
        if (tracked.contains(entry.key)) entry.key: entry.value,
    };
  }

  // Opening the IME may update the back eligibility once at the boundary;
  // further inset steps while open must not rebuild the shell or its page.
  final opened = await inset(100);
  expect(opened[TabScreen], isNull);
  expect(opened[AdaptiveScaffold], 1);
  expect(opened[ConnectionFrame], isNull);
  expect(opened[PairingSuccessFeedback], isNull);
  expect(opened[list], 1);
  expect(opened[content], 1);

  for (final height in [200.0, 300.0]) {
    final counts = await inset(height);
    expect(counts, isEmpty, reason: 'inset rise to $height');
  }

  // Closing the IME is another single boundary update, not one per pixel.
  for (final height in [200.0, 100.0]) {
    final counts = await inset(height);
    expect(counts, isEmpty, reason: 'inset reverse to $height');
  }
  final closed = await inset(0);
  expect(closed[TabScreen], isNull);
  expect(closed[AdaptiveScaffold], 1);
  expect(closed[ConnectionFrame], isNull);
  expect(closed[PairingSuccessFeedback], isNull);
  expect(closed[list], 1);
  expect(closed[content], 1);
}

class _HoldCapabilitiesGateway extends FakeGateway {
  Completer<ApiResponse>? nextCapabilities;

  @override
  Future<ApiResponse> answer(ApiRequest request) async {
    if (request.method == 'GET' &&
        request.path == '/api/capabilities' &&
        nextCapabilities != null) {
      requests.add(request);
      final pending = nextCapabilities!;
      nextCapabilities = null;
      return pending.future;
    }
    return super.answer(request);
  }
}

void main() {
  appTest('IME rise and reverse do not rebuild open Work per pixel', (
    tester,
  ) async {
    await pumpApp(
      tester,
      gateway: _workGateway(),
      width: 375,
      height: 900,
      location: '/work?open=s2',
      reduceMotion: true,
      overrides: [clockProvider.overrideWithValue(() => fixedNow)],
    );
    expect(find.byType(WorkListScreen, skipOffstage: false), findsOneWidget);
    expect(find.byType(WorkConversation), findsOneWidget);
    final listElement = tester.element(
      find.byType(WorkListScreen, skipOffstage: false),
    );
    final contentElement = tester.element(find.byType(WorkConversation));

    await _expectNoImeRebuilds(
      tester,
      list: WorkListScreen,
      content: WorkConversation,
    );

    expect(
      tester.element(find.byType(WorkListScreen, skipOffstage: false)),
      same(listElement),
    );
    expect(tester.element(find.byType(WorkConversation)), same(contentElement));
  });

  appTest('IME rise and reverse do not rebuild open Chat per pixel', (
    tester,
  ) async {
    final fixture = GroupFixture();
    await pumpApp(
      tester,
      gateway: fixture.install(),
      width: 375,
      height: 2000,
      location: '/chat?open=t-mobile',
      reduceMotion: true,
      overrides: [clockProvider.overrideWithValue(() => fixedNow)],
    );
    expect(find.byType(ChatListScreen, skipOffstage: false), findsOneWidget);
    expect(find.byType(GroupConversationScreen), findsOneWidget);
    final listElement = tester.element(
      find.byType(ChatListScreen, skipOffstage: false),
    );
    final contentElement = tester.element(find.byType(GroupConversationScreen));

    await _expectNoImeRebuilds(
      tester,
      list: ChatListScreen,
      content: GroupConversationScreen,
    );

    expect(
      tester.element(find.byType(ChatListScreen, skipOffstage: false)),
      same(listElement),
    );
    expect(
      tester.element(find.byType(GroupConversationScreen)),
      same(contentElement),
    );
  });

  appTest('tab body watches keep badges, connection gating and focus Back '
      'live', (tester) async {
    final fixture = GroupFixture();
    final gateway = _HoldCapabilitiesGateway();
    fixture.install(gateway);
    final container = await pumpApp(
      tester,
      gateway: gateway,
      width: 375,
      height: 2000,
      location: '/chat?open=t-mobile',
      reduceMotion: true,
      overrides: [clockProvider.overrideWithValue(() => fixedNow)],
    );
    AdaptiveScaffold scaffold() =>
        tester.widget<AdaptiveScaffold>(find.byType(AdaptiveScaffold));
    expect(scaffold().destinations.first.badge, 1);

    // The tab's watched badge provider still follows a Gateway hint.
    fixture.pots[0]['needsYou'] = 4;
    gateway.socket('/api/hints')!.push({'type': 'pots_changed'});
    await tester.pumpAndSettle();
    expect(scaffold().destinations.first.badge, 4);

    // With the keyboard up, Back closes it before the open item.
    final field = find.byKey(const ValueKey('thread-composer-field'));
    await tester.tap(field);
    await tester.pump();
    await tester.enterText(field, 'Keep this draft');
    await tester.pump();
    expect(hasEditableFocus(), isTrue);
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    addTearDown(tester.view.resetViewInsets);
    await tester.pump();
    await tester.binding.handlePopRoute();
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    expect(hasEditableFocus(), isFalse);
    expect(find.byType(GroupConversationScreen), findsOneWidget);
    expect(tester.widget<TextField>(field).controller!.text, 'Keep this draft');

    // A connection restore still blocks Back until it settles, then Back
    // closes the open item.
    final pending = Completer<ApiResponse>();
    gateway.nextCapabilities = pending;
    unawaited(container.read(connectionProvider.notifier).start());
    await tester.pump();
    await tester.pump();
    expect(container.read(connectionProvider).restoringSession, isTrue);
    final before = container
        .read(routerProvider)
        .routeInformationProvider
        .value
        .uri
        .toString();
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(
      container
          .read(routerProvider)
          .routeInformationProvider
          .value
          .uri
          .toString(),
      before,
    );
    expect(find.byType(GroupConversationScreen), findsOneWidget);

    pending.complete(reply(200, capabilitiesJson()));
    await tester.pumpAndSettle();
    expect(container.read(connectionProvider).phase, ConnectionPhase.online);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(
      container
          .read(routerProvider)
          .routeInformationProvider
          .value
          .uri
          .toString(),
      '/chat',
    );
    expect(find.byType(GroupConversationScreen), findsNothing);
  });
}
