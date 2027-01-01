import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/chat/group_conversation_screen.dart';
import 'package:pirc_app/src/chat/group_info_screen.dart';
import 'package:pirc_app/src/connection/connection.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/router.dart';
import 'package:pirc_app/src/shell/app_drawer.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/chat_fixtures.dart';
import 'support/harness.dart';
import 'support/work_fixtures.dart';

/// The app's own drags from the edge. Android keeps the edges of the screen to
/// its Back gesture; a phone's browser elsewhere does not.
final _ownEdges = TargetPlatformVariant.only(TargetPlatform.iOS);

const _group = '/chat?open=t-mobile';
const _info = '/chat?open=t-mobile&side=group-info';

class _GuardGateway extends FakeGateway {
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

Uri _location(ProviderContainer container) =>
    container.read(routerProvider).routeInformationProvider.value.uri;

Future<(_GuardGateway, ProviderContainer)> _pumpGroup(
  WidgetTester tester, {
  String location = _info,
  double width = 700,
  double height = 900,
  bool reduceMotion = true,
}) async {
  final fixture = GroupFixture();
  final gateway = _GuardGateway();
  fixture.install(gateway);
  // A pending budget request opens a root modal sheet over the tab.
  gateway.json['GET /api/budget-requests/b1'] = (_) => {
    'budgetRequest': {
      'id': 'b1',
      'potId': 'p-butler',
      'window': 'month',
      'amountMicros': 10000000,
      'reason': 'Two more comparison runs',
      'state': 'pending',
      'createdAt': at(10, 50),
    },
  };
  // Second group target for a side pane replacement while dragging.
  final trip = fixture.threads.firstWhere((t) => t['id'] == 't-trip');
  gateway.json['GET /api/threads/t-trip'] = (_) => {'thread': trip};
  gateway.json['GET /api/threads/t-trip/messages'] = (_) => {
    'messages': <Object?>[],
  };
  gateway.json['POST /api/threads/t-trip/read'] = (_) => <String, Object?>{};
  final container = await pumpApp(
    tester,
    gateway: gateway,
    width: width,
    height: height,
    location: location,
    reduceMotion: reduceMotion,
    overrides: [clockProvider.overrideWithValue(() => fixedNow)],
  );
  return (gateway, container);
}

Future<TestGesture> _startSideDrag(WidgetTester tester) async {
  final side = tester.getRect(find.byType(GroupInfoScreen));
  expect(side.width, closeTo(440, 0.5));
  final gesture = await tester.startGesture(side.center);
  await gesture.moveBy(const Offset(240, 0));
  await tester.pump();
  return gesture;
}

double sideLeft(WidgetTester tester) =>
    tester.getRect(find.byType(GroupInfoScreen)).left;

void main() {
  appTest('a root modal opening during a side drag makes it stale and the '
      'release cannot dismiss under the sheet', (tester) async {
    final (_, container) = await _pumpGroup(tester);
    expect(sideLeft(tester), closeTo(260, 0.5));
    final gesture = await _startSideDrag(tester);
    expect(sideLeft(tester), greaterThan(400));

    container
        .read(routerProvider)
        .go('/chat?open=t-mobile&side=group-info&budget=b1');
    await tester.pumpAndSettle();
    expect(find.text('Butler asks for more budget'), findsOneWidget);
    // The drag is cancelled while the pointer is still down.
    expect(sideLeft(tester), closeTo(260, 0.5));

    await gesture.moveBy(const Offset(40, 0));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(find.text('Butler asks for more budget'), findsOneWidget);
    expect(_location(container).queryParameters, {
      'open': 't-mobile',
      'side': 'group-info',
    });
    expect(find.byType(GroupInfoScreen), findsOneWidget);
  });

  appTest(
    'IME and editable focus reject a side drag and cancel one in flight',
    (tester) async {
      final (_, container) = await _pumpGroup(tester);
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      addTearDown(() => tester.view.viewInsets = FakeViewPadding.zero);
      await tester.pumpAndSettle();

      // With the keyboard open, a drag cannot start.
      final blocked = await tester.startGesture(
        tester.getRect(find.byType(GroupInfoScreen)).center,
      );
      await blocked.moveBy(const Offset(240, 0));
      await tester.pump();
      expect(sideLeft(tester), closeTo(260, 0.5));
      await blocked.up();
      await tester.pumpAndSettle();
      expect(_location(container).queryParameters, {
        'open': 't-mobile',
        'side': 'group-info',
      });

      tester.view.viewInsets = FakeViewPadding.zero;
      await tester.pumpAndSettle();
      final gesture = await _startSideDrag(tester);
      expect(sideLeft(tester), greaterThan(400));
      // The keyboard opening mid-drag cancels it without dismissing.
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pumpAndSettle();
      expect(sideLeft(tester), closeTo(260, 0.5));
      await gesture.moveBy(const Offset(40, 0));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
      expect(_location(container).queryParameters, {
        'open': 't-mobile',
        'side': 'group-info',
      });
      expect(find.byType(GroupInfoScreen), findsOneWidget);
    },
  );

  appTest('a blocked connection restore rejects and cancels a side drag', (
    tester,
  ) async {
    final (gateway, container) = await _pumpGroup(tester);
    final gesture = await _startSideDrag(tester);
    expect(sideLeft(tester), greaterThan(400));

    final pending = Completer<ApiResponse>();
    gateway.nextCapabilities = pending;
    unawaited(container.read(connectionProvider.notifier).start());
    await tester.pump();
    await tester.pump();
    expect(container.read(connectionProvider).restoringSession, isTrue);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(sideLeft(tester), closeTo(260, 0.5));

    await gesture.moveBy(const Offset(40, 0));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(_location(container).queryParameters, {
      'open': 't-mobile',
      'side': 'group-info',
    });

    pending.complete(reply(200, capabilitiesJson()));
    await tester.pumpAndSettle();
    expect(_location(container).queryParameters, {
      'open': 't-mobile',
      'side': 'group-info',
    });
    expect(find.byType(GroupInfoScreen), findsOneWidget);
  });

  appTest('opening the drawer cancels a side drag and keeps the side target', (
    tester,
  ) async {
    final (_, container) = await _pumpGroup(tester);
    final gesture = await _startSideDrag(tester);
    expect(sideLeft(tester), greaterThan(400));

    container.read(drawerOpenProvider.notifier).open();
    await tester.pumpAndSettle();
    // The tablet drawer opens over the stationary page; the side rests open
    // at its current position instead of staying dragged.
    expect(sideLeft(tester), closeTo(260, 0.5));

    await gesture.moveBy(const Offset(40, 0));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(container.read(drawerOpenProvider), isTrue);
    expect(_location(container).queryParameters, {
      'open': 't-mobile',
      'side': 'group-info',
    });
    expect(sideLeft(tester), closeTo(260, 0.5));
  });

  appTest('system Back during a side drag closes the pane once and release '
      'does not dismiss again', (tester) async {
    final (_, container) = await _pumpGroup(tester);
    final gesture = await _startSideDrag(tester);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(_location(container).toString(), _group);
    expect(find.byType(GroupInfoScreen), findsNothing);
    expect(find.byType(GroupConversationScreen), findsOneWidget);

    await gesture.moveBy(const Offset(40, 0));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(_location(container).toString(), _group);
    expect(find.byType(GroupInfoScreen), findsNothing);
    expect(find.byType(GroupConversationScreen), findsOneWidget);
  });

  appTest('replacing the side target while dragging cancels against the new '
      'target and release cannot dismiss it', (tester) async {
    final (_, container) = await _pumpGroup(tester);
    final gesture = await _startSideDrag(tester);
    expect(sideLeft(tester), greaterThan(400));

    container.read(routerProvider).go('/chat?open=t-trip&side=group-info');
    await tester.pumpAndSettle();
    expect(_location(container).queryParameters, {
      'open': 't-trip',
      'side': 'group-info',
    });
    expect(find.byType(GroupInfoScreen), findsOneWidget);
    expect(sideLeft(tester), closeTo(260, 0.5));

    await gesture.moveBy(const Offset(40, 0));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(_location(container).queryParameters, {
      'open': 't-trip',
      'side': 'group-info',
    });
    expect(find.byType(GroupInfoScreen), findsOneWidget);
  });

  appTest('resizing inside the same portrait layout cancels a side drag', (
    tester,
  ) async {
    final (_, container) = await _pumpGroup(tester);
    final gesture = await _startSideDrag(tester);
    expect(sideLeft(tester), greaterThan(400));

    tester.view.physicalSize = const Size(760, 900);
    await tester.pumpAndSettle();
    expect(sideLeft(tester), closeTo(320, 0.5));

    await gesture.moveBy(const Offset(40, 0));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(_location(container).queryParameters, {
      'open': 't-mobile',
      'side': 'group-info',
    });
    expect(sideLeft(tester), closeTo(320, 0.5));
  });

  appTest('the dismiss callback rechecks a sheet, the drawer and a new '
      'target at commit', (tester) async {
    final (_, container) = await _pumpGroup(tester);
    final initial = tester.widget<AdaptiveScaffold>(
      find.byType(AdaptiveScaffold),
    );
    final stale = initial.onSideDismiss!;

    // A sheet above the tab owns the release.
    container
        .read(routerProvider)
        .go('/chat?open=t-mobile&side=group-info&budget=b1');
    await tester.pumpAndSettle();
    expect(find.text('Butler asks for more budget'), findsOneWidget);
    stale();
    await tester.pumpAndSettle();
    expect(find.text('Butler asks for more budget'), findsOneWidget);
    expect(_location(container).queryParameters, {
      'open': 't-mobile',
      'side': 'group-info',
    });
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(_location(container).queryParameters, {
      'open': 't-mobile',
      'side': 'group-info',
    });

    // The drawer owns the release.
    container.read(drawerOpenProvider.notifier).open();
    await tester.pumpAndSettle();
    stale();
    await tester.pumpAndSettle();
    expect(container.read(drawerOpenProvider), isTrue);
    expect(_location(container).queryParameters, {
      'open': 't-mobile',
      'side': 'group-info',
    });
    container.read(drawerOpenProvider.notifier).close();
    await tester.pumpAndSettle();

    // A callback captured for the old target cannot dismiss the new target.
    container.read(routerProvider).go('/chat?open=t-trip&side=group-info');
    await tester.pumpAndSettle();
    stale();
    await tester.pumpAndSettle();
    expect(_location(container).queryParameters, {
      'open': 't-trip',
      'side': 'group-info',
    });
    expect(find.byType(GroupInfoScreen), findsOneWidget);
  });

  appTest('direction and edge conflicts: rail and list-edge rightward drags '
      'dismiss only the side; leftward drags do nothing', (tester) async {
    final (_, container) = await _pumpGroup(tester);
    // Rightward from the rail while the side is open dismisses the side once
    // and does not open the drawer or switch tabs.
    final railDrag = await tester.startGesture(const Offset(10, 450));
    await railDrag.moveBy(const Offset(240, 0));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await railDrag.up();
    await tester.pumpAndSettle();
    expect(_location(container).toString(), _group);
    expect(container.read(drawerOpenProvider), isFalse);
    expect(find.byType(GroupInfoScreen), findsNothing);

    container.read(routerProvider).go(_info);
    await tester.pumpAndSettle();
    expect(find.byType(GroupInfoScreen), findsOneWidget);

    // Leftward from the rail and from the left edge of the list must not
    // dismiss the side or open the drawer.
    for (final start in [const Offset(10, 450), const Offset(90, 450)]) {
      final left = await tester.startGesture(start);
      await left.moveBy(const Offset(-140, 0));
      await tester.pump();
      await left.up();
      await tester.pumpAndSettle();
      expect(sideLeft(tester), closeTo(260, 0.5));
      expect(_location(container).queryParameters, {
        'open': 't-mobile',
        'side': 'group-info',
      });
      expect(container.read(drawerOpenProvider), isFalse);
    }

    // Rightward from the list edge (the drawer edge) dismisses only the side.
    final edge = await tester.startGesture(const Offset(90, 450));
    await edge.moveBy(const Offset(240, 0));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await edge.up();
    await tester.pumpAndSettle();
    expect(_location(container).toString(), _group);
    expect(container.read(drawerOpenProvider), isFalse);
    expect(find.byType(GroupInfoScreen), findsNothing);
  }, variant: _ownEdges);
}
