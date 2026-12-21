import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/chat/chat_data.dart';
import 'package:pirc_app/src/connection/connection.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/connection/hints.dart';
import 'package:pirc_app/src/list_ui.dart';
import 'package:pirc_app/src/router.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/work/work_data.dart';
import 'package:pirc_app/src/work/work_list_screen.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/activity_fixtures.dart';
import 'support/chat_fixtures.dart';
import 'support/harness.dart';
import 'support/work_fixtures.dart';

ChatFixture _quietChat() {
  final fixture = ChatFixture();
  for (final pot in fixture.pots) {
    pot['status'] = 'idle';
    pot['needsYou'] = 0;
  }
  return fixture;
}

ActivityFixture _quietActivity() {
  final fixture = ActivityFixture();
  for (final pot in fixture.pots) {
    pot['status'] = 'idle';
    pot['needsYou'] = 0;
  }
  return fixture;
}

class _HoldGateway extends FakeGateway {
  Completer<ApiResponse>? holdThreads;
  Completer<ApiResponse>? heldThreads;
  Completer<ApiResponse>? holdPots;
  Completer<ApiResponse>? heldPots;
  Completer<ApiResponse>? holdSessions;
  Completer<ApiResponse>? heldSessions;
  Completer<ApiResponse>? holdNextActivity;
  Completer<ApiResponse>? heldActivity;

  @override
  Future<ApiResponse> answer(ApiRequest request) async {
    if (request.method == 'GET' && request.path == '/api/threads') {
      final hold = holdThreads;
      if (hold != null) {
        holdThreads = null;
        heldThreads = hold;
        requests.add(request);
        return hold.future;
      }
    }
    if (request.method == 'GET' && request.path == '/api/pots') {
      final hold = holdPots;
      if (hold != null) {
        holdPots = null;
        heldPots = hold;
        requests.add(request);
        return hold.future;
      }
    }
    if (request.method == 'GET' && request.path == '/api/sessions') {
      final hold = holdSessions;
      if (hold != null) {
        holdSessions = null;
        heldSessions = hold;
        requests.add(request);
        return hold.future;
      }
    }
    if (request.method == 'GET' && request.path == '/api/activity') {
      final hold = holdNextActivity;
      if (hold != null) {
        holdNextActivity = null;
        heldActivity = hold;
        requests.add(request);
        return hold.future;
      }
    }
    return super.answer(request);
  }
}

Map<String, Object?> _activityPage(
  ActivityFixture fixture,
  Map<String, String> query,
) {
  final potId = query['potId'];
  final kinds = query['kind']?.split(',');
  return {
    'activity': [
      for (final row in fixture.activity)
        if ((potId == null || row['potId'] == potId) &&
            (kinds == null || kinds.contains(row['kind'])))
          row,
    ],
    'nextBefore': fixture.nextBefore,
  };
}

Future<void> _pumpUntil(
  WidgetTester tester,
  Finder finder, {
  int frames = 40,
}) async {
  for (var i = 0; i < frames && finder.evaluate().isEmpty; i++) {
    await tester.pump(const Duration(milliseconds: 10));
  }
  expect(finder, findsOneWidget);
}

Future<void> _tapPotChip(WidgetTester tester, String id) async {
  final finder = find.byKey(ValueKey('pot-filter-$id'));
  if (finder.evaluate().isEmpty) {
    await tester.scrollUntilVisible(
      finder,
      80,
      scrollable: find.descendant(
        of: find.byType(FilterChips<String?>),
        matching: find.byType(Scrollable),
      ),
    );
  }
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
}

