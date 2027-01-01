import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/chat/chat_data.dart' show ChatFilter;
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/router.dart';
import 'package:pirc_app/src/shell/app_drawer.dart';
import 'package:pirc_app/src/work/work_conversation.dart';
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

FakeGateway _gateway() {
  final gateway = FakeGateway();
  gateway.json['GET /api/sessions'] = (_) => {'sessions': <Object?>[]};
  gateway.json['GET /api/activity'] = (_) => {'activity': <Object?>[]};
  gateway.json['GET /api/calendar'] = (_) => {
    'items': <Object?>[],
    'nextCursor': null,
  };
  gateway.json['GET /api/pots'] = (_) => {
    'pots': [
      {
        'id': 'p1',
        'state': 'active',
        'status': 'idle',
        'profile': {'name': 'Tester', 'avatarColor': 2},
        'contextTrust': 'clean',
      },
    ],
  };
  gateway.json['GET /api/threads'] = (_) => {'threads': <Object?>[]};
  gateway.json['GET /api/workspaces'] = (_) => {'workspaces': <Object?>[]};
  gateway.json['GET /api/pot-works'] = (_) => {'works': <Object?>[]};
  gateway.json['GET /api/model-approvals'] = (_) => {'approvals': <Object?>[]};
  gateway.json['GET /api/effect-approvals'] = (_) => {
    'effectApprovals': <Object?>[],
  };
  gateway.json['GET /api/nodes'] = (_) => {'nodes': <Object?>[]};
  return gateway;
}

/// Chat and Work conversations both have a live session and composer, so a
/// switch can check each tab's route, scroll offset and draft.
FakeGateway _stateGateway() {
  final fixture = ConversationFixture()
    ..messages.addAll([
      for (var seq = 6; seq <= 45; seq++)
        messageJson(
          seq,
          'Message $seq about the release checklist and the nightly run.',
          authorKind: seq.isEven ? 'pot' : 'user',
          authorId: seq.isEven ? 'p-butler' : null,
          createdAt: at(9, seq),
        ),
    ]);
  // Keep every list at rest so the tests can settle the transition.
  for (final pot in fixture.pots) {
    if (pot['status'] == 'working' || pot['status'] == 'waiting_input') {
      pot['status'] = 'idle';
      pot['needsYou'] = 0;
    }
  }
  for (final session in fixture.workTab.sessions) {
    session['runStatus'] = null;
    session['unread'] = false;
  }
  final gateway = fixture.install();
  gateway.json['GET /api/activity'] = (_) => {'activity': <Object?>[]};
  gateway.json['GET /api/calendar'] = (_) => {
    'items': <Object?>[],
    'nextCursor': null,
  };
  gateway.json['GET /api/pots/p-butler/thread'] = (_) => {
    'thread': fixture.thread,
  };
  gateway.json['GET /api/threads/t-butler'] = (_) => {'thread': fixture.thread};
  gateway.json['GET /api/threads/t-butler/messages'] = (_) => {
    'messages': fixture.messages,
  };
  final session = FixtureSession('joined-mid-stream.json');
  final sessionJson = session.snapshot['session']! as Map<String, Object?>;
  sessionJson['name'] = 'Work session';
  sessionJson['binding'] = _binding;
  session.snapshot['agent'] = {
    'model': {'provider': 'anthropic', 'id': 'opus'},
    'thinkingLevel': 'medium',
  };
  session.install(gateway);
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
  gateway.json['GET /api/pot-works'] = (_) => {'works': <Object?>[]};
  gateway.json['GET /api/model-approvals'] = (_) => {'approvals': <Object?>[]};
  gateway.json['GET /api/effect-approvals'] = (_) => {
    'effectApprovals': <Object?>[],
  };
  return gateway;
}

Future<ProviderContainer> _pump(
  WidgetTester tester, {
  FakeGateway? gateway,
  double width = 375,
  String location = '/chat',
  PircMotionPreference motion = PircMotionPreference.full,
  Map<String, Object> prefs = const {},
}) => pumpApp(
  tester,
  gateway: gateway ?? _gateway(),
  width: width,
  height: 900,
  location: location,
  saved: Saved(
    prefs: {
      PrefKeys.gatewayUrl: 'https://gateway.test/',
      PrefKeys.motion: motion.name,
      ...prefs,
    },
  ),
  overrides: [clockProvider.overrideWithValue(() => fixedNow)],
);

