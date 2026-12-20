import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/activity/activity_screen.dart';
import 'package:pirc_app/src/calendar/calendar_screen.dart';
import 'package:pirc_app/src/chat/chat_list_screen.dart';
import 'package:pirc_app/src/chat/pot_conversation_screen.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_app/src/router.dart';
import 'package:pirc_app/src/shell/app_drawer.dart';
import 'package:pirc_app/src/work/work_conversation.dart';
import 'package:pirc_app/src/work/work_list_screen.dart';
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

Saved _saved(PircMotionPreference motion) => Saved(
  prefs: {
    PrefKeys.gatewayUrl: 'https://gateway.test/',
    PrefKeys.motion: motion.name,
  },
);

Future<ProviderContainer> _pump(
  WidgetTester tester, {
  FakeGateway? gateway,
  double width = 1300,
  double height = 900,
  String location = '/chat',
  PircMotionPreference motion = PircMotionPreference.full,
  bool systemReduced = false,
}) => pumpApp(
  tester,
  gateway: gateway ?? _gateway(),
  width: width,
  height: height,
  location: location,
  saved: _saved(motion),
  reduceMotion: systemReduced,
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

Future<void> _switchTo(
  WidgetTester tester,
  String label, {
  Duration elapsed = const Duration(milliseconds: 125),
}) async {
  await _tapTab(tester, label);
  await tester.pump();
  if (elapsed > Duration.zero) await tester.pump(elapsed);
}

Future<void> _settleTransition(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 260));
  await tester.pumpAndSettle();
}

bool _hasAncestor<T extends Widget>(
  WidgetTester tester,
  Finder finder,
  bool Function(T widget) test,
) {
  final element = tester.element(finder.first);
  var found = false;
  element.visitAncestorElements((ancestor) {
    final widget = ancestor.widget;
    if (widget is T && test(widget)) {
      found = true;
      return false;
    }
    return true;
  });
  return found;
}