void main() {
  group('first loads and other loads', () {
    appTest('Chat shows a static skeleton first, then a short retry never '
        'flashes the delayed spinner, while a slow retry shows it after '
        '300 ms', (tester) async {
      final fixture = _quietChat();
      final gateway = _HoldGateway();
      fixture.install(gateway);
      var fail = true;
      gateway.json['GET /api/threads'] = (_) =>
          fail ? apiError(500, 'internal') : {'threads': fixture.threads};
      final container = await pumpApp(
        tester,
        gateway: gateway,
        width: 375,
        height: 812,
        location: '/chat',
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
        reduceMotion: true,
      );
      expect(find.byType(PircListSkeleton), findsNothing);
      expect(find.text('The list could not be loaded.'), findsOneWidget);

      // A short retry: held briefly, then answered before 300 ms.
      fail = false;
      gateway.holdThreads = Completer<ApiResponse>();
      await tester.tap(find.text('Try again'));
      await tester.pump();
      expect(find.byType(PircProgress), findsNothing);
      expect(find.byKey(const ValueKey('list-skeleton-chat')), findsNothing);
      final shortHold = gateway.heldThreads!;
      gateway.heldThreads = null;
      await tester.pump(const Duration(milliseconds: 150));
      shortHold.complete(reply(200, {'threads': fixture.threads}));
      await tester.pumpAndSettle();
      expect(find.byType(ChatRow), findsWidgets);
      expect(find.byType(PircProgress), findsNothing);

      // A slow retry after another failure shows the spinner only at 300 ms.
      gateway.json['GET /api/threads'] = (_) => apiError(500, 'internal');
      container.invalidate(threadsProvider);
      await tester.pumpAndSettle();
      expect(find.text('The list could not be loaded.'), findsOneWidget);
      gateway.json['GET /api/threads'] = (_) => {'threads': fixture.threads};
      gateway.holdThreads = Completer<ApiResponse>();
      await tester.tap(find.text('Try again'));
      await tester.pump();
      expect(find.byType(PircProgress), findsNothing);
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byType(PircProgress), findsNothing);
      await tester.pump(const Duration(milliseconds: 120));
      await tester.pump();
      expect(find.byType(PircProgress), findsOneWidget);
      expect(find.byKey(const ValueKey('delayed-progress')), findsOneWidget);
      final slowHold = gateway.heldThreads!;
      gateway.heldThreads = null;
      slowHold.complete(reply(200, {'threads': fixture.threads}));
      await tester.pumpAndSettle();
      expect(find.byType(ChatRow), findsWidgets);
      expect(find.byType(PircProgress), findsNothing);
    });

    appTest('Chat refresh keeps the original list and its row keys; no '
        'skeleton or spinner replaces it', (tester) async {
      final fixture = _quietChat();
      final gateway = _HoldGateway();
      fixture.install(gateway);
      final container = await pumpApp(
        tester,
        gateway: gateway,
        width: 375,
        height: 812,
        location: '/chat',
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
        reduceMotion: true,
      );
      final row = find.byWidgetPredicate(
        (widget) => widget is ChatRow && widget.title == 'Butler',
      );
      final element = tester.element(row);
      gateway.holdPots = Completer<ApiResponse>();
      gateway.socket('/api/hints')!.push({'type': 'pots_changed'});
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(PircListSkeleton), findsNothing);
      expect(find.byType(PircProgress), findsNothing);
      expect(tester.element(row), same(element));
      final hold = gateway.heldPots!;
      gateway.heldPots = null;
      hold.complete(reply(200, {'pots': fixture.pots}));
      await tester.pumpAndSettle();
      expect(tester.element(row), same(element));
      expect(find.byType(ChatRow), findsWidgets);
      // Keep the container referenced for provider disposal on teardown.
      expect(container.read(chatQueryProvider), isEmpty);
    });

    appTest('Work shows a static skeleton on first load and only shows the '
        'spinner after 300 ms on a later read', (tester) async {
      final fixture = WorkFixture();
      final gateway = _HoldGateway();
      fixture.install(gateway);
      var fail = true;
      gateway.json['GET /api/sessions'] = (_) =>
          fail ? apiError(500, 'internal') : {'sessions': fixture.sessions};
      final container = await pumpApp(
        tester,
        gateway: gateway,
        width: 375,
        height: 812,
        location: '/work',
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
        reduceMotion: true,
      );
      expect(find.text('The list could not be loaded.'), findsOneWidget);

      fail = false;
      gateway.holdSessions = Completer<ApiResponse>();
      await tester.tap(find.text('Try again'));
      await tester.pump();
      final retrying = container.read(workListProvider);
      expect(retrying.isLoading, isTrue);
      expect(retrying.hasError, isFalse);
      expect(find.byType(PircProgress), findsNothing);
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('The list could not be loaded.'), findsNothing);
      expect(find.byType(PircProgress), findsNothing);
      await tester.pump(const Duration(milliseconds: 120));
      await tester.pump();
      expect(find.byType(PircProgress), findsOneWidget);
      final hold = gateway.heldSessions!;
      gateway.heldSessions = null;
      hold.complete(reply(200, {'sessions': fixture.sessions}));
      await tester.pumpAndSettle();
      expect(find.byType(WorkRow), findsWidgets);
      expect(find.byType(PircProgress), findsNothing);
    });

    appTest('Work first load skeleton is static before its answer', (
      tester,
    ) async {
      final fixture = WorkFixture();
      final gateway = _HoldGateway();
      fixture.install(gateway);
      gateway.holdSessions = Completer<ApiResponse>();
      final container = await pumpApp(
        tester,
        gateway: gateway,
        width: 375,
        height: 812,
        location: '/work',
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
        reduceMotion: true,
        settle: false,
      );
      for (
        var i = 0;
        i < 20 &&
            container.read(appConnectionStateProvider) !=
                AppConnectionState.online;
        i++
      ) {
        await tester.pump(const Duration(milliseconds: 10));
      }
      expect(find.byKey(const ValueKey('list-skeleton-work')), findsOneWidget);
      expect(find.byType(PircProgress), findsNothing);
      expect(tester.binding.transientCallbackCount, 0);
      final hold = gateway.heldSessions!;
      gateway.heldSessions = null;
      hold.complete(reply(200, {'sessions': fixture.sessions}));
      await tester.pumpAndSettle();
      expect(find.byType(WorkRow), findsWidgets);
    });

    appTest('Activity shows a static skeleton first and delays the spinner '
        'for a later filter load', (tester) async {
      final fixture = _quietActivity();
      final gateway = _HoldGateway();
      fixture.install(gateway);
      gateway.holdNextActivity = Completer<ApiResponse>();
      final container = await pumpApp(
        tester,
        gateway: gateway,
        width: 375,
        height: 812,
        location: '/activity',
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
        reduceMotion: true,
        settle: false,
      );
      for (
        var i = 0;
        i < 20 &&
            container.read(appConnectionStateProvider) !=
                AppConnectionState.online;
        i++
      ) {
        await tester.pump(const Duration(milliseconds: 10));
      }
      expect(
        find.byKey(const ValueKey('list-skeleton-activity')),
        findsOneWidget,
      );
      expect(find.byType(PircProgress), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      final initial = gateway.heldActivity!;
      gateway.heldActivity = null;
      initial.complete(reply(200, _activityPage(fixture, const {})));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('activity-e1')), findsOneWidget);

      // A filter is another load: no skeleton and no spinner before 300 ms.
      gateway.holdNextActivity = Completer<ApiResponse>();
      await _tapPotChip(tester, 'p-research');
      await tester.pump();
      expect(find.byType(PircProgress), findsNothing);
      expect(
        find.byKey(const ValueKey('list-skeleton-activity')),
        findsNothing,
      );
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byType(PircProgress), findsNothing);
      await tester.pump(const Duration(milliseconds: 120));
      await tester.pump();
      expect(find.byType(PircProgress), findsOneWidget);
      final filterHold = gateway.heldActivity!;
      gateway.heldActivity = null;
      filterHold.complete(
        reply(200, _activityPage(fixture, const {'potId': 'p-research'})),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('activity-e6')), findsOneWidget);
      expect(find.byKey(const ValueKey('activity-e1')), findsNothing);
    });

    appTest('Activity refresh keeps the original rows while re-reading, then '
        'merges newer rows in place', (tester) async {
      final fixture = _quietActivity();
      final gateway = _HoldGateway();
      fixture.install(gateway);
      await pumpApp(
        tester,
        gateway: gateway,
        width: 375,
        height: 2000,
        location: '/activity',
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
        reduceMotion: true,
      );
      final row = find.byKey(const ValueKey('activity-e1'));
      final element = tester.element(row);
      fixture.activity.insert(
        0,
        activityJson('e0', 'review', 'p-butler', 'Reviewed', at(10, 55)),
      );
      gateway.holdNextActivity = Completer<ApiResponse>();
      gateway.socket('/api/hints')!.push({'type': 'activity_changed'});
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(PircListSkeleton), findsNothing);
      expect(find.byType(PircProgress), findsNothing);
      expect(find.byKey(const ValueKey('activity-e0')), findsNothing);
      expect(tester.element(row), same(element));
      final hold = gateway.heldActivity!;
      gateway.heldActivity = null;
      hold.complete(reply(200, _activityPage(fixture, const {})));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('activity-e0')), findsOneWidget);
      expect(tester.element(row), same(element));
    });
  });

  group('Activity updates and filters', () {
    appTest('backfilled older rows do not float in, while a live new row '
        'does', (tester) async {
      final fixture = _quietActivity()..nextBefore = 'cursor-1';
      fixture.olderPages['cursor-1'] = {
        'activity': [
          activityJson(
            'old1',
            'review',
            'p-butler',
            'Looked at its duties',
            at(9, 0, 2),
          ),
        ],
      };
      final gateway = fixture.install();
      await pumpApp(
        tester,
        gateway: gateway,
        width: 375,
        height: 700,
        location: '/activity',
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
      );
      final scrollable = find.descendant(
        of: find.byKey(const ValueKey('activity-list')),
        matching: find.byType(Scrollable),
      );
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('activity-more')),
        300,
        scrollable: scrollable,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('activity-old1')),
        200,
        scrollable: scrollable,
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('activity-old1')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('list-motion-opacity:activity:old1')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('list-motion-offset:activity:old1')),
        findsNothing,
      );
    });

    appTest('a live new activity row on activity_changed floats in', (
      tester,
    ) async {
      final fixture = _quietActivity();
      final gateway = fixture.install();
      await pumpApp(
        tester,
        gateway: gateway,
        width: 375,
        height: 812,
        location: '/activity',
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
      );
      fixture.activity.insert(
        0,
        activityJson('live', 'review', 'p-butler', 'Just noticed', at(10, 58)),
      );
      gateway.socket('/api/hints')!.push({'type': 'activity_changed'});
      await _pumpUntil(tester, find.byKey(const ValueKey('activity-live')));
      expect(
        find.byKey(const ValueKey('list-motion-opacity:activity:live')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('list-motion-offset:activity:live')),
        findsOneWidget,
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('list-motion-opacity:activity:live')),
        findsNothing,
      );
    });

    appTest('a pushed notification is scrolled into view over standard/ease', (
      tester,
    ) async {
      final fixture = _quietActivity();
      fixture.notifications.insertAll(0, [
        for (var i = 0; i < 12; i++)
          {
            'id': 'x$i',
            'sourceKind': 'schedules',
            'condition': 'starting_soon',
            'issuerPotId': 'p-butler',
            'observations': [
              {'potId': 'p-butler', 'note': 'Note $i'},
            ],
            'state': 'open',
            'createdAt': at(10, 55),
          },
      ]);
      final gateway = fixture.install();
      await pumpApp(
        tester,
        gateway: gateway,
        width: 375,
        height: 700,
        location: '/activity?notification=n2',
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
        settle: false,
      );
      final list = find.byKey(const ValueKey('activity-list'));
      final offsets = <double>[];
      for (var i = 0; i < 80; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        if (find.byKey(const ValueKey('activity-list')).evaluate().isNotEmpty) {
          final state = tester.state<ScrollableState>(
            find.descendant(of: list, matching: find.byType(Scrollable)),
          );
          offsets.add(state.position.pixels);
        }
      }
      final row = find.text('A work finished its run');
      expect(row, findsOneWidget);
      final rect = tester.getRect(row);
      expect(rect.top, greaterThan(0));
      expect(rect.bottom, lessThan(700 - 56));
      expect(offsets.any((offset) => offset > 0), isTrue);
      expect(
        offsets.any(
          (offset) =>
              offset > 0 && offset < offsets.reduce((a, b) => a > b ? a : b),
        ),
        isTrue,
        reason: 'the reveal animates rather than jumping to the end',
      );
      await tester.pumpAndSettle();
    });

    appTest('rapid pot filter changes keep the last result when an older '
        'request answers late', (tester) async {
      final fixture = _quietActivity();
      final gateway = _HoldGateway();
      fixture.install(gateway);
      final container = await pumpApp(
        tester,
        gateway: gateway,
        width: 375,
        height: 812,
        location: '/activity',
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
        reduceMotion: true,
      );
      expect(find.byKey(const ValueKey('activity-e1')), findsOneWidget);

      final testerHold = Completer<ApiResponse>();
      gateway.holdNextActivity = testerHold;
      await _tapPotChip(tester, 'p-tester');
      await tester.pump();
      final researchHold = Completer<ApiResponse>();
      gateway.holdNextActivity = researchHold;
      await _tapPotChip(tester, 'p-research');
      await tester.pump();
      expect(
        container.read(routerProvider).state.uri.queryParameters['pot'],
        'p-research',
      );

      researchHold.complete(
        reply(200, _activityPage(fixture, const {'potId': 'p-research'})),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('activity-e6')), findsOneWidget);
      expect(find.byKey(const ValueKey('activity-e1')), findsNothing);

      testerHold.complete(
        reply(200, _activityPage(fixture, const {'potId': 'p-tester'})),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('activity-e6')), findsOneWidget);
      expect(find.byKey(const ValueKey('activity-e3')), findsNothing);
    });

    appTest('Activity pot chips use the shared chips, reveal the selected pot '
        'and keep their position when reselecting', (tester) async {
      final fixture = _quietActivity();
      for (var i = 0; i < 12; i++) {
        fixture.pots.add(
          potJson('p-extra-$i', 'Extra pot $i', color: 1 + i % 5),
        );
      }
      final gateway = fixture.install();
      await pumpApp(
        tester,
        gateway: gateway,
        width: 375,
        height: 812,
        location: '/activity?pot=p-extra-11',
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
        reduceMotion: true,
      );
      expect(find.byType(FilterChips<String?>), findsOneWidget);
      final selected = find.byKey(const ValueKey('pot-filter-p-extra-11'));
      expect(selected, findsOneWidget);
      final rect = tester.getRect(selected);
      expect(rect.left, greaterThanOrEqualTo(0));
      expect(rect.right, lessThanOrEqualTo(375));
      final scroll = tester.state<ScrollableState>(
        find.descendant(
          of: find.byType(FilterChips<String?>),
          matching: find.byType(Scrollable),
        ),
      );
      final before = scroll.position.pixels;
      await tester.tap(selected);
      await tester.pumpAndSettle();
      expect(scroll.position.pixels, before);
      expect(tester.getRect(selected).left, closeTo(rect.left, 0.5));
    });
  });

  group('lazy lists', () {
    appTest('a thousand Chat rows build only the visible window', (
      tester,
    ) async {
      final fixture = ChatFixture()
        ..pots.clear()
        ..threads.clear();
      for (var i = 0; i < 1000; i++) {
        final id = 'p-$i';
        fixture.pots.add(potJson(id, 'Pot $i'));
        fixture.threads.add(
          threadJson(
            't-$i',
            pots: [id],
            updatedAt: at(10) - i * 1000,
            last: lastJson('Line $i', at(10) - i * 1000, authorId: id),
          ),
        );
      }
      final builds = <String, int>{};
      debugOnRebuildDirtyWidget = (element, _) {
        final name = element.widget.runtimeType.toString();
        builds[name] = (builds[name] ?? 0) + 1;
      };
      try {
        await pumpApp(
          tester,
          gateway: fixture.install(),
          width: 375,
          height: 812,
          location: '/chat',
          overrides: [clockProvider.overrideWithValue(() => fixedNow)],
          reduceMotion: true,
        );
      } finally {
        debugOnRebuildDirtyWidget = null;
      }
      expect(find.byType(ChatRow), findsWidgets);
      expect(find.byType(ChatRow).evaluate().length, lessThan(50));
      expect(builds['ChatEntryRow'] ?? 0, lessThan(50));
    });

    appTest('a thousand Work rows build only the visible window', (
      tester,
    ) async {
      final fixture = WorkFixture()
        ..sessions = [
          for (var i = 0; i < 1000; i++)
            sessionJson('s-$i', 'Work $i', updatedAt: at(10) - i * 1000),
        ];
      final builds = <String, int>{};
      debugOnRebuildDirtyWidget = (element, _) {
        final name = element.widget.runtimeType.toString();
        builds[name] = (builds[name] ?? 0) + 1;
      };
      try {
        await pumpApp(
          tester,
          gateway: fixture.install(),
          width: 375,
          height: 812,
          location: '/work',
          overrides: [clockProvider.overrideWithValue(() => fixedNow)],
          reduceMotion: true,
        );
      } finally {
        debugOnRebuildDirtyWidget = null;
      }
      expect(find.byType(WorkRow), findsWidgets);
      expect(find.byType(WorkRow).evaluate().length, lessThan(50));
      expect(builds['WorkRow'] ?? 0, lessThan(50));
    });

    appTest('a thousand Activity rows build only the visible window and keep '
        'their keys', (tester) async {
      final fixture = _quietActivity();
      fixture.activity = [
        for (var i = 0; i < 1000; i++)
          activityJson(
            'a$i',
            'review',
            'p-butler',
            'Activity line $i',
            at(10) - i * 1000,
          ),
      ];
      final builds = <String, int>{};
      debugOnRebuildDirtyWidget = (element, _) {
        final name = element.widget.runtimeType.toString();
        builds[name] = (builds[name] ?? 0) + 1;
      };
      try {
        await pumpApp(
          tester,
          gateway: fixture.install(),
          width: 375,
          height: 812,
          location: '/activity',
          overrides: [clockProvider.overrideWithValue(() => fixedNow)],
          reduceMotion: true,
        );
      } finally {
        debugOnRebuildDirtyWidget = null;
      }
      expect(find.byType(LogRow), findsWidgets);
      expect(find.byType(LogRow).evaluate().length, lessThan(50));
      expect(builds['LogRow'] ?? 0, lessThan(50));
      expect(find.byKey(const ValueKey('activity-a0')), findsOneWidget);
    });

    appTest('Activity rows arriving with a hint-socket reconnect do not float '
        'in', (tester) async {
      final fixture = _quietActivity();
      final gateway = fixture.install();
      final container = await pumpApp(
        tester,
        gateway: gateway,
        width: 375,
        height: 812,
        location: '/activity',
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
      );
      expect(find.byKey(const ValueKey('activity-e1')), findsOneWidget);
      fixture.activity.insert(
        0,
        activityJson(
          'after',
          'review',
          'p-butler',
          'After reconnect',
          at(10, 59),
        ),
      );
      gateway.socket('/api/hints')!.serverClose(4400);
      await tester.pump();
      await tester.pump();
      expect(
        container.read(appConnectionStateProvider),
        AppConnectionState.reconnecting,
      );
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      await _pumpUntil(tester, find.byKey(const ValueKey('activity-after')));
      expect(
        find.byKey(const ValueKey('list-motion-opacity:activity:after')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('list-motion-offset:activity:after')),
        findsNothing,
      );

      fixture.activity.insert(
        0,
        activityJson('live', 'review', 'p-butler', 'Live later', at(10, 58)),
      );
      gateway.socket('/api/hints')!.push({'type': 'activity_changed'});
      await _pumpUntil(tester, find.byKey(const ValueKey('activity-live')));
      expect(
        find.byKey(const ValueKey('list-motion-opacity:activity:live')),
        findsOneWidget,
      );
      await tester.pumpAndSettle();
    });

    appTest('a 1000-row filter settles off-screen exits and entries in one '
        'pass without pending timers or replay when scrolling later', (
      tester,
    ) async {
      final fixture = ChatFixture()
        ..pots.clear()
        ..threads.clear();
      for (var i = 0; i < 1000; i++) {
        final id = 'p-$i';
        fixture.pots.add(potJson(id, 'Pot $i'));
        final time = i == 0 ? at(10, 59) : at(10) - i * 1000;
        fixture.threads.add(
          threadJson(
            't-$i',
            pots: [id],
            unread: i == 0 ? 2 : 0,
            updatedAt: time,
            last: lastJson('Line $i', time, authorId: id),
          ),
        );
      }
      final gateway = fixture.install();
      await pumpApp(
        tester,
        gateway: gateway,
        width: 375,
        height: 812,
        location: '/chat',
        saved: Saved(
          prefs: {
            PrefKeys.gatewayUrl: 'https://gateway.test/',
            PrefKeys.idleMotion: false,
          },
        ),
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
      );
      final dynamic list = tester.state(find.byType(PircAnimatedList));
      expect(list.debugRowCount, 1000);

      final unread = find.descendant(
        of: find.byType(FilterChips<ChatFilter>),
        matching: find.text('Unread'),
      );
      await tester.tap(unread);
      await tester.pump();
      expect(list.debugRowCount, 1000);
      expect(
        find.byKey(const ValueKey('list-motion-opacity:pot:p-1')),
        findsOneWidget,
      );
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pump();
      expect(list.debugRowCount, 1);
      expect(
        find.byKey(const ValueKey('list-motion-opacity:pot:p-1')),
        findsNothing,
      );
      await tester.pumpAndSettle();
      expect(tester.binding.transientCallbackCount, 0);
      expect(tester.binding.hasScheduledFrame, isFalse);

      // Clearing brings all 999 rows back; their off-screen enter deadlines
      // settle in one pass and do not replay when scrolled into view later.
      final all = find.descendant(
        of: find.byType(FilterChips<ChatFilter>),
        matching: find.text('All'),
      );
      await tester.tap(all);
      await tester.pump();
      expect(list.debugRowCount, 1000);
      await tester.pump(const Duration(milliseconds: 75));
      expect(
        find.byKey(const ValueKey('list-motion-opacity:pot:p-1')),
        findsOneWidget,
      );
      await tester.pump(const Duration(milliseconds: 75));
      await tester.pump();
      expect(list.debugRowCount, 1000);
      await tester.pumpAndSettle();
      expect(tester.binding.transientCallbackCount, 0);
      expect(tester.binding.hasScheduledFrame, isFalse);

      final scroll = tester.state<ScrollableState>(
        find.descendant(
          of: find.byKey(const ValueKey('chat-list')),
          matching: find.byType(Scrollable),
        ),
      );
      scroll.position.jumpTo(scroll.position.maxScrollExtent);
      await tester.pump();
      expect(
        find.byKey(const ValueKey('list-motion-opacity:pot:p-999')),
        findsNothing,
      );
      expect(
        find.byWidgetPredicate(
          (widget) => widget is ChatRow && widget.title == 'Pot 999',
        ),
        findsOneWidget,
      );
      await disposeApp(tester);
      expect(tester.binding.transientCallbackCount, 0);
      expect(tester.binding.hasScheduledFrame, isFalse);
    });

    appTest('a thousand Activity rows stay lazy while a deep notification '
        'is scrolled into view', (tester) async {
      final fixture = _quietActivity();
      fixture.notifications = [
        for (var i = 0; i < 60; i++)
          {
            'id': 'x$i',
            'eventId': 'evx$i',
            'sourceKind': 'schedules',
            'condition': 'starting_soon',
            'issuerPotId': 'p-butler',
            'observations': [
              {
                'potId': 'p-butler',
                'potName': 'Butler',
                'note': 'Note $i',
                'createdAt': at(10, 55),
              },
            ],
            'state': 'open',
            'createdAt': at(10, 55),
            'updatedAt': at(10, 55),
          },
        {
          'id': 'target',
          'eventId': 'ev-target',
          'sourceKind': 'session',
          'sourceRef': 's-ipad',
          'condition': 'run_finished',
          'issuerPotId': 'p-butler',
          'observations': [
            {
              'potId': 'p-butler',
              'potName': 'Butler',
              'note': 'The deep notice',
              'createdAt': at(10, 50),
            },
          ],
          'state': 'read',
          'createdAt': at(10, 50),
          'updatedAt': at(10, 50),
        },
      ];
      fixture.activity = [
        for (var i = 0; i < 1000; i++)
          activityJson(
            'a$i',
            'review',
            'p-butler',
            'Activity line $i',
            at(10) - i * 1000,
          ),
      ];
      final builds = <String, int>{};
      debugOnRebuildDirtyWidget = (element, _) {
        final name = element.widget.runtimeType.toString();
        builds[name] = (builds[name] ?? 0) + 1;
      };
      try {
        await pumpApp(
          tester,
          gateway: fixture.install(),
          width: 375,
          height: 700,
          location: '/activity?notification=target',
          overrides: [clockProvider.overrideWithValue(() => fixedNow)],
          reduceMotion: true,
        );
      } finally {
        debugOnRebuildDirtyWidget = null;
      }
      final notice = find.text('A work finished its run');
      expect(notice, findsOneWidget);
      final rect = tester.getRect(notice);
      expect(rect.top, greaterThan(0));
      expect(rect.bottom, lessThan(700 - 56));
      expect(find.byType(LogRow).evaluate().length, lessThan(100));
      expect(builds['LogRow'] ?? 0, lessThan(100));
    });
  });
}
