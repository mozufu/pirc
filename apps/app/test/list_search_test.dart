import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/chat/chat_data.dart';
import 'package:pirc_app/src/chat/chat_list_screen.dart';
import 'package:pirc_app/src/connection/connection.dart';
import 'package:pirc_app/src/connection/hints.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/work/work_data.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/chat_fixtures.dart';
import 'support/harness.dart';
import 'support/updates_fixture.dart';
import 'support/work_fixtures.dart';

ChatFixture _quietChat() {
  final fixture = ChatFixture();
  for (final pot in fixture.pots) {
    pot['status'] = 'idle';
    pot['needsYou'] = 0;
  }
  return fixture;
}

Future<ProviderContainer> _pumpChat(
  WidgetTester tester,
  ChatFixture fixture, {
  double width = 375,
  double height = 812,
  Saved? saved,
  bool reduceMotion = false,
}) => pumpApp(
  tester,
  gateway: fixture.install(),
  width: width,
  height: height,
  location: '/chat',
  saved: saved,
  reduceMotion: reduceMotion,
  overrides: [clockProvider.overrideWithValue(() => fixedNow)],
);

Future<ProviderContainer> _pumpWork(
  WidgetTester tester,
  WorkFixture fixture, {
  double width = 375,
  double height = 812,
  Saved? saved,
  bool reduceMotion = false,
}) => pumpApp(
  tester,
  gateway: fixture.install(),
  width: width,
  height: height,
  location: '/work',
  saved: saved,
  reduceMotion: reduceMotion,
  overrides: [clockProvider.overrideWithValue(() => fixedNow)],
);

Future<void> _tapChip<T>(WidgetTester tester, String label) async {
  final list = find.byType(FilterChips<T>);
  await tester.drag(list, const Offset(500, 0));
  await tester.pumpAndSettle();
  final chip = find.descendant(of: list, matching: find.text(label));
  await tester.dragUntilVisible(chip, list, const Offset(-80, 0));
  await tester.tap(chip);
}

Finder _chatRow(String title) => find.byWidgetPredicate(
  (widget) => widget is ChatRow && widget.title == title,
);

Finder _chatListScrollable() => find.descendant(
  of: find.byKey(const ValueKey('chat-list')),
  matching: find.byType(Scrollable),
);