void main() {
  for (final width in [375.0, 1300.0]) {
    appTest('$width: forward switch fades old out to -16 and new in from +16 '
        'over 250ms with stationary navigation', (tester) async {
      await _pump(tester, width: width);
      final activityLabelBefore = tester.getRect(find.text('Activity'));
      final navigationBefore = width < 600
          ? tester.getRect(find.byType(NavigationBar))
          : null;
      final chatElement = tester.element(find.byType(ChatListScreen));

      expect(_onstage(tester, AppTab.chat), isTrue);
      expect(_opacity(tester, AppTab.chat), 1);
      expect(_dx(tester, AppTab.chat), 0);
      expect(_onstage(tester, AppTab.work), isFalse);

      await _tapTab(tester, 'Work');
      await tester.pump();
      expect(_opacity(tester, AppTab.chat), 1);
      expect(_dx(tester, AppTab.chat), 0);
      expect(_opacity(tester, AppTab.work), 0);
      expect(_dx(tester, AppTab.work), 16);
      expect(_onstage(tester, AppTab.work), isTrue);

      await tester.pump(const Duration(milliseconds: 125));
      final opacityT = PircMotion.ease.transform(0.5);
      final shiftT = PircMotion.enterCurve.transform(0.5);
      expect(_opacity(tester, AppTab.chat), closeTo(1 - opacityT, 0.01));
      expect(_dx(tester, AppTab.chat), closeTo(-16 * shiftT, 0.2));
      expect(_opacity(tester, AppTab.work), closeTo(opacityT, 0.01));
      expect(_dx(tester, AppTab.work), closeTo(16 * (1 - shiftT), 0.2));

      // The navigation bar or rail stays where it was while content moves.
      expect(
        tester.getRect(find.text('Activity').last),
        activityLabelBefore,
        reason: 'tab label must not move with content',
      );
      if (navigationBefore != null) {
        expect(
          tester.getRect(find.byType(NavigationBar).last),
          navigationBefore,
          reason: 'bottom bar stays stationary',
        );
      }
      expect(
        _hasAncestor<Transform>(
          tester,
          find.text('Activity').last,
          (widget) => widget.transform.storage[12] != 0,
        ),
        isFalse,
        reason: 'navigation is outside the content shift',
      );

      await _settleTransition(tester);
      expect(find.byType(WorkListScreen), findsOneWidget);
      expect(_onstage(tester, AppTab.chat), isFalse);
      expect(_opacity(tester, AppTab.chat), 0);
      expect(_dx(tester, AppTab.chat), -16);
      expect(_opacity(tester, AppTab.work), 1);
      expect(_dx(tester, AppTab.work), 0);
      expect(
        tester.element(find.byType(ChatListScreen, skipOffstage: false)),
        same(chatElement),
        reason: 'hidden Chat branch keeps its element and state',
      );
    });
  }

  appTest('backward switch fades old out to +16 and new in from -16', (
    tester,
  ) async {
    await _pump(tester, location: '/work', width: 700);
    await tester.pumpAndSettle();
    await _tapTab(tester, 'Chat');
    await tester.pump();
    expect(_dx(tester, AppTab.work), 0);
    expect(_dx(tester, AppTab.chat), -16);
    await tester.pump(const Duration(milliseconds: 125));
    final opacityT = PircMotion.ease.transform(0.5);
    final shiftT = PircMotion.enterCurve.transform(0.5);
    expect(_opacity(tester, AppTab.work), closeTo(1 - opacityT, 0.01));
    expect(_dx(tester, AppTab.work), closeTo(16 * shiftT, 0.2));
    expect(_opacity(tester, AppTab.chat), closeTo(opacityT, 0.01));
    expect(_dx(tester, AppTab.chat), closeTo(-16 * (1 - shiftT), 0.2));
    await _settleTransition(tester);
    expect(_onstage(tester, AppTab.work), isFalse);
    expect(_opacity(tester, AppTab.chat), 1);
    expect(_dx(tester, AppTab.chat), 0);
  });

  appTest(
    'all four tabs use the travel direction and hidden tabs stay at rest',
    (tester) async {
      await _pump(tester, width: 1300);
      // Load all four branches first so every rest state can be observed.
      for (final label in ['Work', 'Activity', 'Calendar', 'Chat']) {
        await _tapTab(tester, label);
        await tester.pumpAndSettle();
      }
      await _switchTo(tester, 'Calendar');
      final shiftT = PircMotion.enterCurve.transform(0.5);
      final opacityT = PircMotion.ease.transform(0.5);
      expect(_dx(tester, AppTab.chat), closeTo(-16 * shiftT, 0.2));
      expect(_opacity(tester, AppTab.chat), closeTo(1 - opacityT, 0.01));
      expect(_dx(tester, AppTab.calendar), closeTo(16 * (1 - shiftT), 0.2));
      expect(_opacity(tester, AppTab.calendar), closeTo(opacityT, 0.01));
      expect(_onstage(tester, AppTab.work), isFalse);
      expect(_onstage(tester, AppTab.activity), isFalse);
      await _settleTransition(tester);
      expect(_dx(tester, AppTab.chat), closeTo(-16, 0.01));
      expect(_dx(tester, AppTab.calendar), closeTo(0, 0.01));
      expect(_opacity(tester, AppTab.calendar), 1);
      expect(_onstage(tester, AppTab.chat), isFalse);
      expect(_onstage(tester, AppTab.work), isFalse);
      expect(_onstage(tester, AppTab.activity), isFalse);

      // Going back from Calendar to Chat moves old content right and brings
      // Chat in from the left; the skipped tabs stay hidden.
      await _tapTab(tester, 'Chat');
      await tester.pump();
      expect(_dx(tester, AppTab.calendar), 0);
      expect(_dx(tester, AppTab.chat), -16);
      await tester.pump(const Duration(milliseconds: 125));
      expect(_dx(tester, AppTab.calendar), closeTo(16 * shiftT, 0.2));
      expect(_dx(tester, AppTab.chat), closeTo(-16 * (1 - shiftT), 0.2));
      expect(_onstage(tester, AppTab.work), isFalse);
      expect(_onstage(tester, AppTab.activity), isFalse);
      await _settleTransition(tester);
      expect(_opacity(tester, AppTab.chat), 1);
      expect(_dx(tester, AppTab.chat), 0);
      expect(_onstage(tester, AppTab.work), isFalse);
      expect(_onstage(tester, AppTab.activity), isFalse);
      expect(_onstage(tester, AppTab.calendar), isFalse);
    },
  );

  appTest('a fast reversal continues from the current frame and converges on '
      'the latest target', (tester) async {
    await _pump(tester);
    await _switchTo(tester, 'Work', elapsed: const Duration(milliseconds: 100));
    final chatOpacity = _opacity(tester, AppTab.chat);
    final chatDx = _dx(tester, AppTab.chat);
    final workOpacity = _opacity(tester, AppTab.work);
    final workDx = _dx(tester, AppTab.work);
    expect(chatOpacity, inExclusiveRange(0, 1));
    expect(workOpacity, inExclusiveRange(0, 1));

    await _tapTab(tester, 'Chat');
    await tester.pump();
    // No jump when the direction reverses.
    expect(_opacity(tester, AppTab.chat), closeTo(chatOpacity, 0.02));
    expect(_dx(tester, AppTab.chat), closeTo(chatDx, 0.1));
    expect(_opacity(tester, AppTab.work), closeTo(workOpacity, 0.02));
    expect(_dx(tester, AppTab.work), closeTo(workDx, 0.1));

    await tester.pump(const Duration(milliseconds: 60));
    expect(_opacity(tester, AppTab.chat), greaterThan(chatOpacity));
    expect(_dx(tester, AppTab.chat), greaterThan(chatDx));
    expect(_opacity(tester, AppTab.chat), lessThanOrEqualTo(1));
    expect(_dx(tester, AppTab.chat), lessThanOrEqualTo(0 + 0.01));
    expect(_opacity(tester, AppTab.work), lessThan(workOpacity));
    expect(_dx(tester, AppTab.work), greaterThan(workDx));
    expect(_dx(tester, AppTab.work), lessThanOrEqualTo(16 + 0.01));

    await tester.pumpAndSettle();
    expect(_onstage(tester, AppTab.chat), isTrue);
    expect(_opacity(tester, AppTab.chat), 1);
    expect(_dx(tester, AppTab.chat), 0);
    expect(_onstage(tester, AppTab.work), isFalse);
    expect(_dx(tester, AppTab.work), 16);

    // Rapidly changing targets while another transition is in flight still
    // settles on the last tab and leaves no old pane visible.
    await _switchTo(tester, 'Work', elapsed: const Duration(milliseconds: 80));
    await _switchTo(
      tester,
      'Activity',
      elapsed: const Duration(milliseconds: 60),
    );
    await _tapTab(tester, 'Chat');
    await tester.pump();
    await tester.pumpAndSettle();
    expect(find.byType(ChatListScreen), findsOneWidget);
    expect(find.byType(WorkListScreen), findsNothing);
    expect(find.byType(ActivityListScreen), findsNothing);
    expect(_opacity(tester, AppTab.chat), 1);
    expect(_dx(tester, AppTab.chat), 0);
    expect(_onstage(tester, AppTab.work), isFalse);
    expect(_onstage(tester, AppTab.activity), isFalse);
    expect(tester.takeException(), isNull);
  });

  appTest('reduced motion keeps a linear 150ms fade with no shift; off and '
      'system limits jump to the end', (tester) async {
    await _pump(tester, motion: PircMotionPreference.reduced);
    await _tapTab(tester, 'Work');
    await tester.pump();
    expect(_dx(tester, AppTab.chat), 0);
    expect(_dx(tester, AppTab.work), 0);
    await tester.pump(const Duration(milliseconds: 75));
    expect(_opacity(tester, AppTab.chat), closeTo(0.5, 0.01));
    expect(_opacity(tester, AppTab.work), closeTo(0.5, 0.01));
    expect(_dx(tester, AppTab.chat), 0);
    expect(_dx(tester, AppTab.work), 0);
    await tester.pump(const Duration(milliseconds: 80));
    await tester.pumpAndSettle();
    expect(_opacity(tester, AppTab.work), 1);
    expect(_dx(tester, AppTab.work), 0);
    await disposeApp(tester);

    await _pump(tester, motion: PircMotionPreference.off);
    await _tapTab(tester, 'Work');
    await tester.pump();
    expect(_opacity(tester, AppTab.chat), 0);
    expect(_dx(tester, AppTab.chat), 0);
    expect(_onstage(tester, AppTab.chat), isFalse);
    expect(_opacity(tester, AppTab.work), 1);
    expect(_dx(tester, AppTab.work), 0);
    expect(tester.binding.transientCallbackCount, 0);
    await tester.pumpAndSettle();
    await disposeApp(tester);

    // The system's reduced-motion setting limits full app motion to the
    // same 150ms fade without movement.
    await _pump(tester, systemReduced: true);
    await _tapTab(tester, 'Work');
    await tester.pump();
    expect(_dx(tester, AppTab.chat), 0);
    expect(_dx(tester, AppTab.work), 0);
    await tester.pump(const Duration(milliseconds: 75));
    expect(_opacity(tester, AppTab.chat), closeTo(0.5, 0.01));
    expect(_opacity(tester, AppTab.work), closeTo(0.5, 0.01));
    await tester.pump(const Duration(milliseconds: 80));
    await tester.pumpAndSettle();
    expect(_opacity(tester, AppTab.work), 1);
    expect(_dx(tester, AppTab.work), 0);
  });

  appTest('switching motion off midway snaps to the latest rest state', (
    tester,
  ) async {
    final container = await _pump(tester);
    await _switchTo(tester, 'Work', elapsed: const Duration(milliseconds: 100));
    expect(_dx(tester, AppTab.chat), lessThan(0));
    expect(_opacity(tester, AppTab.chat), inExclusiveRange(0, 1));
    container
        .read(motionPreferenceProvider.notifier)
        .select(PircMotionPreference.off);
    await tester.pump();
    expect(_onstage(tester, AppTab.chat), isFalse);
    expect(_opacity(tester, AppTab.chat), 0);
    expect(_dx(tester, AppTab.chat), 0);
    expect(_opacity(tester, AppTab.work), 1);
    expect(_dx(tester, AppTab.work), 0);
    expect(tester.binding.transientCallbackCount, 0);
  });

  appTest(
    'resting content wrappers keep opaque page surfaces for nested scaffolds, '
    'drawer and navigation while both panes stay clear during the crossfade',
    (tester) async {
      final container = await _pump(tester, width: 375);
      final colors = PircColorTokens(PircTheme.colors(Brightness.light));
      Color wrapperSurface(AppTab tab, String part) => tester
          .widget<ColoredBox>(
            find.byKey(
              ValueKey('tab-content-surface:${tab.index}:$part'),
              skipOffstage: false,
            ),
          )
          .color;

      expect(wrapperSurface(AppTab.chat, 'list'), colors['surface.page']);
      expect(
        tester
            .widget<ColoredBox>(
              find.byKey(const ValueKey('tab-content-backdrop')),
            )
            .color,
        colors['surface.page'],
      );
      final chatTheme = Theme.of(tester.element(find.byType(NavigationBar)));
      expect(
        chatTheme.navigationBarTheme.backgroundColor,
        colors['surface.page'],
      );

      container.read(drawerOpenProvider.notifier).open();
      await tester.pumpAndSettle();
      final drawerMaterial = tester.widget<Material>(
        find
            .ancestor(
              of: find.byType(AppDrawer),
              matching: find.byType(Material),
            )
            .first,
      );
      expect(drawerMaterial.color, colors['surface.sidebar']);
      expect(drawerMaterial.color!.a, 1.0);
      container.read(drawerOpenProvider.notifier).close();
      await tester.pumpAndSettle();

      await _tapTab(tester, 'Work');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 125));
      expect(wrapperSurface(AppTab.work, 'list').a, 0);
      expect(wrapperSurface(AppTab.chat, 'list').a, 0);
      final workNavTheme = Theme.of(
        tester.element(find.byType(NavigationBar).last),
      );
      expect(
        workNavTheme.navigationBarTheme.backgroundColor,
        colors['surface.page'],
      );
      await _settleTransition(tester);
      expect(wrapperSurface(AppTab.work, 'list'), colors['surface.page']);
      expect(wrapperSurface(AppTab.chat, 'list').a, 0);
      expect(
        Theme.of(
          tester.element(find.byType(NavigationBar)),
        ).navigationBarTheme.backgroundColor,
        colors['surface.page'],
      );
    },
  );

  appTest('outgoing content is inert and hidden from semantics while fading', (
    tester,
  ) async {
    await _pump(tester, width: 375);
    await _switchTo(tester, 'Work', elapsed: const Duration(milliseconds: 100));
    final chatList = find.byType(ChatListScreen);
    final workList = find.byType(WorkListScreen);
    expect(
      _hasAncestor<IgnorePointer>(
        tester,
        chatList,
        (widget) => widget.ignoring,
      ),
      isTrue,
    );
    expect(
      _hasAncestor<ExcludeSemantics>(
        tester,
        chatList,
        (widget) => widget.excluding,
      ),
      isTrue,
    );
    expect(
      _hasAncestor<ExcludeFocus>(
        tester,
        chatList,
        (widget) => widget.excluding,
      ),
      isTrue,
    );
    expect(
      _hasAncestor<TickerMode>(tester, chatList, (widget) => !widget.enabled),
      isTrue,
    );
    expect(
      _hasAncestor<IgnorePointer>(
        tester,
        workList,
        (widget) => widget.ignoring,
      ),
      isFalse,
    );
    expect(
      _hasAncestor<ExcludeSemantics>(
        tester,
        workList,
        (widget) => widget.excluding,
      ),
      isFalse,
    );
  });

  appTest('cold start, resize and settled motion changes do not replay a '
      'tab transition', (tester) async {
    final container = await _pump(tester, location: '/work');
    expect(tester.binding.transientCallbackCount, 0);
    expect(_opacity(tester, AppTab.work), 1);
    expect(_dx(tester, AppTab.work), 0);
    expect(_onstage(tester, AppTab.chat), isFalse);

    tester.view.physicalSize = const Size(375, 900);
    await tester.pump();
    await tester.pump();
    expect(_opacity(tester, AppTab.work), 1);
    expect(_dx(tester, AppTab.work), 0);
    tester.view.physicalSize = const Size(1300, 900);
    await tester.pump();
    await tester.pump();
    expect(_opacity(tester, AppTab.work), 1);
    expect(_dx(tester, AppTab.work), 0);
    expect(_onstage(tester, AppTab.chat), isFalse);

    container
        .read(motionPreferenceProvider.notifier)
        .select(PircMotionPreference.reduced);
    await tester.pump();
    container
        .read(motionPreferenceProvider.notifier)
        .select(PircMotionPreference.off);
    await tester.pump();
    container
        .read(motionPreferenceProvider.notifier)
        .select(PircMotionPreference.full);
    await tester.pump();
    await tester.pump();
    expect(_opacity(tester, AppTab.work), 1);
    expect(_dx(tester, AppTab.work), 0);
    expect(_onstage(tester, AppTab.chat), isFalse);
    expect(_onstage(tester, AppTab.work), isTrue);
  });

  appTest('switching tabs preserves route, scroll, draft and selection; a '
      'tab switch does not stack route transitions or rebuild hidden tabs', (
    tester,
  ) async {
    final container = await _pump(
      tester,
      gateway: _stateGateway(),
      width: 1300,
      height: 560,
      location: '/chat?open=pot:p-butler',
    );
    expect(find.byType(PotConversationScreen), findsOneWidget);
    expect(
      find.byType(CalendarScreen, skipOffstage: false),
      findsNothing,
      reason: 'unvisited branches stay lazy',
    );

    const composerKey = ValueKey('thread-composer-field');
    final composer = find.byKey(composerKey);
    await tester.enterText(composer, 'Keep this draft through tabs');
    await tester.pump();
    tester.widget<TextField>(composer).controller!.selection =
        const TextSelection(baseOffset: 5, extentOffset: 9);
    await tester.pump();
    await tester.drag(
      find.byKey(const ValueKey('thread-list')),
      const Offset(0, 250),
    );
    await tester.pumpAndSettle();
    final threadPixels = tester
        .state<ScrollableState>(
          find.descendant(
            of: find.byKey(const ValueKey('thread-list')),
            matching: find.byType(Scrollable),
          ),
        )
        .position
        .pixels;
    expect(threadPixels, greaterThan(0));
    final chatConversation = tester.element(find.byType(PotConversationScreen));
    final chatList = tester.element(
      find.byType(ChatListScreen, skipOffstage: false),
    );

    final rootPagesBefore = tester
        .widgetList<Navigator>(find.byType(Navigator))
        .first
        .pages
        .length;

    await _tapTab(tester, 'Work');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 125));
    expect(
      tester.widgetList<Navigator>(find.byType(Navigator)).first.pages.length,
      rootPagesBefore,
      reason: 'tab switch does not push a root route transition',
    );
    await _settleTransition(tester);
    expect(container.read(routerProvider).state.uri.path, '/work');
    expect(find.byType(WorkListScreen), findsOneWidget);

    container.read(routerProvider).go('/work?open=s2');
    await tester.pumpAndSettle();
    expect(find.byType(WorkConversation), findsOneWidget);
    final workRoute = container
        .read(routerProvider)
        .routeInformationProvider
        .value
        .uri
        .queryParameters;
    final workComposer = find.byKey(const ValueKey('composer-field'));
    String? workDraft;
    TextSelection? workSelection;
    if (workComposer.evaluate().isNotEmpty) {
      await tester.enterText(workComposer, 'Keep the work draft');
      await tester.pump();
      tester.widget<TextField>(workComposer).controller!.selection =
          const TextSelection(baseOffset: 2, extentOffset: 6);
      await tester.pump();
      workDraft = 'Keep the work draft';
      workSelection = const TextSelection(baseOffset: 2, extentOffset: 6);
    }
    final workConversation = tester.element(find.byType(WorkConversation));

    await _switchTo(tester, 'Activity');
    await _settleTransition(tester);
    expect(container.read(routerProvider).state.uri.path, '/activity');
    expect(find.byType(ActivityListScreen), findsOneWidget);

    await _switchTo(tester, 'Calendar');
    await _settleTransition(tester);
    expect(container.read(routerProvider).state.uri.path, '/calendar');
    expect(find.byType(CalendarScreen), findsOneWidget);

    // All branches are now loaded. Switching between them must not rebuild
    // any hidden tab's page or unsettle the outgoing/incoming pages.
    final builds = <Type, int>{};
    debugOnRebuildDirtyWidget = (element, builtOnce) {
      builds.update(
        element.widget.runtimeType,
        (count) => count + 1,
        ifAbsent: () => 1,
      );
    };
    try {
      await _tapTab(tester, 'Chat');
      await tester.pump();
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      await tester.pumpAndSettle();
    } finally {
      debugOnRebuildDirtyWidget = null;
    }
    expect(find.byType(PotConversationScreen), findsOneWidget);
    // Hidden branches (Work and Activity) were not rebuilt. Calendar is the
    // outgoing branch and Chat is the incoming branch; their single
    // visibility rebuilds are allowed and their state stays mounted.
    expect(builds[ActivityListScreen], isNull);
    expect(builds[WorkListScreen], isNull);
    expect(builds[WorkConversation], isNull);
    expect(find.byType(CalendarScreen, skipOffstage: false), findsOneWidget);
    expect(
      container
          .read(routerProvider)
          .routeInformationProvider
          .value
          .uri
          .queryParameters,
      {'open': 'pot:p-butler'},
    );
    expect(
      tester.element(find.byType(PotConversationScreen)),
      same(chatConversation),
      reason: 'Chat conversation state is kept, not rebuilt',
    );
    expect(
      tester.element(find.byType(ChatListScreen, skipOffstage: false)),
      same(chatList),
      reason: 'Chat list state is kept',
    );
    final chatField = tester.widget<TextField>(find.byKey(composerKey));
    expect(chatField.controller!.text, 'Keep this draft through tabs');
    expect(
      chatField.controller!.selection,
      const TextSelection(baseOffset: 5, extentOffset: 9),
    );
    expect(
      tester
          .state<ScrollableState>(
            find.descendant(
              of: find.byKey(const ValueKey('thread-list')),
              matching: find.byType(Scrollable),
            ),
          )
          .position
          .pixels,
      closeTo(threadPixels, 0.5),
    );

    await _switchTo(tester, 'Work');
    await _settleTransition(tester);
    expect(
      container
          .read(routerProvider)
          .routeInformationProvider
          .value
          .uri
          .queryParameters,
      workRoute,
    );
    expect(
      tester.element(find.byType(WorkConversation)),
      same(workConversation),
      reason: 'Work conversation state is kept',
    );
    if (workDraft != null) {
      final field = tester.widget<TextField>(
        find.byKey(const ValueKey('composer-field')),
      );
      expect(field.controller!.text, workDraft);
      expect(field.controller!.selection, workSelection);
    }
  });
}
