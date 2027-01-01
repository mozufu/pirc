import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/back_resolver.dart';
import 'package:pirc_app/src/chat/pot_profile_screen.dart';
import 'package:pirc_app/src/router.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/shell/app_drawer.dart';
import 'package:pirc_app/src/work/panels/panel_container.dart';
import 'package:pirc_app/src/work/project_screen.dart';
import 'package:pirc_app/src/work/work_conversation.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/chat_fixtures.dart';
import 'support/harness.dart';
import 'support/session_fixture.dart';

/// The app's own drags from the edge. Android keeps the edges of the screen to
/// its Back gesture; a phone's browser elsewhere does not.
final _ownEdges = TargetPlatformVariant.only(TargetPlatform.iOS);

/// Lets a drag on a list page open the drawer: with the swipe between tabs it
/// goes to the tab beside it.
final _noTabSwipe = Saved(
  prefs: {
    PrefKeys.gatewayUrl: 'https://gateway.test/',
    PrefKeys.swipeTabs: false,
  },
);

FakeGateway _gateway() {
  final gateway = FakeGateway();
  gateway.json['GET /api/nodes'] = (_) => {
    'nodes': [
      {'id': 'Laptop', 'workspaces': <Object?>[]},
      {'id': 'CI-runner', 'workspaces': <Object?>[]},
    ],
  };
  gateway.json['GET /api/sessions'] = (_) => {
    'sessions': [
      for (final (id, node, status) in [
        ('a', 'Laptop', 'running'),
        ('b', 'Laptop', 'running'),
        ('c', 'CI-runner', 'waiting_input'),
      ])
        {
          'id': id,
          'workspaceId': '$node:w',
          'nodeId': node,
          'name': id,
          'runStatus': status,
        },
    ],
  };
  return gateway;
}

Map<String, Object?> _binding = const {
  'version': 1,
  'membership': {'revision': 3, 'legacyWorkspaceId': 'm3air:notes'},
  'execution': {
    'generation': 7,
    'workspaceId': 'm3air:notes',
    'nodeId': null,
    'modeId': 'default',
  },
};

FakeGateway _conversationGateway() {
  final gateway = FakeGateway();
  final session = FixtureSession('joined-mid-stream.json');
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
  gateway.json['GET /api/pots'] = (_) => {
    'pots': [
      {
        'id': 'p-butler',
        'state': 'active',
        'profile': {'name': 'Butler', 'avatarColor': 1},
        'contextTrust': 'clean',
      },
    ],
  };
  gateway.json['GET /api/pot-works'] = (_) => {'works': <Object?>[]};
  gateway.json['GET /api/model-approvals'] = (_) => {'approvals': <Object?>[]};
  gateway.json['GET /api/effect-approvals'] = (_) => {
    'effectApprovals': <Object?>[],
  };
  gateway.json['GET /api/sessions/s2/files'] = (_) => {
    'path': '',
    'entries': <Object?>[],
    'truncated': false,
  };
  return gateway;
}

FakeGateway _draftGateway(FixtureSession session) {
  final gateway = session.install();
  final json = session.snapshot['session']! as Map<String, Object?>;
  json['name'] = 'Swipe work';
  json['binding'] = _binding;
  session.snapshot['agent'] = {
    'model': {'provider': 'anthropic', 'id': 'opus'},
    'thinkingLevel': 'medium',
  };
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

Future<Object?> _sendBackGesture(
  WidgetTester tester,
  String method, [
  Map<String, Object?>? arguments,
]) async {
  Object? response;
  final message = const StandardMethodCodec().encodeMethodCall(
    MethodCall(method, arguments),
  );
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    SystemChannels.backGesture.name,
    message,
    (ByteData? reply) {
      if (reply != null) {
        response = const StandardMethodCodec().decodeEnvelope(reply);
      }
    },
  );
  await tester.pump();
  return response;
}

Future<Object?> _backStart(WidgetTester tester) =>
    _sendBackGesture(tester, 'startBackGesture', const {
      'touchOffset': [5.0, 300.0],
      'progress': 0.0,
      'swipeEdge': 0,
    });

