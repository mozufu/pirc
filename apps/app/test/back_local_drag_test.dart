import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/connection.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/router.dart';
import 'package:pirc_app/src/shell/app_drawer.dart';
import 'package:pirc_app/src/work/project_screen.dart';
import 'package:pirc_app/src/work/work_conversation.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/harness.dart';
import 'support/session_fixture.dart';
import 'support/work_fixtures.dart';

// The app's own drag from the edge; Android has its Back there.
final _ownEdges = TargetPlatformVariant.only(TargetPlatform.iOS);

class _LocalGateway extends FakeGateway {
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

void _installRoutes(FakeGateway gateway) {
  gateway.json['GET /api/models'] = (_) => {'models': <Object?>[]};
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
  gateway.json['GET /api/threads'] = (_) => {'threads': <Object?>[]};
  gateway.json['GET /api/activity'] = (_) => {'activity': <Object?>[]};
  gateway.json['GET /api/budget-requests/b1'] = (_) => {
    'budgetRequest': {
      'id': 'b1',
      'potId': 'p-butler',
      'window': 'month',
      'amountMicros': 10000000,
      'reason': 'Two more runs',
      'state': 'pending',
      'createdAt': at(10, 50),
    },
  };
}

Uri _location(ProviderContainer container) =>
    container.read(routerProvider).routeInformationProvider.value.uri;

Future<(ProviderContainer, _LocalGateway, PircPaneController)> _open(
  WidgetTester tester,
) async {
  final gateway = _LocalGateway();
  final session = FixtureSession('joined-mid-stream.json');
  session.install(gateway);
  _installRoutes(gateway);
  final container = await pumpApp(
    tester,
    gateway: gateway,
    width: 375,
    height: 900,
    location: '/work?open=s2&from=project%3Am3air%3Anotes',
    overrides: [clockProvider.overrideWithValue(() => fixedNow)],
  );
  expect(find.byType(WorkConversation), findsOneWidget);
  final controller = tester
      .widget<AdaptiveScaffold>(find.byType(AdaptiveScaffold))
      .paneController!;
  return (container, gateway, controller);
}

Future<TestGesture> _dragOver40(
  WidgetTester tester,
  PircPaneController controller,
) async {
  final pane = tester.getRect(find.byType(WorkConversation));
  final gesture = await tester.startGesture(
    Offset(pane.left + 8, pane.top + pane.height * 0.5),
  );
  await gesture.moveBy(Offset(pane.width * 0.45, 0));
  await tester.pump();
  expect(controller.phase, PircPanePhase.dragging);
  expect(controller.progress, greaterThan(0.4));
  return gesture;
}

void _expectSettledCancel(PircPaneController controller) {
  expect(controller.phase, PircPanePhase.idle);
  expect(controller.progress, closeTo(1, 0.001));
  expect(controller.isBackGestureActive, isFalse);
}

void main() {
  appTest(
    'in-progress local drag cancels when a sheet opens before release',
    (tester) async {
      final (container, _, controller) = await _open(tester);
      final gesture = await _dragOver40(tester, controller);

      container
          .read(routerProvider)
          .go('/work?open=s2&from=project%3Am3air%3Anotes&budget=b1');
      await tester.pumpAndSettle();
      expect(find.text('Butler asks for more budget'), findsOneWidget);
      // The pane must already be cancelled while the pointer is still down.
      _expectSettledCancel(controller);

      await gesture.moveBy(const Offset(20, 0));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
      expect(find.text('Butler asks for more budget'), findsOneWidget);
      expect(_location(container).queryParameters, {
        'open': 's2',
        'from': 'project:m3air:notes',
      });
      expect(find.byType(WorkConversation), findsOneWidget);
      expect(find.byType(ProjectScreen), findsNothing);
      _expectSettledCancel(controller);
    },
    variant: _ownEdges,
  );

  appTest('in-progress local drag cancels when the branch is hidden', (
    tester,
  ) async {
    final (container, _, controller) = await _open(tester);
    final gesture = await _dragOver40(tester, controller);

    await tester.tap(find.text('Chat'));
    await tester.pumpAndSettle();
    expect(_location(container).path, '/chat');
    // The offstage branch is cancelling, never dragging or committed.
    expect(controller.isBackGestureActive, isFalse);
    expect(controller.phase, isNot(PircPanePhase.back));

    await gesture.up();
    await tester.pumpAndSettle();
    expect(_location(container).path, '/chat');
    expect(find.byType(WorkConversation), findsNothing);

    // Returning to the hidden branch finishes the cancel with no navigation.
    await tester.tap(find.text('Work'));
    await tester.pumpAndSettle();
    expect(_location(container).queryParameters, {
      'open': 's2',
      'from': 'project:m3air:notes',
    });
    expect(find.byType(WorkConversation), findsOneWidget);
    expect(find.byType(ProjectScreen), findsNothing);
    _expectSettledCancel(controller);
  }, variant: _ownEdges);

  appTest(
    'in-progress local drag cancels when restoring blocks connection',
    (tester) async {
      final (container, gateway, controller) = await _open(tester);
      final gesture = await _dragOver40(tester, controller);

      final pending = Completer<ApiResponse>();
      gateway.nextCapabilities = pending;
      unawaited(container.read(connectionProvider.notifier).start());
      await tester.pump();
      await tester.pump();
      final status = container.read(connectionProvider);
      expect(status.phase, ConnectionPhase.connecting);
      expect(status.restoringSession, isTrue);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      _expectSettledCancel(controller);
      expect(_location(container).queryParameters, {
        'open': 's2',
        'from': 'project:m3air:notes',
      });
      expect(find.byType(WorkConversation), findsOneWidget);

      await gesture.up();
      await tester.pump(const Duration(milliseconds: 20));
      expect(_location(container).queryParameters, {
        'open': 's2',
        'from': 'project:m3air:notes',
      });
      expect(find.byType(WorkConversation), findsOneWidget);

      pending.complete(reply(200, capabilitiesJson()));
      await tester.pumpAndSettle();
      expect(_location(container).queryParameters, {
        'open': 's2',
        'from': 'project:m3air:notes',
      });
      expect(find.byType(WorkConversation), findsOneWidget);
      _expectSettledCancel(controller);
    },
    variant: _ownEdges,
  );

  appTest('in-progress local drag cancels when the drawer opens', (
    tester,
  ) async {
    final (container, _, controller) = await _open(tester);
    final gesture = await _dragOver40(tester, controller);

    container.read(drawerOpenProvider.notifier).open();
    await tester.pumpAndSettle();
    expect(container.read(drawerOpenProvider), isTrue);
    _expectSettledCancel(controller);

    await gesture.up();
    await tester.pumpAndSettle();
    expect(container.read(drawerOpenProvider), isTrue);
    expect(_location(container).queryParameters, {
      'open': 's2',
      'from': 'project:m3air:notes',
    });
    expect(find.byType(WorkConversation), findsOneWidget);
    expect(find.byType(ProjectScreen), findsNothing);
    _expectSettledCancel(controller);
  }, variant: _ownEdges);

  appTest('a non-Chat tab does not watch a handover-shaped open item', (
    tester,
  ) async {
    final gateway = FakeGateway();
    gateway.json['GET /api/sessions'] = (_) => {'sessions': <Object?>[]};
    gateway.json['GET /api/activity'] = (_) => {'activity': <Object?>[]};
    gateway.json['GET /api/pots'] = (_) => {'pots': <Object?>[]};
    gateway.json['GET /api/threads'] = (_) => {'threads': <Object?>[]};
    await pumpApp(
      tester,
      gateway: gateway,
      width: 375,
      location: '/work?open=handover%3Ah1',
      settle: false,
    );
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(gateway.sent('GET', '/api/handovers/h1'), isEmpty);
  });
}