ValueKey<String> _opacityKey(AppTab tab, String part) =>
    ValueKey<String>('tab-content-opacity:${tab.index}:$part');
ValueKey<String> _shiftKey(AppTab tab, String part) =>
    ValueKey<String>('tab-content-shift:${tab.index}:$part');

double _opacity(WidgetTester tester, AppTab tab, [String part = 'list']) =>
    tester
        .widget<Opacity>(
          find.byKey(_opacityKey(tab, part), skipOffstage: false),
        )
        .opacity;

double _dx(WidgetTester tester, AppTab tab, [String part = 'list']) => tester
    .widget<Transform>(find.byKey(_shiftKey(tab, part), skipOffstage: false))
    .transform
    .storage[12];

bool _onstage(WidgetTester tester, AppTab tab, [String part = 'list']) =>
    find.byKey(_opacityKey(tab, part)).evaluate().isNotEmpty;

Future<void> _tapTab(WidgetTester tester, String label) async {
  await tester.tap(find.text(label).last);
}

Uri _location(ProviderContainer container) =>
    container.read(routerProvider).routeInformationProvider.value.uri;

/// A finger on the list, moved by [dx] and still down.
Future<TestGesture> _drag(
  WidgetTester tester,
  double dx, {
  Offset from = const Offset(188, 500),
}) async {
  final gesture = await tester.startGesture(from);
  // The first step only passes the slop.
  await gesture.moveBy(Offset(dx.sign * 20, 0));
  for (var i = 0; i < 5; i++) {
    await gesture.moveBy(Offset(dx / 5, 0));
    await tester.pump(const Duration(milliseconds: 60));
  }
  return gesture;
}

Future<void> _lift(WidgetTester tester, TestGesture gesture) async {
  // Resting first, so that only the distance counts.
  await tester.pump(const Duration(milliseconds: 200));
  await gesture.up();
  await tester.pumpAndSettle();
}