void main() {
  appTest('a filter chip takes a touch over 44 of height', (tester) async {
    await pumpApp(
      tester,
      gateway: ConversationFixture().install(),
      width: 375,
      location: '/chat',
      reduceMotion: true,
    );
    final strip = tester.getRect(find.byType(FilterChips<ChatFilter>));
    expect(strip.height, 44);
    final chips = tester.widget<FilterChips<ChatFilter>>(
      find.byType(FilterChips<ChatFilter>),
    );
    final label = find.descendant(
      of: find.byType(FilterChips<ChatFilter>),
      matching: find.text(chips.items[1].label),
    );
    // Under the chip, which is 34 high at the top of the strip.
    await tester.tapAt(Offset(tester.getCenter(label).dx, strip.bottom - 1));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<FilterChips<ChatFilter>>(find.byType(FilterChips<ChatFilter>))
          .selected,
      chips.items[1].value,
    );
  });

  group('search field motion', () {
    appTest('Chat moves the same field up, hides the title and restores on '
        'cancel', (tester) async {
      final container = await _pumpChat(tester, _quietChat());
      final field = find.byKey(const ValueKey('list-search-field'));
      expect(field, findsOneWidget);
      final fieldElement = tester.element(field);
      final chips = find.byType(FilterChips<ChatFilter>);
      final topBefore = tester.getRect(field).top;
      final chipsBefore = tester.getRect(chips).top;
      expect(topBefore, 64);
      expect(chipsBefore, 116);
      final titleOpacity = find.byKey(const ValueKey('search-title-opacity'));
      expect(tester.widget<Opacity>(titleOpacity).opacity, 1);
      expect(find.byKey(const ValueKey('search-cancel')), findsNothing);

      await tester.tap(field);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 125));
      final topMid = tester.getRect(field).top;
      expect(topMid, lessThan(topBefore));
      expect(topMid, greaterThan(6));
      final titleMid = tester.widget<Opacity>(titleOpacity).opacity;
      expect(titleMid, greaterThan(0));
      expect(titleMid, lessThan(1));
      expect(find.byKey(const ValueKey('search-cancel')), findsOneWidget);
      final editable = tester.widget<EditableText>(
        find.descendant(of: field, matching: find.byType(EditableText)),
      );
      expect(editable.focusNode.hasFocus, isTrue);

      await tester.pump(const Duration(milliseconds: 150));
      expect(tester.getRect(field).top, closeTo(6, 0.5));
      expect(tester.element(field), same(fieldElement));
      expect(tester.widget<Opacity>(titleOpacity).opacity, 0);
      expect(tester.getRect(chips).top, closeTo(chipsBefore - 58, 0.5));

      await tester.enterText(field, 'hotel');
      await tester.pumpAndSettle();
      expect(
        [
          for (final row in tester.widgetList<ChatRow>(
            find.descendant(
              of: find.byType(ChatListScreen),
              matching: find.byType(ChatRow),
            ),
          ))
            row.title,
        ],
        ['Trip plan'],
      );
      expect(tester.widget<TextField>(field).decoration?.suffixIcon, isNotNull);

      await tester.tap(find.byKey(const ValueKey('search-cancel')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 125));
      expect(tester.getRect(field).top, greaterThan(6));
      expect(tester.getRect(field).top, lessThan(topBefore));
      expect(
        tester
            .widget<EditableText>(
              find.descendant(of: field, matching: find.byType(EditableText)),
            )
            .focusNode
            .hasFocus,
        isFalse,
      );
      await tester.pump(const Duration(milliseconds: 150));
      expect(tester.getRect(field).top, closeTo(topBefore, 0.5));
      expect(tester.getRect(chips).top, closeTo(chipsBefore, 0.5));
      expect(tester.widget<Opacity>(titleOpacity).opacity, 1);
      expect(find.byKey(const ValueKey('search-cancel')), findsNothing);
      expect(_chatRow('Trip plan'), findsOneWidget);
      expect(_chatRow('Butler'), findsOneWidget);
      expect(container.read(chatQueryProvider), isEmpty);
    });

    appTest('search and filter rhythm keeps 8 px around the field and 12-16 '
        'px before the first list item', (tester) async {
      for (final work in [false, true]) {
        await (work
            ? _pumpWork(tester, WorkFixture())
            : _pumpChat(tester, _quietChat()));
        final field = find.byKey(const ValueKey('list-search-field'));
        final chips = find.byWidgetPredicate((w) => w is FilterChips);
        final chipPill = find
            .descendant(
              of: chips,
              matching: find.byWidgetPredicate(
                (w) => w is Material && w.shape is StadiumBorder,
              ),
            )
            .first;
        final firstItem = work
            ? find
                  .ancestor(
                    of: find.text('pirc mobile').first,
                    matching: find.byType(InkWell),
                  )
                  .first
            : _chatRow('Tester');

        void expectRhythm(bool active) {
          final reason = 'work=$work active=$active';
          final fieldRect = tester.getRect(field);
          final pillRect = tester.getRect(chipPill);
          final itemRect = tester.getRect(firstItem);
          expect(
            fieldRect.height,
            greaterThanOrEqualTo(PircSize.touchTargetMin),
            reason: reason,
          );
          expect(
            pillRect.top - fieldRect.bottom,
            closeTo(8, 0.6),
            reason: reason,
          );
          expect(
            itemRect.top - pillRect.bottom,
            inInclusiveRange(12, 16),
            reason: reason,
          );
        }

        expectRhythm(false);
        await tester.tap(field);
        await tester.pumpAndSettle();
        expectRhythm(true);
        await tester.tap(find.byKey(const ValueKey('search-cancel')));
        await tester.pumpAndSettle();
        expectRhythm(false);
      }
    });

    appTest('Work uses the same motion and cancel restores its filter and '
        'items', (tester) async {
      final container = await _pumpWork(tester, WorkFixture());
      final field = find.byKey(const ValueKey('list-search-field'));
      final topBefore = tester.getRect(field).top;
      await _tapChip<WorkFilter>(tester, 'Running');
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Fix the login keyboard', findRichText: true),
        findsOneWidget,
      );
      expect(
        find.textContaining('Weekend trip budget', findRichText: true),
        findsNothing,
      );

      await tester.tap(field);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 125));
      final topMid = tester.getRect(field).top;
      expect(topMid, lessThan(topBefore));
      expect(topMid, greaterThan(6));
      await tester.pump(const Duration(milliseconds: 150));
      expect(tester.getRect(field).top, closeTo(6, 0.5));

      await tester.enterText(field, 'travel');
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Weekend trip budget', findRichText: true),
        findsNothing,
      );
      expect(find.text('Nothing here.'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('search-cancel')));
      await tester.pumpAndSettle();
      expect(container.read(workFilterProvider), WorkFilter.running);
      expect(container.read(workQueryProvider), isEmpty);
      expect(tester.getRect(field).top, closeTo(topBefore, 0.5));
      expect(
        find.textContaining('Fix the login keyboard', findRichText: true),
        findsOneWidget,
      );
      expect(
        find.textContaining('Add iPad keyboard tests', findRichText: true),
        findsOneWidget,
      );
      expect(
        find.textContaining('Weekend trip budget', findRichText: true),
        findsNothing,
      );
    });

    appTest('clear keeps the field active, resets the filter snapshot and '
        'focus stays in the field', (tester) async {
      final container = await _pumpChat(tester, _quietChat());
      final field = find.byKey(const ValueKey('list-search-field'));
      await tester.tap(field);
      await tester.pumpAndSettle();
      await _tapChip<ChatFilter>(tester, 'Groups');
      await tester.pump();
      await tester.enterText(field, 'hotel');
      await tester.pumpAndSettle();
      expect(_chatRow('Trip plan'), findsOneWidget);
      expect(_chatRow('Butler'), findsNothing);

      await tester.tap(find.byKey(const ValueKey('search-clear')));
      await tester.pumpAndSettle();
      expect(container.read(chatFilterProvider), ChatFilter.all);
      expect(container.read(chatQueryProvider), isEmpty);
      expect(tester.getRect(field).top, closeTo(6, 0.5));
      expect(
        tester
            .widget<EditableText>(
              find.descendant(of: field, matching: find.byType(EditableText)),
            )
            .focusNode
            .hasFocus,
        isTrue,
      );
      expect(_chatRow('Butler'), findsOneWidget);
      expect(_chatRow('Trip plan'), findsOneWidget);
    });

    appTest('Chat cancel restores the scroll offset and the original filter '
        'after filtering and querying', (tester) async {
      final fixture = _quietChat();
      for (var i = 0; i < 6; i++) {
        fixture.pots.add(potJson('p-extra-$i', 'Extra pot $i'));
        fixture.threads.add(
          threadJson(
            't-extra-$i',
            pots: ['p-extra-$i'],
            updatedAt: at(8, i),
            last: lastJson('Old line $i', at(8, i), authorId: 'p-extra-$i'),
          ),
        );
      }
      final container = await _pumpChat(tester, fixture, height: 420);
      final scrollable = tester.state<ScrollableState>(_chatListScrollable());
      await tester.drag(
        find.byKey(const ValueKey('chat-list')),
        const Offset(0, -240),
      );
      await tester.pumpAndSettle();
      final saved = scrollable.position.pixels;
      expect(saved, greaterThan(0));

      final field = find.byKey(const ValueKey('list-search-field'));
      await tester.tap(field);
      await tester.pumpAndSettle();
      await _tapChip<ChatFilter>(tester, 'Unread');
      await tester.pump();
      await tester.enterText(field, 'hotel');
      await tester.pumpAndSettle();
      expect(find.text('No chats here.'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('search-cancel')));
      await tester.pumpAndSettle();
      expect(container.read(chatFilterProvider), ChatFilter.all);
      expect(container.read(chatQueryProvider), isEmpty);
      expect(_chatRow('Butler'), findsOneWidget);
      final restored = tester
          .state<ScrollableState>(_chatListScrollable())
          .position
          .pixels;
      expect(restored, closeTo(saved, 1));
    });

    appTest('reduced motion snaps the field up and fades the title over 150 ms '
        'linear; off is immediate', (tester) async {
      await _pumpChat(tester, _quietChat(), reduceMotion: true);
      final field = find.byKey(const ValueKey('list-search-field'));
      final topBefore = tester.getRect(field).top;
      final titleOpacity = find.byKey(const ValueKey('search-title-opacity'));
      await tester.tap(field);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      expect(tester.getRect(field).top, closeTo(6, 0.5));
      await tester.pump(const Duration(milliseconds: 67));
      final mid = tester.widget<Opacity>(titleOpacity).opacity;
      expect(mid, greaterThan(0));
      expect(mid, lessThan(1));
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.widget<Opacity>(titleOpacity).opacity, 0);

      await _pumpChat(
        tester,
        _quietChat(),
        saved: Saved(
          prefs: {
            PrefKeys.gatewayUrl: 'https://gateway.test/',
            PrefKeys.motion: 'off',
          },
        ),
      );
      final fieldOff = find.byKey(const ValueKey('list-search-field'));
      await tester.tap(fieldOff);
      await tester.pump();
      expect(tester.getRect(fieldOff).top, closeTo(6, 0.5));
      expect(tester.widget<Opacity>(titleOpacity).opacity, 0);
      await tester.tap(find.byKey(const ValueKey('search-cancel')));
      await tester.pump();
      expect(tester.getRect(fieldOff).top, closeTo(topBefore, 0.5));
      expect(tester.widget<Opacity>(titleOpacity).opacity, 1);
      expect(find.byKey(const ValueKey('search-cancel')), findsNothing);
    });
  });

  group('filter transitions', () {
    appTest('Chat keeps common rows and keys and animates only entering and '
        'leaving rows over fast', (tester) async {
      await _pumpChat(tester, _quietChat());
      final testerElement = tester.element(_chatRow('Tester'));
      final mobileElement = tester.element(_chatRow('Mobile team'));
      expect(
        find.byKey(const ValueKey('list-motion-opacity:pot:p-butler')),
        findsNothing,
      );

      await _tapChip<ChatFilter>(tester, 'Unread');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 75));
      final leavingFound = find.byKey(
        const ValueKey('list-motion-opacity:pot:p-butler'),
      );
      expect(leavingFound, findsOneWidget);
      final leaving = tester.widget<Opacity>(leavingFound).opacity;
      expect(leaving, greaterThan(0));
      expect(leaving, lessThan(1));
      expect(
        find.byKey(const ValueKey('list-motion-size:pot:p-butler')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('list-motion-opacity:pot:p-tester')),
        findsNothing,
      );
      expect(tester.element(_chatRow('Tester')), same(testerElement));
      expect(tester.element(_chatRow('Mobile team')), same(mobileElement));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump();
      expect(_chatRow('Butler'), findsNothing);
      expect(_chatRow('Tester'), findsOneWidget);

      // Switch from Unread to Groups: Mobile team stays, Tester leaves and
      // Trip plan enters.
      await _tapChip<ChatFilter>(tester, 'Groups');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 75));
      expect(
        find.byKey(const ValueKey('list-motion-opacity:t-trip')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('list-motion-opacity:pot:p-tester')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('list-motion-opacity:t-mobile')),
        findsNothing,
      );
      expect(tester.element(_chatRow('Mobile team')), same(mobileElement));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump();
      expect(_chatRow('Tester'), findsNothing);
      expect(_chatRow('Mobile team'), findsOneWidget);
      expect(_chatRow('Trip plan'), findsOneWidget);

      // Clearing the filter brings the leaving rows back with the same keys.
      await _tapChip<ChatFilter>(tester, 'All');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 75));
      expect(
        find.byKey(const ValueKey('list-motion-opacity:pot:p-butler')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('list-motion-opacity:t-mobile')),
        findsNothing,
      );
      await tester.pumpAndSettle();
      expect(_chatRow('Butler'), findsOneWidget);
      expect(_chatRow('Trip plan'), findsOneWidget);
    });

    appTest('reduced motion fades only without movement; off changes '
        'immediately', (tester) async {
      await _pumpChat(tester, _quietChat(), reduceMotion: true);
      await _tapChip<ChatFilter>(tester, 'Unread');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 75));
      final leave = find.byKey(
        const ValueKey('list-motion-opacity:pot:p-butler'),
      );
      expect(leave, findsOneWidget);
      expect(
        find.byKey(const ValueKey('list-motion-size:pot:p-butler')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('list-motion-offset:pot:p-butler')),
        findsNothing,
      );
      final mid = tester.widget<Opacity>(leave).opacity;
      expect(mid, greaterThan(0));
      expect(mid, lessThan(1));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump();
      expect(_chatRow('Butler'), findsNothing);

      await _pumpChat(
        tester,
        _quietChat(),
        saved: Saved(
          prefs: {
            PrefKeys.gatewayUrl: 'https://gateway.test/',
            PrefKeys.motion: 'off',
          },
        ),
      );
      await _tapChip<ChatFilter>(tester, 'Unread');
      await tester.pump();
      expect(_chatRow('Butler'), findsNothing);
      expect(_chatRow('Tester'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('list-motion-opacity:pot:p-butler')),
        findsNothing,
      );
    });

    appTest('Work filtering animates group headers and rows and keeps common '
        'rows', (tester) async {
      await _pumpWork(tester, WorkFixture());
      final common = find.textContaining(
        'Fix the login keyboard',
        findRichText: true,
      );
      final commonElement = tester.element(common);
      await _tapChip<WorkFilter>(tester, 'Running');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 75));
      expect(
        find.byKey(const ValueKey('list-motion-opacity:session:s-flutter')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('list-motion-opacity:session:s-fix')),
        findsNothing,
      );
      expect(tester.element(common), same(commonElement));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Flutter tablet layouts', findRichText: true),
        findsNothing,
      );
      // Clearing brings the groups and rows back with their keys.
      await _tapChip<WorkFilter>(tester, 'All');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 75));
      expect(
        find.byKey(const ValueKey('list-motion-opacity:session:s-flutter')),
        findsOneWidget,
      );
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Flutter tablet layouts', findRichText: true),
        findsOneWidget,
      );
    });
  });

  group('new rows', () {
    appTest('a live new Chat row floats in, but reconnect rows do not', (
      tester,
    ) async {
      final fixture = _quietChat();
      final gateway = fixture.install();
      await pumpApp(
        tester,
        gateway: gateway,
        width: 375,
        height: 812,
        location: '/chat',
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
      );
      fixture.pots.add(potJson('p-new', 'Newcomer'));
      gateway.socket('/api/hints')!.push({'type': 'pots_changed'});
      await _pumpUntil(tester, _chatRow('Newcomer'));
      final motion = find.byKey(
        const ValueKey('list-motion-opacity:pot:p-new'),
      );
      expect(motion, findsOneWidget);
      expect(tester.widget<Opacity>(motion).opacity, lessThan(1));
      expect(
        find.byKey(const ValueKey('list-motion-offset:pot:p-new')),
        findsOneWidget,
      );
      await tester.pumpAndSettle();
      expect(motion, findsNothing);

      // Drop the hint socket and reconnect; rows that arrive with the
      // reconnected data do not float in.
      fixture.pots.add(potJson('p-after', 'After reconnect'));
      gateway.socket('/api/hints')!.serverClose(4400);
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      await _pumpUntil(tester, _chatRow('After reconnect'));
      expect(
        find.byKey(const ValueKey('list-motion-opacity:pot:p-after')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('list-motion-offset:pot:p-after')),
        findsNothing,
      );

      // The next ordinary update floats in again.
      fixture.pots.add(potJson('p-later', 'Later update'));
      gateway.socket('/api/hints')!.push({'type': 'pots_changed'});
      await _pumpUntil(tester, _chatRow('Later update'));
      expect(
        find.byKey(const ValueKey('list-motion-opacity:pot:p-later')),
        findsOneWidget,
      );
      await tester.pumpAndSettle();
    });

    appTest('Work rows arriving after the transport was offline do not float '
        'in', (tester) async {
      final fixture = WorkFixture();
      final gateway = fixture.install();
      final container = await pumpApp(
        tester,
        gateway: gateway,
        width: 375,
        height: 812,
        location: '/work',
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
      );
      expect(
        find.textContaining('Fix the login keyboard', findRichText: true),
        findsOneWidget,
      );
      fixture.sessions.add(
        sessionJson(
          's-after',
          'After transport reconnect',
          updatedAt: at(10, 59),
        ),
      );
      gateway.sendError = const TransportException('down');
      await container.read(connectionProvider.notifier).start();
      await tester.pump();
      await tester.pump();
      expect(
        container.read(appConnectionStateProvider),
        AppConnectionState.offline,
      );
      gateway.sendError = null;
      container.read(connectionProvider.notifier).retryNow();
      for (
        var i = 0;
        i < 300 &&
            container.read(appConnectionStateProvider) !=
                AppConnectionState.online;
        i++
      ) {
        await tester.pump(const Duration(milliseconds: 10));
      }
      expect(
        container.read(appConnectionStateProvider),
        AppConnectionState.online,
      );
      await _pumpUntil(
        tester,
        find.textContaining('After transport reconnect', findRichText: true),
      );
      expect(
        find.byKey(const ValueKey('list-motion-opacity:session:s-after')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('list-motion-offset:session:s-after')),
        findsNothing,
      );

      fixture.sessions.add(
        sessionJson('s-live', 'Live after reconnect', updatedAt: at(10, 58)),
      );
      gateway.socket('/api/hints')!.push({'type': 'sessions_changed'});
      await _pumpUntil(
        tester,
        find.textContaining('Live after reconnect', findRichText: true),
      );
      expect(
        find.byKey(const ValueKey('list-motion-opacity:session:s-live')),
        findsOneWidget,
      );
      await tester.pumpAndSettle();
    });
  });

  appTest('a status banner keeps the rest search field below it', (
    tester,
  ) async {
    for (final work in [false, true]) {
      final gateway = work ? WorkFixture().install() : _quietChat().install();
      gateway.json['GET /api/updates'] = (_) => updatesJson(
        advisories: [
          advisoryJson('PIRC-1', components: ['gateway', 'node']),
        ],
      );
      await pumpApp(
        tester,
        gateway: gateway,
        width: 375,
        height: 812,
        location: work ? '/work' : '/chat',
        reduceMotion: true,
        overrides: [clockProvider.overrideWithValue(() => updatesNow)],
      );
      final banner = find.byKey(const Key('update-banner'));
      final field = find.byKey(const ValueKey('list-search-field'));
      expect(banner, findsOneWidget);
      await tester.pumpAndSettle();
      final bannerRect = tester.getRect(banner);
      final fieldRect = tester.getRect(field);
      expect(fieldRect.top, greaterThanOrEqualTo(bannerRect.bottom));
      await disposeApp(tester);
    }
  });
}

Future<void> _pumpUntil(
  WidgetTester tester,
  Finder finder, {
  int frames = 30,
}) async {
  for (var i = 0; i < frames && finder.evaluate().isEmpty; i++) {
    await tester.pump(const Duration(milliseconds: 10));
  }
  expect(finder, findsOneWidget);
}