Future<Object?> _backUpdate(WidgetTester tester, double progress) =>
    _sendBackGesture(tester, 'updateBackGestureProgress', {
      'touchOffset': [100.0, 300.0],
      'progress': progress,
      'swipeEdge': 0,
    });

Future<Object?> _backCommit(WidgetTester tester) =>
    _sendBackGesture(tester, 'commitBackGesture');

Future<void> _slowHorizontalDrag(
  WidgetTester tester,
  Offset start,
  double distance,
) async {
  final gesture = await tester.startGesture(start);
  const steps = 6;
  for (var i = 0; i < steps; i++) {
    await gesture.moveBy(Offset(distance / steps, 0));
    await tester.pump(const Duration(milliseconds: 60));
  }
  await tester.pump(const Duration(milliseconds: 200));
  await gesture.up();
  await tester.pumpAndSettle();
}

void main() {
  for (final (width, drawerWidth) in [
    (375.0, 310.0),
    (700.0, 396.0),
    (1000.0, 396.0),
    (1300.0, 412.0),
  ]) {
    testWidgets(
      '$width wide: the drawer opens over the stationary page and closes',
      (tester) async {
        final container = await pumpApp(
          tester,
          gateway: _gateway(),
          width: width,
          location: '/work',
        );
        expect(find.text('Hosts'), findsNothing);
        final pageBefore = tester.getTopLeft(find.byType(AdaptiveScaffold));
        await tester.tap(find.byTooltip('Open the menu'));
        await tester.pumpAndSettle();
        expect(container.read(drawerOpenProvider), isTrue);
        expect(find.text('Hosts'), findsOneWidget);
        expect(find.text('Gateway connected'), findsOneWidget);
        expect(find.text('Laptop'), findsOneWidget);
        expect(find.text('2 sessions running'), findsOneWidget);
        expect(find.text('No work running'), findsOneWidget);
        expect(find.text('ana'), findsOneWidget, reason: 'the account name');
        expect(tester.getSize(find.byType(AppDrawer)).width, drawerWidth);
        final pageAfter = tester.getTopLeft(find.byType(AdaptiveScaffold));
        expect(pageAfter, pageBefore, reason: 'page stays stationary');
        expect(pageAfter.dx, 0, reason: 'page is not pushed');
        expect(
          tester.getSize(find.byType(AdaptiveScaffold)).width,
          width,
          reason: 'the page keeps its width',
        );
        expect(tester.getTopLeft(find.byType(AppDrawer)).dx, 0);
        // A tap on the visible part of the page closes it.
        await tester.tapAt(Offset(width - 10, 450));
        await tester.pumpAndSettle();
        expect(container.read(drawerOpenProvider), isFalse);
        expect(find.text('Hosts'), findsNothing);
        final scaffold = tester.widget<AdaptiveScaffold>(
          find.byType(AdaptiveScaffold),
        );
        expect(scaffold.selectedIndex, AppTab.work.index, reason: 'kept tab');
      },
    );
  }

  testWidgets('Settings opens from the drawer; the switch changes appearance', (
    tester,
  ) async {
    final container = await pumpApp(tester, gateway: _gateway(), width: 375);
    await tester.tap(find.byTooltip('Open the menu'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Switch to dark'));
    await tester.pumpAndSettle();
    final context = tester.element(find.byType(AppDrawer));
    expect(Theme.of(context).brightness, Brightness.dark);
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    expect(container.read(drawerOpenProvider), isFalse);
    expect(find.text('General'), findsOneWidget);
  });

  testWidgets('the drawer keeps the selected tab across a resize', (
    tester,
  ) async {
    await pumpApp(
      tester,
      gateway: _gateway(),
      width: 1300,
      location: '/calendar',
    );
    await tester.tap(find.byTooltip('Open the menu'));
    await tester.pumpAndSettle();
    tester.view.physicalSize = const Size(375, 900);
    await tester.pumpAndSettle();
    expect(find.text('Hosts'), findsOneWidget);
    await tester.tapAt(const Offset(360, 450));
    await tester.pumpAndSettle();
    final scaffold = tester.widget<AdaptiveScaffold>(
      find.byType(AdaptiveScaffold),
    );
    expect(scaffold.selectedIndex, AppTab.calendar.index);
  });

  for (final (width, listLeft, drawerWidth) in [
    (375.0, 0.0, 310.0),
    (700.0, 77.0, 396.0),
    (1000.0, 77.0, 396.0),
    (1300.0, 73.0, 412.0),
  ]) {
    testWidgets(
      '$width wide: list edge drag opens over the stationary page and closes',
      (tester) async {
        final container = await pumpApp(
          tester,
          gateway: _gateway(),
          width: width,
          height: 900,
          location: '/work',
          saved: _noTabSwipe,
        );
        // Over the rail or past the edge band does not open.
        if (listLeft > 0) {
          await _slowHorizontalDrag(
            tester,
            Offset(listLeft - 8, 400),
            drawerWidth * 0.55,
          );
          expect(container.read(drawerOpenProvider), isFalse);
        }
        await _slowHorizontalDrag(
          tester,
          Offset(listLeft + 8, 400),
          drawerWidth * 0.55,
        );
        expect(container.read(drawerOpenProvider), isTrue);
        expect(find.text('Hosts'), findsOneWidget);
        expect(tester.getSize(find.byType(AppDrawer)).width, drawerWidth);
        expect(
          tester.getTopLeft(find.byType(AdaptiveScaffold)).dx,
          0,
          reason: 'page stays stationary',
        );
        expect(tester.getSize(find.byType(AdaptiveScaffold)).width, width);
        expect(tester.getTopLeft(find.byType(AppDrawer)).dx, 0);
        // Tapping the visible page strip closes it.
        await tester.tapAt(Offset(width - 10, 450));
        await tester.pumpAndSettle();
        expect(container.read(drawerOpenProvider), isFalse);
        expect(find.byType(AppDrawer), findsNothing);
        final scaffold = tester.widget<AdaptiveScaffold>(
          find.byType(AdaptiveScaffold),
        );
        expect(scaffold.selectedIndex, AppTab.work.index);
      },
      variant: _ownEdges,
    );
  }

  appTest('Android keeps the edges of the screen to its Back gesture', (
    tester,
  ) async {
    for (final (width, location) in [
      (375.0, '/work'),
      (1000.0, '/work'),
      (375.0, '/work?open=s2&from=project%3Am3air%3Anotes'),
      (700.0, '/work?open=s2&from=project%3Am3air%3Anotes'),
    ]) {
      final container = await pumpApp(
        tester,
        gateway: _conversationGateway(),
        width: width,
        height: 900,
        location: location,
        saved: _noTabSwipe,
      );
      for (final x in [8.0, 77.0 + 8]) {
        await _slowHorizontalDrag(tester, Offset(x, 400), 260);
      }
      expect(container.read(drawerOpenProvider), isFalse, reason: location);
      expect(
        '${container.read(routerProvider).routeInformationProvider.value.uri}',
        location,
      );
    }
  });

  testWidgets('drag outside the edge band is ignored in portrait', (
    tester,
  ) async {
    final container = await pumpApp(
      tester,
      gateway: _gateway(),
      width: 700,
      height: 900,
      location: '/work',
    );
    for (final x in [40.0, 70.0, 77.0 + 21]) {
      await _slowHorizontalDrag(tester, Offset(x, 400), 260);
      expect(container.read(drawerOpenProvider), isFalse, reason: '$x');
    }
  }, variant: _ownEdges);

  testWidgets('left drag on the sidebar closes the open drawer', (
    tester,
  ) async {
    final container = await pumpApp(
      tester,
      gateway: _gateway(),
      width: 375,
      location: '/work',
    );
    await tester.tap(find.byTooltip('Open the menu'));
    await tester.pumpAndSettle();
    expect(container.read(drawerOpenProvider), isTrue);
    await _slowHorizontalDrag(tester, const Offset(200, 400), -170);
    expect(container.read(drawerOpenProvider), isFalse);
    expect(find.byType(AppDrawer), findsNothing);
  });

  testWidgets(
    'drawer drag does not take the pane back edge at 375 or 700',
    (tester) async {
      for (final width in [375.0, 700.0]) {
        final container = await pumpApp(
          tester,
          gateway: _conversationGateway(),
          width: width,
          height: 900,
          location: '/work?open=s2&from=project%3Am3air%3Anotes',
        );
        expect(find.byType(WorkConversation), findsOneWidget);
        final pane = tester.getRect(find.byType(WorkConversation));
        await _slowHorizontalDrag(
          tester,
          Offset(pane.left + 8, pane.top + pane.height * 0.5),
          pane.width * 0.55,
        );
        expect(container.read(drawerOpenProvider), isFalse, reason: '$width');
        expect(find.byType(AppDrawer), findsNothing, reason: '$width');
        expect(
          container
              .read(routerProvider)
              .routeInformationProvider
              .value
              .uri
              .toString(),
          '/work?open=project%3Am3air%3Anotes',
          reason: '$width',
        );
        expect(find.byType(ProjectScreen), findsOneWidget, reason: '$width');
      }
    },
    variant: _ownEdges,
  );

  appTest('draft and model sheet survive drawer open and close', (
    tester,
  ) async {
    final session = FixtureSession('joined-mid-stream.json');
    final container = await pumpApp(
      tester,
      gateway: _draftGateway(session),
      width: 1000,
      height: 900,
      location: '/work?open=s2',
    );
    final field = find.byKey(const Key('composer-field'));
    expect(field, findsOneWidget);
    await tester.tap(field);
    await tester.enterText(field, 'Keep this draft');
    await tester.pump();

    // A local sheet blocks the drawer drag and Back closes the sheet alone.
    await tester.tap(find.byKey(const Key('model-button')));
    await tester.pumpAndSettle();
    expect(find.text('Thinking'), findsOneWidget);
    await _slowHorizontalDrag(tester, const Offset(73 + 8, 400), 240);
    expect(container.read(drawerOpenProvider), isFalse);
    expect(find.text('Thinking'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Thinking'), findsNothing);
    expect(container.read(drawerOpenProvider), isFalse);

    // Edge drag opens the drawer over the conversation; Back closes only it.
    await _slowHorizontalDrag(tester, const Offset(73 + 8, 400), 240);
    expect(container.read(drawerOpenProvider), isTrue);
    expect(find.byType(AppDrawer), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(container.read(drawerOpenProvider), isFalse);
    expect(find.byType(AppDrawer), findsNothing);
    expect(find.byType(WorkConversation), findsOneWidget);
    expect(tester.widget<TextField>(field).controller!.text, 'Keep this draft');
    // The sheet still opens after the drawer has closed.
    await tester.tap(find.byKey(const Key('model-button')));
    await tester.pumpAndSettle();
    expect(find.text('Thinking'), findsOneWidget);
    expect(tester.widget<TextField>(field).controller!.text, 'Keep this draft');
  }, variant: _ownEdges);

  testWidgets('a resize mid-drag cancels opening and keeps the tab', (
    tester,
  ) async {
    final container = await pumpApp(
      tester,
      gateway: _gateway(),
      width: 1300,
      height: 900,
      location: '/work',
    );
    final gesture = await tester.startGesture(const Offset(73 + 8, 400));
    await gesture.moveBy(const Offset(206, 0));
    await tester.pump();
    expect(tester.getTopLeft(find.byType(AdaptiveScaffold)).dx, 0);
    expect(
      tester.getRect(find.byType(AppDrawer)).right,
      closeTo(206, 1),
      reason: 'the drawer follows the finger over the page',
    );
    tester.view.physicalSize = const Size(375, 900);
    await tester.pump();
    await gesture.moveBy(const Offset(40, 0));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(container.read(drawerOpenProvider), isFalse);
    expect(find.byType(AppDrawer), findsNothing);
    expect(tester.getTopLeft(find.byType(AdaptiveScaffold)).dx, 0);
  }, variant: _ownEdges);

  testWidgets('keyboard inset blocks opening drag', (tester) async {
    final container = await pumpApp(
      tester,
      gateway: _gateway(),
      width: 375,
      location: '/work',
      saved: _noTabSwipe,
    );
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pump();
    await _slowHorizontalDrag(tester, const Offset(8, 300), 200);
    expect(container.read(drawerOpenProvider), isFalse);
    tester.view.resetViewInsets();
    await tester.pump();
  }, variant: _ownEdges);

  testWidgets('platform reduced motion still opens and closes by drag', (
    tester,
  ) async {
    final container = await pumpApp(
      tester,
      gateway: _gateway(),
      width: 375,
      location: '/work',
      saved: _noTabSwipe,
      reduceMotion: true,
    );
    await _slowHorizontalDrag(tester, const Offset(8, 300), 180);
    expect(container.read(drawerOpenProvider), isTrue);
    expect(tester.getTopLeft(find.byType(AdaptiveScaffold)).dx, 0);
    expect(tester.getRect(find.byType(AppDrawer)).left, 0);
    await _slowHorizontalDrag(tester, const Offset(200, 300), -160);
    expect(container.read(drawerOpenProvider), isFalse);
    expect(find.byType(AppDrawer), findsNothing);
    expect(tester.getTopLeft(find.byType(AdaptiveScaffold)).dx, 0);
  }, variant: _ownEdges);

  testWidgets(
    'partial closed drag: Back cancels and release does not open',
    (tester) async {
      final container = await pumpApp(
        tester,
        gateway: _gateway(),
        width: 375,
        height: 900,
        location: '/work',
        saved: _noTabSwipe,
      );
      final gesture = await tester.startGesture(const Offset(8, 400));
      await gesture.moveBy(const Offset(180, 0));
      await tester.pump();
      expect(tester.getTopLeft(find.byType(AdaptiveScaffold)).dx, 0);
      expect(tester.getRect(find.byType(AppDrawer)).right, closeTo(180, 1));
      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump();
      await gesture.moveBy(const Offset(80, 0));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
      expect(container.read(drawerOpenProvider), isFalse);
      expect(find.byType(AppDrawer), findsNothing);
      expect(tester.getTopLeft(find.byType(AdaptiveScaffold)).dx, 0);
    },
    variant: _ownEdges,
  );

  testWidgets('mid-drag route push cancels the opening drag', (tester) async {
    final container = await pumpApp(
      tester,
      gateway: _gateway(),
      width: 1300,
      height: 900,
      location: '/work',
    );
    final gesture = await tester.startGesture(const Offset(73 + 8, 400));
    await gesture.moveBy(const Offset(200, 0));
    await tester.pump();
    expect(tester.getTopLeft(find.byType(AdaptiveScaffold)).dx, 0);
    expect(tester.getRect(find.byType(AppDrawer)).right, closeTo(200, 1));
    unawaited(container.read(routerProvider).push('/settings'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await gesture.moveBy(const Offset(60, 0));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(container.read(drawerOpenProvider), isFalse);
    expect(find.byType(AppDrawer), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(AppDrawer), findsNothing);
  }, variant: _ownEdges);

  appTest(
    'desktop focused editable keeps draft, selection and focus',
    (tester) async {
      final session = FixtureSession('joined-mid-stream.json');
      final container = await pumpApp(
        tester,
        gateway: _draftGateway(session),
        width: 1300,
        height: 900,
        location: '/work?open=s2',
      );
      final field = find.byKey(const Key('composer-field'));
      expect(field, findsOneWidget);
      await tester.tap(field);
      await tester.enterText(field, 'Keep focus on desktop');
      await tester.pump();
      const selection = TextSelection(baseOffset: 2, extentOffset: 9);
      tester.widget<TextField>(field).controller!.selection = selection;
      await tester.pump();
      expect(hasEditableFocus(), isTrue);

      await _slowHorizontalDrag(tester, const Offset(73 + 8, 400), 240);
      expect(container.read(drawerOpenProvider), isTrue);
      expect(
        tester.widget<TextField>(field).controller!.text,
        'Keep focus on desktop',
      );
      expect(tester.widget<TextField>(field).controller!.selection, selection);
      expect(hasEditableFocus(), isFalse, reason: 'page focus is excluded');

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(container.read(drawerOpenProvider), isFalse);
      expect(
        tester.widget<TextField>(field).controller!.text,
        'Keep focus on desktop',
      );
      expect(tester.widget<TextField>(field).controller!.selection, selection);
      expect(hasEditableFocus(), isTrue, reason: 'composer focus restored');
    },
    variant: _ownEdges,
  );

  appTest('mixed predictive gesture and drawer ownership', (tester) async {
    final container = await pumpApp(
      tester,
      gateway: _conversationGateway(),
      width: 375,
      height: 900,
      location: '/work?open=s2&from=project%3Am3air%3Anotes',
    );
    String location() => container
        .read(routerProvider)
        .routeInformationProvider
        .value
        .uri
        .toString();
    final before = location();
    expect(find.byType(WorkConversation), findsOneWidget);
    expect(await _backStart(tester), isTrue);
    await _backUpdate(tester, 0.25);

    // Opening the drawer mid-predictive drag cancels the pane takeover.
    container.read(drawerOpenProvider.notifier).open();
    await tester.pumpAndSettle();
    expect(container.read(drawerOpenProvider), isTrue);
    await _backCommit(tester);
    await tester.pumpAndSettle();
    expect(container.read(drawerOpenProvider), isTrue);
    expect(location(), before);

    // While open the drawer owns Back; predictive does not take it over, and
    // the fallback closes only the drawer.
    expect(await _backStart(tester), isFalse);
    await _backCommit(tester);
    await tester.pumpAndSettle();
    expect(container.read(drawerOpenProvider), isFalse);
    expect(location(), before);
    expect(find.byType(WorkConversation), findsOneWidget);
  });

  for (final width in [375.0, 700.0]) {
    appTest(
      '$width: opening drag is blocked over the Work file panel',
      (tester) async {
        final container = await pumpApp(
          tester,
          gateway: _conversationGateway(),
          width: width,
          height: 900,
          location:
              '/work?open=s2&side=panel:files&from=project%3Am3air%3Anotes',
        );
        expect(find.byType(PanelContainer), findsOneWidget);
        expect(find.byType(WorkConversation), findsOneWidget);
        final before = container
            .read(routerProvider)
            .routeInformationProvider
            .value
            .uri;
        final listLeft = width < 600 ? 0.0 : 77.0;
        await _slowHorizontalDrag(tester, Offset(listLeft + 8, 400), 220);
        expect(container.read(drawerOpenProvider), isFalse);
        expect(find.byType(AppDrawer), findsNothing);
        expect(
          container.read(routerProvider).routeInformationProvider.value.uri,
          before,
        );
      },
      variant: _ownEdges,
    );
  }

  appTest(
    'portrait Chat with the profile side open blocks opening drag',
    (tester) async {
      Future<void> pumpLimited({int frames = 12, int ms = 50}) async {
        for (var i = 0; i < frames; i++) {
          await tester.pump(Duration(milliseconds: ms));
        }
      }

      final container = await pumpApp(
        tester,
        gateway: PotProfileFixture().install(),
        width: 700,
        height: 900,
        location: '/chat?open=pot:p-butler&side=profile',
        settle: false,
        reduceMotion: false,
      );
      await pumpLimited(frames: 20);
      expect(find.byType(PotProfileScreen), findsOneWidget);
      expect(find.byKey(const ValueKey('profile-scroll')), findsOneWidget);
      final panel = tester.getRect(find.byKey(PircSideKeys.panel));
      expect(panel.width, closeTo(440, 0.5));
      expect(panel.left, closeTo(260, 0.5));
      expect(panel.right, closeTo(700, 0.5));
      expect(find.byKey(PircSideKeys.barrier), findsOneWidget);
      expect(
        tester
            .getRect(find.byKey(PircSideKeys.barrier))
            .contains(const Offset(10, 400)),
        isTrue,
      );
      expect(find.byKey(PircSideKeys.scrim), findsOneWidget);

      final info = container.read(routerProvider).routeInformationProvider;
      var routeChanges = 0;
      void onRouteChanged() => routeChanges++;
      info.addListener(onRouteChanged);
      addTearDown(() => info.removeListener(onRouteChanged));

      // The rightward drag over the rail belongs to the open profile side: it
      // dismisses the profile once and never opens the drawer.
      final gesture = await tester.startGesture(const Offset(77 + 8, 400));
      for (var i = 0; i < 6; i++) {
        await gesture.moveBy(const Offset(220 / 6, 0));
        await tester.pump(const Duration(milliseconds: 60));
      }
      await tester.pump(const Duration(milliseconds: 200));
      await gesture.up();
      await pumpLimited(frames: 12);
      expect(container.read(drawerOpenProvider), isFalse);
      expect(find.byType(AppDrawer), findsNothing);
      expect(routeChanges, 1);
      expect(info.value.uri.queryParameters, {'open': 'pot:p-butler'});
      expect(find.byType(PotProfileScreen), findsNothing);
      expect(find.byKey(PircSideKeys.panel), findsNothing);
      await pumpLimited(frames: 6);
      expect(routeChanges, 1);
      expect(find.byType(PotProfileScreen), findsNothing);
      expect(container.read(drawerOpenProvider), isFalse);
    },
    variant: _ownEdges,
  );

  for (final width in [375.0, 1300.0]) {
    appTest('$width: externally opened drawer over content closes by drag', (
      tester,
    ) async {
      final container = await pumpApp(
        tester,
        gateway: _conversationGateway(),
        width: width,
        height: 900,
        location: '/work?open=s2',
      );
      expect(find.byType(WorkConversation), findsOneWidget);
      container.read(drawerOpenProvider.notifier).open();
      await tester.pumpAndSettle();
      expect(container.read(drawerOpenProvider), isTrue);
      expect(find.byType(AppDrawer), findsOneWidget);
      await _slowHorizontalDrag(tester, const Offset(120, 400), -240);
      expect(container.read(drawerOpenProvider), isFalse);
      expect(find.byType(AppDrawer), findsNothing);
      expect(find.byType(WorkConversation), findsOneWidget);
      expect(
        container.read(routerProvider).routeInformationProvider.value.uri,
        Uri.parse('/work?open=s2'),
      );
    });
  }

  appTest(
    'current tab owns Escape while the hidden tab had a partial drag',
    (tester) async {
      final container = await pumpApp(
        tester,
        gateway: ChatFixture().install(),
        width: 375,
        height: 900,
        location: '/work',
        saved: _noTabSwipe,
        reduceMotion: true,
      );
      final gesture = await tester.startGesture(const Offset(8, 400));
      await gesture.moveBy(const Offset(160, 0));
      await tester.pump();
      expect(tester.getTopLeft(find.byType(AdaptiveScaffold)).dx, 0);
      expect(tester.getRect(find.byType(AppDrawer)).right, closeTo(160, 1));
      container.read(routerProvider).go('/chat');
      await tester.pumpAndSettle();
      expect(
        container.read(routerProvider).routeInformationProvider.value.uri.path,
        '/chat',
      );
      container.read(drawerOpenProvider.notifier).open();
      await tester.pumpAndSettle();
      expect(container.read(drawerOpenProvider), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(container.read(drawerOpenProvider), isFalse);
      expect(find.byType(AppDrawer), findsNothing);
      await gesture.moveBy(const Offset(80, 0));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
      expect(container.read(drawerOpenProvider), isFalse);
      expect(
        container.read(routerProvider).routeInformationProvider.value.uri.path,
        '/chat',
      );
    },
    variant: _ownEdges,
  );
}