void main() {
  const order = AppTab.values;

  appTest('the page follows the finger with its neighbour beside it', (
    tester,
  ) async {
    final container = await _pump(tester, location: '/work');
    for (final (dx, other) in [
      (-120.0, AppTab.activity),
      (120.0, AppTab.chat),
    ]) {
      final gesture = await _drag(tester, dx);
      expect(_dx(tester, AppTab.work), closeTo(dx, 1));
      expect(_opacity(tester, AppTab.work), 1);
      expect(_dx(tester, other), closeTo(dx - dx.sign * 375, 1));
      expect(_opacity(tester, other), 1);
      expect(find.byType(NavigationBar).hitTestable(), findsOneWidget);
      // Less than 40% of the way goes back.
      await _lift(tester, gesture);
      expect(_location(container).path, '/work');
      expect(_dx(tester, AppTab.work), 0);
      expect(_onstage(tester, other), isFalse);
    }
  });

  appTest('a swipe goes to each neighbour and not past the ends', (
    tester,
  ) async {
    final container = await _pump(tester);
    for (final tab in [...order.skip(1), order.last]) {
      await _lift(tester, await _drag(tester, -200));
      expect(_location(container).path, tab.path);
      expect(_dx(tester, tab), 0);
      expect(
        [for (final other in order) _onstage(tester, other)],
        [for (final other in order) other == tab],
      );
    }
    for (final tab in order.reversed.skip(1)) {
      await _lift(tester, await _drag(tester, 200));
      expect(_location(container).path, tab.path);
    }
    // Left of the first tab is the drawer.
    await _lift(tester, await _drag(tester, 200));
    expect(_location(container).path, '/chat');
    expect(container.read(drawerOpenProvider), isTrue);
  });

  appTest('a quick flick is enough; one that turns back is not', (
    tester,
  ) async {
    final container = await _pump(tester);
    await tester.flingFrom(const Offset(188, 500), const Offset(-90, 0), 1500);
    await tester.pumpAndSettle();
    expect(_location(container).path, '/work');

    final gesture = await tester.startGesture(const Offset(300, 500));
    for (var at = 1; at <= 10; at++) {
      await gesture.moveBy(
        const Offset(-25, 0),
        timeStamp: Duration(milliseconds: at * 20),
      );
    }
    for (var at = 1; at <= 5; at++) {
      await gesture.moveBy(
        const Offset(15, 0),
        timeStamp: Duration(milliseconds: 200 + at * 10),
      );
    }
    await gesture.up(timeStamp: const Duration(milliseconds: 250));
    await tester.pumpAndSettle();
    expect(_location(container).path, '/work');
  });

  appTest('a finger that is taken away leaves the tab as it was', (
    tester,
  ) async {
    final container = await _pump(tester);
    final gesture = await _drag(tester, -250);
    await gesture.cancel();
    await tester.pumpAndSettle();
    expect(_location(container).path, '/chat');
    expect(_dx(tester, AppTab.chat), 0);
    expect(_onstage(tester, AppTab.work), isFalse);
  });

  appTest('a tab opened by other means during a drag wins', (tester) async {
    final container = await _pump(tester);
    final gesture = await _drag(tester, -120);
    container.read(routerProvider).go('/calendar');
    await tester.pumpAndSettle();
    await _lift(tester, gesture);
    expect(_location(container).path, '/calendar');
    expect(_dx(tester, AppTab.calendar), 0);
    for (final tab in [AppTab.chat, AppTab.work, AppTab.activity]) {
      expect(_onstage(tester, tab), isFalse);
    }
  });

  appTest('rows of chips keep their own drag', (tester) async {
    final container = await _pump(
      tester,
      width: 320,
      prefs: {PrefKeys.textScale: 1.3},
    );
    final chips = find.descendant(
      of: find.byType(FilterChips<ChatFilter>),
      matching: find.byType(Scrollable),
    );
    final position = tester.state<ScrollableState>(chips).position;
    expect(position.maxScrollExtent, greaterThan(0));
    await _lift(
      tester,
      await _drag(tester, -200, from: tester.getCenter(chips)),
    );
    expect(position.pixels, greaterThan(0));
    expect(_location(container).path, '/chat');
  });

  appTest('only root pages on phones swipe, and only while it is on', (
    tester,
  ) async {
    for (final (width, location, prefs) in [
      (375.0, '/work', {PrefKeys.swipeTabs: false}),
      (700.0, '/work', <String, Object>{}),
      (375.0, '/work?open=s2', <String, Object>{}),
    ]) {
      final container = await _pump(
        tester,
        gateway: _stateGateway(),
        width: width,
        location: location,
        prefs: prefs,
      );
      for (final dx in [-200.0, 200.0]) {
        await _lift(tester, await _drag(tester, dx));
        expect('${_location(container)}', location);
        expect(container.read(drawerOpenProvider), isFalse);
      }
      await tester.pumpWidget(const SizedBox());
    }
  });

  appTest('reduced motion changes the tab without moving the pages', (
    tester,
  ) async {
    final container = await _pump(tester, motion: PircMotionPreference.reduced);
    final gesture = await _drag(tester, -200);
    expect(_dx(tester, AppTab.chat), 0);
    expect(_onstage(tester, AppTab.work), isFalse);
    await _lift(tester, gesture);
    expect(_location(container).path, '/work');
    expect(_opacity(tester, AppTab.work), 1);
  });

  for (final keep in [true, false]) {
    appTest('a tab ${keep ? 'keeps its place' : 'opens with its list'}, by a '
        'tap and by a swipe', (tester) async {
      final container = await _pump(
        tester,
        gateway: _stateGateway(),
        location: '/work?open=s2',
        prefs: keep ? const {} : {PrefKeys.keepTabs: false},
      );
      final back = keep ? '/work?open=s2' : '/work';
      container.read(routerProvider).go('/chat');
      await tester.pumpAndSettle();
      final gesture = await _drag(tester, -200);
      expect(
        find.byType(WorkConversation),
        keep ? findsOneWidget : findsNothing,
      );
      await _lift(tester, gesture);
      expect('${_location(container)}', back);

      container.read(routerProvider).go('/work?open=s2');
      await tester.pumpAndSettle();
      container.read(routerProvider).go('/chat');
      await tester.pumpAndSettle();
      await _tapTab(tester, 'Work');
      await tester.pumpAndSettle();
      expect('${_location(container)}', back);
    });
  }

  appTest('a wide window keeps the place with the setting off', (tester) async {
    final container = await _pump(
      tester,
      gateway: _stateGateway(),
      width: 1300,
      location: '/work?open=s2',
      prefs: {PrefKeys.keepTabs: false},
    );
    await _tapTab(tester, 'Chat');
    await tester.pumpAndSettle();
    await _tapTab(tester, 'Work');
    await tester.pumpAndSettle();
    expect('${_location(container)}', '/work?open=s2');
  });
}
