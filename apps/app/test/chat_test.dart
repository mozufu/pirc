import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/chat/chat_data.dart';
import 'package:pirc_app/src/chat/chat_list_screen.dart';
import 'package:pirc_app/src/chat/new_group_screen.dart';
import 'package:pirc_app/src/chat/new_pot_screen.dart';
import 'package:pirc_app/src/chat/pot_conversation_screen.dart';
import 'package:pirc_app/src/connection/connection.dart';
import 'package:pirc_app/src/connection/hints.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/platform/notifications.dart';
import 'package:pirc_app/src/platform/push.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_app/src/router.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/chat_fixtures.dart';
import 'support/fonts.dart';
import 'support/harness.dart';
import 'support/work_fixtures.dart';

Future<FakeGateway> _pumpChat(
  WidgetTester tester, {
  ChatFixture? fixture,
  double width = 375,
  String location = '/chat',
  NotificationsPlatform? notifications,
  PushPlatform? push,
}) async {
  final gateway = (fixture ?? ChatFixture()).install();
  await pumpApp(
    tester,
    gateway: gateway,
    width: width,
    location: location,
    notifications: notifications,
    push: push,
    overrides: [clockProvider.overrideWithValue(() => fixedNow)],
    reduceMotion: true,
  );
  return gateway;
}

ChatFixture _emptyChat() {
  final fixture = ChatFixture()
    ..pots.clear()
    ..threads.clear();
  return fixture;
}

class _HoldPotsGateway extends FakeGateway {
  Completer<ApiResponse>? holdPots;

  @override
  Future<ApiResponse> answer(ApiRequest request) async {
    final hold = holdPots;
    if (hold != null &&
        request.method == 'GET' &&
        request.path == '/api/pots') {
      requests.add(request);
      return hold.future;
    }
    return super.answer(request);
  }
}

String _location(ProviderContainer container) => container
    .read(routerProvider)
    .routeInformationProvider
    .value
    .uri
    .toString();

Future<void> _back(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await tester.pumpAndSettle();
}

List<String> _rowTitles(WidgetTester tester) => [
  for (final row in tester.widgetList<ChatRow>(
    find.descendant(
      of: find.byType(ChatListScreen),
      matching: find.byType(ChatRow),
    ),
  ))
    row.title,
];

ChatRow _row(WidgetTester tester, String title) => tester.widget<ChatRow>(
  find.byWidgetPredicate((w) => w is ChatRow && w.title == title),
);

Finder _rowFinder(String title) =>
    find.byWidgetPredicate((w) => w is ChatRow && w.title == title);

Future<void> _chip(WidgetTester tester, String label) async {
  final chip = find.descendant(
    of: find.byType(FilterChips<ChatFilter>),
    matching: find.text(label),
  );
  await tester.dragUntilVisible(
    chip,
    find.byType(FilterChips<ChatFilter>),
    const Offset(-80, 0),
  );
  await tester.tap(chip);
  await tester.pumpAndSettle();
}

/// A 1 × 1 PNG.
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGNgYGD4DwABBAEAwS2OUAAAAABJRU5ErkJggg==',
);

void main() {
  group('the list', () {
    test('pots and groups, newest first; archived pots, deleted pots and '
        'pot DMs are left out; a pot without a thread comes last', () {
      final fixture = ChatFixture();
      fixture.pots.add(potJson('p-new', 'Newcomer'));
      fixture.threads.add(
        threadJson('t-gone', pots: ['p-deleted'], updatedAt: at(10, 58)),
      );
      final list = ChatList.build(fixture.parsedThreads, fixture.parsedPots);
      expect(
        [for (final e in list.all) e.name],
        [
          'Tester',
          'Mobile team',
          'Researcher',
          'Butler',
          'Travel buddy',
          'Trip plan',
          'Newcomer',
        ],
      );
      final newcomer = list.all.last as PotChat;
      expect(newcomer.thread, isNull);
      expect(newcomer.key, 'pot:p-new');
      expect(list.all[1].key, 't-mobile');
    });

    test('updatedAt orders the list, so a renamed group moves to the top', () {
      final fixture = ChatFixture();
      // The group's last message is older; its rename is newer than every
      // other thread.
      fixture.threads[1]['updatedAt'] = at(10, 59);
      final list = ChatList.build(fixture.parsedThreads, fixture.parsedPots);
      expect(list.all.first.name, 'Mobile team');
      expect(list.all.first.time, at(10, 34), reason: 'shows the message time');
      expect(list.all.first.updatedAt, at(10, 59));
    });

    test('filters and search', () {
      final fixture = ChatFixture();
      final list = ChatList.build(fixture.parsedThreads, fixture.parsedPots);
      List<String> names(ChatFilter f, [String q = '']) => [
        for (final e in list.shown(f, q)) e.name,
      ];
      expect(names(ChatFilter.unread), ['Tester', 'Mobile team', 'Butler']);
      expect(names(ChatFilter.pots), [
        'Tester',
        'Researcher',
        'Butler',
        'Travel buddy',
      ]);
      expect(names(ChatFilter.groups), ['Mobile team', 'Trip plan']);
      expect(names(ChatFilter.all, 'hotel'), ['Trip plan']);
      expect(names(ChatFilter.all, 'RESEARCH'), ['Researcher']);
      expect(names(ChatFilter.groups, 'tester'), isEmpty);
    });
  });

  group('the screen', () {
    appTest('rows show role, time, preview and the order', (tester) async {
      await _pumpChat(tester);
      expect(_rowTitles(tester), [
        'Tester',
        'Mobile team',
        'Researcher',
        'Butler',
        'Travel buddy',
        'Trip plan',
      ]);
      final butler = _row(tester, 'Butler');
      expect(butler.role, 'Manager');
      expect(butler.time, '09:00');
      final travel = _row(tester, 'Travel buddy');
      expect(travel.role, 'Travel · Paused');
      expect(travel.time, 'Yesterday');
      expect(_row(tester, 'Trip plan').time, 'Sat');
      final group = _row(tester, 'Mobile team');
      expect(group.role, '4 people');
      expect(group.preview, 'Tester: OK, I opened a work.');
      expect(
        _row(tester, 'Tester').preview,
        'I passed the nightly problem '
        'to you',
      );
    });

    appTest('single and group rows share the same avatar footprint and text '
        'column', (tester) async {
      await _pumpChat(tester);
      final singleRow = _rowFinder('Tester');
      final groupRow = _rowFinder('Mobile team');
      final singleRect = tester.getRect(singleRow);
      final groupRect = tester.getRect(groupRow);
      expect(singleRect.height, 72);
      expect(groupRect.height, 72);

      final singleAvatar = tester.getRect(
        find.descendant(of: singleRow, matching: find.byType(PircPotAvatar)),
      );
      final groupAvatar = tester.getRect(
        find.descendant(of: groupRow, matching: find.byType(GroupThreadAvatar)),
      );
      expect(singleAvatar.size, const Size(48, 48));
      expect(groupAvatar.size, const Size(48, 48));
      expect(singleAvatar.left, singleRect.left + 16);
      expect(groupAvatar.left, groupRect.left + 16);
      expect(singleAvatar.center.dy, closeTo(singleRect.center.dy, 0.01));
      expect(groupAvatar.center.dy, closeTo(groupRect.center.dy, 0.01));
      final faces = find.descendant(
        of: groupRow,
        matching: find.byType(PircPotAvatar),
      );
      expect(faces, findsNWidgets(2));
      for (final face in faces.evaluate()) {
        final faceRect = tester.getRect(
          find.byElementPredicate((candidate) => candidate == face),
        );
        expect(faceRect.size, const Size(32, 32));
      }

      final singleTitle = tester.getRect(
        find.descendant(
          of: singleRow,
          matching: find.textContaining('Tester', findRichText: true),
        ),
      );
      final groupTitle = tester.getRect(
        find.descendant(
          of: groupRow,
          matching: find.textContaining('Mobile team', findRichText: true),
        ),
      );
      expect(singleTitle.left, singleRect.left + 16 + 48 + 12);
      expect(groupTitle.left, groupRect.left + 16 + 48 + 12);
    });

    appTest('rows keep titles, roles, times and counts in bounds at 320 '
        'with 200% text', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await _pumpChat(tester, width: 320);
      expect(tester.takeException(), isNull);
      final rows = find.descendant(
        of: find.byType(ChatListScreen),
        matching: find.byType(ChatRow),
      );
      expect(rows, findsWidgets);
      for (final element in rows.evaluate()) {
        final rowFinder = find.byElementPredicate(
          (candidate) => candidate == element,
        );
        final rect = tester.getRect(rowFinder);
        expect(rect.left, greaterThanOrEqualTo(0));
        expect(rect.right, lessThanOrEqualTo(320));
        expect(rect.height, greaterThanOrEqualTo(72));
        final time = find.descendant(
          of: rowFinder,
          matching: find.byWidgetPredicate(
            (w) => w is Text && w.maxLines == 1 && w.softWrap == false,
          ),
        );
        for (final timeElement in time.evaluate()) {
          final timeRect = tester.getRect(
            find.byElementPredicate((candidate) => candidate == timeElement),
          );
          expect(timeRect.left, greaterThanOrEqualTo(rect.left));
          expect(timeRect.right, lessThanOrEqualTo(rect.right));
        }
      }
      final groupRow = _rowFinder('Mobile team');
      final groupRect = tester.getRect(groupRow);
      final badgeText = find.descendant(of: groupRow, matching: find.text('3'));
      final badgePill = find.ancestor(
        of: badgeText,
        matching: find.byType(Container),
      );
      final pillRect = tester.getRect(badgePill.first);
      final textRect = tester.getRect(badgeText);
      expect(pillRect.right, lessThanOrEqualTo(groupRect.right));
      expect(pillRect.bottom, lessThanOrEqualTo(groupRect.bottom));
      expect(textRect.left, greaterThanOrEqualTo(pillRect.left));
      expect(textRect.right, lessThanOrEqualTo(pillRect.right));
      expect(textRect.top, greaterThanOrEqualTo(pillRect.top));
      expect(textRect.bottom, lessThanOrEqualTo(pillRect.bottom));
    });

    appTest('chat entries have no separator between them', (tester) async {
      await _pumpChat(tester);
      final rows = tester.widgetList<ChatRow>(
        find.descendant(
          of: find.byType(ChatListScreen),
          matching: find.byType(ChatRow),
        ),
      );
      expect(rows, isNotEmpty);
      expect([for (final row in rows) row.divider], everyElement(isFalse));
    });

    appTest('waiting on you wins over unread: a yellow count and a warning '
        'preview; unread uses the ink badge', (tester) async {
      final fixture = ChatFixture();
      fixture.threads[0]['unread'] = 2;
      await _pumpChat(tester, fixture: fixture);
      final butler = _row(tester, 'Butler');
      expect(butler.badge!.attention, isTrue);
      expect(butler.badge!.text, '1');
      expect(butler.previewWarning, isTrue);
      expect(butler.previewLeading, isNull);
      final preview = tester.widget<Text>(
        find.descendant(
          of: _rowFinder('Butler'),
          matching: find.text(butler.preview!),
        ),
      );
      expect(
        preview.style?.color,
        PircTheme.colors(Brightness.light)['text.warning'],
      );
      final tester2 = _row(tester, 'Tester');
      expect(tester2.badge!.attention, isFalse);
      expect(tester2.badge!.text, '1');
      expect(tester2.previewWarning, isFalse);
      expect(_row(tester, 'Mobile team').badge!.text, '3');
      expect(_row(tester, 'Researcher').badge, isNull);
    });

    appTest('the statuses follow each pot\'s real state', (tester) async {
      await _pumpChat(tester);
      PircPotAvatar avatarOf(String title) => tester.widget<PircPotAvatar>(
        find.descendant(
          of: find.byWidgetPredicate((w) => w is ChatRow && w.title == title),
          matching: find.byType(PircPotAvatar),
        ),
      );
      expect(avatarOf('Tester').presentation.mood, PotMood.working);
      expect(avatarOf('Tester').statusLabel, 'Working');
      expect(avatarOf('Tester').mode, PotMode.creature);
      expect(avatarOf('Tester').surface, PotSurface.list);
      expect(avatarOf('Travel buddy').presentation.mood, PotMood.off);
      expect(avatarOf('Travel buddy').statusLabel, 'Unavailable');
      expect(avatarOf('Researcher').presentation.mood, PotMood.idle);
      expect(avatarOf('Researcher').statusLabel, 'Idle');
      final group = find.descendant(
        of: find.byWidgetPredicate(
          (w) => w is ChatRow && w.title == 'Mobile team',
        ),
        matching: find.byType(PircPotAvatar),
      );
      expect(group, findsNWidgets(2));
      expect(
        [
          for (final avatar in tester.widgetList<PircPotAvatar>(group))
            avatar.surface,
        ],
        [PotSurface.group, PotSurface.group],
      );
      expect(
        [
          for (final avatar in tester.widgetList<PircPotAvatar>(group))
            avatar.ring,
        ],
        [false, true],
      );
    });

    appTest('the tab badge counts what waits on the user', (tester) async {
      final fixture = ChatFixture();
      fixture.pots[1]['needsYou'] = 2;
      fixture.pots.last['needsYou'] = 5; // archived: not counted
      await _pumpChat(tester, fixture: fixture);
      final scaffold = tester.widget<AdaptiveScaffold>(
        find.byType(AdaptiveScaffold),
      );
      expect(scaffold.destinations.first.badge, 3);
    });

    appTest('a row opens its conversation', (tester) async {
      await _pumpChat(tester);
      await tester.tap(_rowFinder('Researcher'));
      await tester.pumpAndSettle();
      expect(find.byType(PotConversationScreen), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(PotConversationScreen),
          matching: find.text('Researcher'),
        ),
        findsOneWidget,
      );
    });

    appTest('the open row is highlighted where the list stays', (tester) async {
      await _pumpChat(tester, width: 1300, location: '/chat?open=t-mobile');
      expect(_row(tester, 'Mobile team').selected, isTrue);
      expect(_row(tester, 'Researcher').selected, isFalse);
    });

    appTest('filters narrow the rows and add a "New" row', (tester) async {
      await _pumpChat(tester);
      await _chip(tester, 'Unread');
      expect(_rowTitles(tester), ['Tester', 'Mobile team', 'Butler']);
      await _chip(tester, 'Groups');
      expect(_rowTitles(tester), ['Mobile team', 'Trip plan']);
      expect(find.text('Create group'), findsOneWidget);
      await _chip(tester, 'Pots');
      expect(_rowTitles(tester), [
        'Tester',
        'Researcher',
        'Butler',
        'Travel buddy',
      ]);
      await tester.tap(find.text('New pot'));
      await tester.pumpAndSettle();
      expect(find.text('1 / 4 · Look and personality'), findsOneWidget);
    });

    appTest('search matches names, intros and last messages', (tester) async {
      await _pumpChat(tester);
      await tester.enterText(find.byType(TextField), 'hotel');
      await tester.pumpAndSettle();
      expect(_rowTitles(tester), ['Trip plan']);
      await tester.enterText(find.byType(TextField), 'nobody');
      await tester.pumpAndSettle();
      expect(_rowTitles(tester), isEmpty);
      expect(find.text('No chats here.'), findsOneWidget);
    });

    appTest('search is a compact 44 field that keeps focus and query', (
      tester,
    ) async {
      final container = await pumpApp(
        tester,
        gateway: ChatFixture().install(),
        width: 375,
        height: 812,
        location: '/chat',
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
        reduceMotion: true,
      );
      final search = find.byType(TextField);
      expect(search, findsOneWidget);
      expect(tester.getSize(search).height, PircSize.touchTargetMin);
      final decoration = tester.widget<TextField>(search).decoration!;
      final colors = PircTheme.colors(Brightness.light);
      expect(decoration.filled, isTrue);
      expect(decoration.fillColor, colors['fill.hover']);
      expect(decoration.hintStyle?.color, colors['text.muted']);
      expect((decoration.prefixIcon! as Icon).size, PircSize.iconRow);
      final idle = decoration.border! as OutlineInputBorder;
      expect(idle.borderRadius, BorderRadius.circular(PircRadius.md));
      expect(idle.borderSide, BorderSide.none);
      final focused = decoration.focusedBorder! as OutlineInputBorder;
      expect(focused.borderRadius, BorderRadius.circular(PircRadius.md));
      expect(focused.borderSide.color, colors['accent.default']);
      expect(focused.borderSide.width, PircSize.strokeFocus);

      await tester.tap(search);
      await tester.pump();
      final editable = tester.widget<EditableText>(
        find.descendant(of: search, matching: find.byType(EditableText)),
      );
      expect(editable.focusNode.hasFocus, isTrue);

      const keyboard = 300.0;
      tester.view.viewInsets = const FakeViewPadding(bottom: keyboard);
      addTearDown(tester.view.resetViewInsets);
      await tester.pump();
      expect(tester.takeException(), isNull);
      final rect = tester.getRect(search);
      expect(rect.top, greaterThanOrEqualTo(0));
      expect(rect.bottom, lessThanOrEqualTo(812 - keyboard));
      expect(editable.focusNode.hasFocus, isTrue);

      await tester.enterText(search, 'hotel');
      await tester.pumpAndSettle();
      expect(_rowTitles(tester), ['Trip plan']);
      expect(tester.widget<TextField>(search).controller?.text, 'hotel');

      tester.view.viewInsets = FakeViewPadding.zero;
      await tester.pumpAndSettle();
      container.read(themeModeProvider.notifier).select(ThemeMode.dark);
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller?.text,
        'hotel',
      );
      expect(_rowTitles(tester), ['Trip plan']);
    });

    appTest('search grows for 200% text without clipping', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await _pumpChat(tester);
      final search = find.byType(TextField);
      expect(
        tester.getSize(search).height,
        greaterThan(PircSize.touchTargetMin),
      );
      await tester.enterText(search, 'hotel');
      await tester.pumpAndSettle();
      expect(_rowTitles(tester), ['Trip plan']);
      expect(tester.takeException(), isNull);
    });

    appTest('empty state: first-pot copy and one primary "Create first '
        'pot"', (tester) async {
      await _pumpChat(tester, fixture: _emptyChat());
      expect(find.byKey(const ValueKey('first-pot-empty')), findsOneWidget);
      expect(find.text('Your first pot'), findsOneWidget);
      expect(
        find.text('Give your pot a name and choose what it can do.'),
        findsOneWidget,
      );
      expect(find.text('No pots or groups yet'), findsNothing);
      expect(find.byType(FilledButton), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Create first pot'));
      await tester.pumpAndSettle();
      expect(find.text('1 / 4 · Look and personality'), findsOneWidget);
    });

    appTest('a failed read offers to try again', (tester) async {
      final fixture = ChatFixture();
      final gateway = fixture.install();
      var fail = true;
      gateway.json['GET /api/threads'] = (_) =>
          fail ? apiError(500, 'internal') : {'threads': fixture.threads};
      await pumpApp(
        tester,
        gateway: gateway,
        width: 375,
        location: '/chat',
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
        reduceMotion: true,
      );
      expect(find.text('The list could not be loaded.'), findsOneWidget);
      fail = false;
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(_rowTitles(tester), hasLength(6));
    });

    for (final (hint, path) in [
      ('pots_changed', '/api/pots'),
      ('threads_changed', '/api/threads'),
    ]) {
      appTest('$hint reads $path again', (tester) async {
        final fixture = ChatFixture();
        final gateway = await _pumpChat(tester, fixture: fixture);
        final before = gateway.sent('GET', path).length;
        if (hint == 'pots_changed') {
          fixture.pots[2] = potJson(
            'p-research',
            'Scholar',
            color: 3,
            intro: 'Research',
          );
        } else {
          fixture.threads[3]['lastMessage'] = lastJson(
            'A newer line',
            at(10, 59),
            authorId: 'p-research',
          );
          fixture.threads[3]['updatedAt'] = at(10, 59);
        }
        gateway.socket('/api/hints')!.push({'type': hint});
        await tester.pumpAndSettle();
        expect(gateway.sent('GET', path).length, before + 1);
        if (hint == 'pots_changed') {
          expect(_rowTitles(tester), contains('Scholar'));
        } else {
          expect(_rowTitles(tester).first, 'Researcher');
          expect(_row(tester, 'Researcher').preview, 'A newer line');
        }
      });
    }

    appTest('an uploaded picture is read with the device token', (
      tester,
    ) async {
      final fixture = ChatFixture();
      fixture.pots[2]['profile'] = {
        'name': 'Researcher',
        'avatarColor': 3,
        'avatarImage': 'img1',
      };
      final gateway = fixture.install();
      gateway.json['GET /api/images/img1'] = (_) => ApiResponse(200, _png);
      await pumpApp(
        tester,
        gateway: gateway,
        width: 375,
        location: '/chat',
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
        reduceMotion: true,
      );
      expect(gateway.sent('GET', '/api/images/img1'), hasLength(1));
      final avatar = tester.widget<PircPotAvatar>(
        find.descendant(
          of: find.byWidgetPredicate(
            (w) => w is ChatRow && w.title == 'Researcher',
          ),
          matching: find.byType(PircPotAvatar),
        ),
      );
      expect(avatar.image, isA<MemoryImage>());
      expect(avatar.mode, PotMode.image);
      expect(avatar.shapeId, 'circle');
    });
  });

  group('first-pot empty state', () {
    appTest('Create first pot opens the existing route once; Cancel and '
        'system Back return to the first-pot state', (tester) async {
      final fixture = _emptyChat();
      final gateway = fixture.install();
      final container = await pumpApp(
        tester,
        gateway: gateway,
        width: 375,
        location: '/chat',
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
        reduceMotion: true,
      );
      expect(_location(container), '/chat');
      expect(find.byKey(const ValueKey('first-pot-empty')), findsOneWidget);
      expect(
        gateway.requests.where((request) => request.method != 'GET'),
        isEmpty,
      );

      await tester.tap(find.byKey(const ValueKey('first-pot-create')));
      await tester.pumpAndSettle();
      expect(_location(container), '/chat?open=new-pot');
      expect(find.byType(NewPotScreen), findsOneWidget);
      expect(find.text('1 / 4 · Look and personality'), findsOneWidget);
      expect(
        gateway.requests.where((request) => request.method != 'GET'),
        isEmpty,
      );

      await tester.tap(find.byKey(const ValueKey('pot-cancel')));
      await tester.pumpAndSettle();
      expect(_location(container), '/chat');
      expect(find.byType(NewPotScreen), findsNothing);
      expect(find.byKey(const ValueKey('first-pot-empty')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('first-pot-create')));
      await tester.pumpAndSettle();
      expect(_location(container), '/chat?open=new-pot');
      await _back(tester);
      expect(_location(container), '/chat');
      expect(find.byType(NewPotScreen), findsNothing);
      expect(find.byKey(const ValueKey('first-pot-empty')), findsOneWidget);
      expect(find.text('Your first pot'), findsOneWidget);
    });

    appTest('narrow width and 200% text keep the mark fixed and the action '
        'reachable', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final container = await pumpApp(
        tester,
        gateway: _emptyChat().install(),
        width: 320,
        height: 568,
        location: '/chat',
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
        reduceMotion: true,
      );
      expect(find.byKey(const ValueKey('first-pot-empty')), findsOneWidget);
      final mark = find.byKey(const ValueKey('first-pot-mark'));
      expect(tester.getSize(mark), const Size(56, 56));
      expect(tester.widget<PircBrandMark>(mark).size, 56);
      expect(find.text('π'), findsNothing);
      expect(tester.takeException(), isNull);
      final create = find.byKey(const ValueKey('first-pot-create'));
      expect(
        tester.getSize(create).height,
        greaterThanOrEqualTo(PircSize.touchTargetMin),
      );
      await tester.ensureVisible(create);
      await tester.pumpAndSettle();
      final rect = tester.getRect(create);
      expect(rect.left, greaterThanOrEqualTo(0));
      expect(rect.right, lessThanOrEqualTo(320));
      expect(rect.top, greaterThanOrEqualTo(0));
      expect(rect.bottom, lessThanOrEqualTo(568));
      expect(tester.widget<FilledButton>(create).onPressed, isNotNull);
      expect(_location(container), '/chat');
      expect(tester.takeException(), isNull);
    });

    appTest('light and dark use their semantic tokens', (tester) async {
      final container = await pumpApp(
        tester,
        gateway: _emptyChat().install(),
        width: 375,
        location: '/chat',
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
        reduceMotion: true,
      );
      void expectColors(Brightness brightness) {
        final colors = PircTheme.colors(brightness);
        final markFinder = find.byKey(const ValueKey('first-pot-mark'));
        expect(find.byType(PircBrandMark), findsOneWidget);
        expect(tester.widget<PircBrandMark>(markFinder).size, 56);
        final markPaint = tester.widget<CustomPaint>(
          find.descendant(of: markFinder, matching: find.byType(CustomPaint)),
        );
        expect(
          (markPaint.painter! as PircBrandMarkPainter).brightness,
          brightness,
        );
        expect(
          tester.widget<Text>(find.text('Your first pot')).style?.color,
          colors['text.primary'],
        );
        expect(
          tester
              .widget<Text>(
                find.text('Give your pot a name and choose what it can do.'),
              )
              .style
              ?.color,
          colors['text.secondary'],
        );
        final label = find.descendant(
          of: find.byKey(const ValueKey('first-pot-create')),
          matching: find.text('Create first pot'),
        );
        expect(
          DefaultTextStyle.of(tester.element(label)).style.color,
          colors['action.onPrimary'],
        );
      }

      container.read(themeModeProvider.notifier).select(ThemeMode.light);
      await tester.pumpAndSettle();
      expectColors(Brightness.light);
      container.read(themeModeProvider.notifier).select(ThemeMode.dark);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('first-pot-empty')), findsOneWidget);
      expectColors(Brightness.dark);
    });

    appTest('the empty state and New pot ask for no permission', (
      tester,
    ) async {
      final notifications = FakeNotifications();
      final push = FakePush();
      final gateway = await _pumpChat(
        tester,
        fixture: _emptyChat(),
        notifications: notifications,
        push: push,
      );
      expect(find.byKey(const ValueKey('first-pot-empty')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('first-pot-create')));
      await tester.pumpAndSettle();
      expect(find.byType(NewPotScreen), findsOneWidget);
      expect(notifications.asked, 0);
      expect(notifications.overlayPages, 0);
      expect(notifications.settingsOpened, 0);
      expect(push.calls.where((call) => call != 'configure'), isEmpty);
      expect(push.calls.where((call) => call.startsWith('enable')), isEmpty);
      expect(
        gateway.requests.where((request) => request.method != 'GET'),
        isEmpty,
      );
    });

    appTest('search and filters replace the state; clearing restores it', (
      tester,
    ) async {
      await _pumpChat(tester, fixture: _emptyChat());
      expect(find.byKey(const ValueKey('first-pot-empty')), findsOneWidget);
      final search = find.byType(TextField);
      expect(search, findsOneWidget);
      await tester.tap(search);
      await tester.pump();
      await tester.enterText(search, 'missing');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('first-pot-empty')), findsNothing);
      expect(find.text('No chats here.'), findsOneWidget);
      expect(
        tester
            .widget<EditableText>(
              find.descendant(of: search, matching: find.byType(EditableText)),
            )
            .focusNode
            .hasFocus,
        isTrue,
      );

      await tester.enterText(search, '');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('first-pot-empty')), findsOneWidget);

      await _chip(tester, 'Unread');
      expect(find.byKey(const ValueKey('first-pot-empty')), findsNothing);
      expect(find.text('No chats here.'), findsOneWidget);

      await _chip(tester, 'Pots');
      expect(find.byKey(const ValueKey('first-pot-empty')), findsNothing);
      expect(find.text('New pot'), findsOneWidget);

      await tester.drag(
        find.byType(FilterChips<ChatFilter>),
        const Offset(200, 0),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('All'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('first-pot-empty')), findsOneWidget);
    });

    appTest('existing pots are never replaced by the first-pot state', (
      tester,
    ) async {
      await _pumpChat(tester);
      expect(find.byKey(const ValueKey('first-pot-empty')), findsNothing);
      expect(_rowTitles(tester), hasLength(6));
      expect(find.byType(PircPotAvatar), findsWidgets);
    });

    appTest('archived pots mean the account is not on its first pot', (
      tester,
    ) async {
      final fixture = ChatFixture()
        ..pots.clear()
        ..threads.clear()
        ..pots.add(potJson('p-old', 'Old helper', state: 'archived'));
      await _pumpChat(tester, fixture: fixture);
      expect(find.byKey(const ValueKey('first-pot-empty')), findsNothing);
      expect(find.text('Your first pot'), findsNothing);
      expect(find.text('No pots or groups yet'), findsOneWidget);
    });

    for (final (language, title, cancel, newPot) in [
      ('en', 'Your first pot', 'Cancel', 'New pot'),
      ('zh-TW', '你的第一個 pot', '取消', '新增 pots'),
    ]) {
      appTest('Create first pot navigates and returns at 320x568 and 200% '
          'text ($language)', (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = 2.0;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final container = await pumpApp(
          tester,
          gateway: _emptyChat().install(),
          width: 320,
          height: 568,
          location: '/chat',
          overrides: [clockProvider.overrideWithValue(() => fixedNow)],
          reduceMotion: true,
        );
        if (language != 'en') {
          container.read(languageProvider.notifier).select(language);
          await tester.pumpAndSettle();
        }
        expect(find.text(title), findsOneWidget);
        final create = find.byKey(const ValueKey('first-pot-create'));
        await tester.ensureVisible(create);
        await tester.pumpAndSettle();
        expect(
          tester.getSize(create).height,
          greaterThanOrEqualTo(PircSize.touchTargetMin),
        );
        await tester.tap(create);
        await tester.pumpAndSettle();
        expect(_location(container), '/chat?open=new-pot');
        expect(find.byType(NewPotScreen), findsOneWidget);
        final cancelButton = find.byKey(const ValueKey('pot-cancel'));
        expect(
          find.descendant(of: cancelButton, matching: find.text(cancel)),
          findsOneWidget,
        );
        final cancelSize = tester.getSize(cancelButton);
        expect(cancelSize.width, greaterThanOrEqualTo(PircSize.touchTargetMin));
        expect(
          cancelSize.height,
          greaterThanOrEqualTo(PircSize.touchTargetMin),
        );
        final cancelRect = tester.getRect(cancelButton);
        final titleRect = tester.getRect(find.text(newPot));
        expect(titleRect.left, greaterThanOrEqualTo(cancelRect.right));
        expect(tester.takeException(), isNull);
        await tester.tap(cancelButton);
        await tester.pumpAndSettle();
        expect(_location(container), '/chat');
        expect(find.byType(NewPotScreen), findsNothing);
        expect(find.byKey(const ValueKey('first-pot-empty')), findsOneWidget);

        await tester.ensureVisible(create);
        await tester.pumpAndSettle();
        await tester.tap(create);
        await tester.pumpAndSettle();
        expect(_location(container), '/chat?open=new-pot');
        expect(find.byType(NewPotScreen), findsOneWidget);
        expect(tester.takeException(), isNull);
        await _back(tester);
        expect(_location(container), '/chat');
        expect(find.byType(NewPotScreen), findsNothing);
        expect(find.byKey(const ValueKey('first-pot-empty')), findsOneWidget);
        expect(find.text(title), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }

    appTest('loading and stale reads keep the first-pot state hidden', (
      tester,
    ) async {
      final fixture = _emptyChat();
      final gateway = _HoldPotsGateway();
      fixture.install(gateway);
      gateway.holdPots = Completer<ApiResponse>();
      final container = await pumpApp(
        tester,
        gateway: gateway,
        width: 375,
        location: '/chat',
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
        container.read(appConnectionStateProvider),
        AppConnectionState.online,
      );
      expect(find.byKey(const ValueKey('first-pot-empty')), findsNothing);
      expect(
        find.descendant(
          of: find.byType(ChatListScreen),
          matching: find.byKey(const ValueKey('list-skeleton-chat')),
        ),
        findsOneWidget,
      );
      expect(find.byType(CircularProgressIndicator), findsNothing);

      final initial = gateway.holdPots!;
      gateway.holdPots = null;
      initial.complete(reply(200, {'pots': <Object?>[]}));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('first-pot-empty')), findsOneWidget);

      final before = gateway.sent('GET', '/api/pots').length;
      gateway.holdPots = Completer<ApiResponse>();
      gateway.socket('/api/hints')!.push({'type': 'pots_changed'});
      for (
        var i = 0;
        i < 20 && gateway.sent('GET', '/api/pots').length == before;
        i++
      ) {
        await tester.pump(const Duration(milliseconds: 10));
      }
      expect(gateway.sent('GET', '/api/pots').length, before + 1);
      // The first-pot state fades out with `fast` before it unmounts.
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byKey(const ValueKey('first-pot-empty')), findsNothing);

      final refresh = gateway.holdPots!;
      gateway.holdPots = null;
      refresh.complete(reply(200, {'pots': <Object?>[]}));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('first-pot-empty')), findsOneWidget);
    });

    appTest('a failed read never becomes the first-pot state', (tester) async {
      final fixture = _emptyChat();
      final gateway = fixture.install();
      var fail = true;
      gateway.json['GET /api/threads'] = (_) =>
          fail ? apiError(500, 'internal') : {'threads': fixture.threads};
      await pumpApp(
        tester,
        gateway: gateway,
        width: 375,
        location: '/chat',
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
        reduceMotion: true,
      );
      expect(find.byKey(const ValueKey('first-pot-empty')), findsNothing);
      expect(find.text('The list could not be loaded.'), findsOneWidget);
      fail = false;
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('first-pot-empty')), findsOneWidget);
    });

    appTest('reconnecting hides the first-pot state until online again', (
      tester,
    ) async {
      final gateway = _emptyChat().install();
      final container = await pumpApp(
        tester,
        gateway: gateway,
        width: 375,
        location: '/chat',
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
        reduceMotion: true,
      );
      expect(find.byKey(const ValueKey('first-pot-empty')), findsOneWidget);
      gateway.connectErrors['/api/hints'] = const TransportException('away');
      gateway.socket('/api/hints')!.serverClose(4400);
      await tester.pump();
      await tester.pump();
      expect(
        container.read(appConnectionStateProvider),
        AppConnectionState.reconnecting,
      );
      // The first-pot state fades out with `fast` before it unmounts.
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byKey(const ValueKey('first-pot-empty')), findsNothing);
      // It is told once it has lasted.
      expect(find.text('Reconnecting…'), findsNothing);
      await tester.pump(const Duration(seconds: 3));
      await tester.pump();
      expect(find.text('Reconnecting…'), findsWidgets);
      gateway.connectErrors.clear();
      await tester.pump(const Duration(seconds: 25));
      await tester.pumpAndSettle();
      expect(
        container.read(appConnectionStateProvider),
        AppConnectionState.online,
      );
      expect(find.byKey(const ValueKey('first-pot-empty')), findsOneWidget);
    });

    appTest('opening and leaving New pot preserves preferences, saved '
        'gateway and choices', (tester) async {
      final gateway = _emptyChat().install();
      final container = await pumpApp(
        tester,
        gateway: gateway,
        width: 375,
        location: '/chat',
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
        reduceMotion: true,
      );
      container.read(themeModeProvider.notifier).select(ThemeMode.dark);
      container.read(languageProvider.notifier).select('zh-TW');
      container.read(textScaleProvider.notifier).select(1.3);
      container.read(startTabProvider.notifier).select('/chat');
      await tester.pumpAndSettle();
      expect(find.text('你的第一個 pot'), findsOneWidget);
      final beforePrefs = await SharedPreferences.getInstance();
      final before = {
        for (final key in beforePrefs.getKeys()) key: beforePrefs.get(key)!,
      };
      expect(before[PrefKeys.gatewayUrl], 'https://gateway.test/');

      await tester.tap(find.byKey(const ValueKey('first-pot-create')));
      await tester.pumpAndSettle();
      await _back(tester);
      expect(find.byKey(const ValueKey('first-pot-empty')), findsOneWidget);
      expect(find.text('你的第一個 pot'), findsOneWidget);
      expect(container.read(themeModeProvider), ThemeMode.dark);
      expect(container.read(languageProvider), 'zh-TW');
      expect(container.read(textScaleProvider), 1.3);
      expect(container.read(startTabProvider), '/chat');
      final afterPrefs = await SharedPreferences.getInstance();
      final after = {
        for (final key in afterPrefs.getKeys()) key: afterPrefs.get(key)!,
      };
      expect(after, equals(before));
      expect(
        gateway.requests.where((request) => request.method != 'GET'),
        isEmpty,
      );
    });
  });

  group('New (E6)', () {
    appTest('offers a pot and a group', (tester) async {
      await _pumpChat(tester);
      await tester.tap(find.byTooltip('New pot or group'));
      await tester.pumpAndSettle();
      expect(find.text('New'), findsOneWidget);
      expect(
        find.text(
          'New conversations (work) start from the top right of the '
          'Work tab.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Create group'));
      await tester.pumpAndSettle();
      expect(find.byType(NewGroupScreen), findsOneWidget);
    });

    appTest('"Create group" waits for two pots', (tester) async {
      final fixture = ChatFixture();
      fixture.pots
        ..removeRange(1, 4)
        ..add(potJson('p-x', 'Archived', state: 'archived'));
      await _pumpChat(tester, fixture: fixture);
      await tester.tap(find.byTooltip('New pot or group'));
      await tester.pumpAndSettle();
      expect(find.text('Create at least two pots first'), findsOneWidget);
      await tester.tap(find.text('Create group'));
      await tester.pumpAndSettle();
      expect(find.text('Create group'), findsOneWidget, reason: 'still open');
      await tester.tap(find.text('New pot').last);
      await tester.pumpAndSettle();
      expect(find.text('1 / 4 · Look and personality'), findsOneWidget);
    });
  });

  group('golden images', () {
    for (final width in [375.0, 700.0, 1000.0, 1300.0]) {
      for (final mode in [ThemeMode.light, ThemeMode.dark]) {
        testWidgets('New sheet $width ${mode.name}', (tester) async {
          await tester.runAsync(loadGoldenFonts);
          final container = await pumpApp(
            tester,
            gateway: ChatFixture().install(),
            width: width,
            height: 812,
            location: '/chat',
            overrides: [clockProvider.overrideWithValue(() => fixedNow)],
            reduceMotion: true,
          );
          container.read(themeModeProvider.notifier).select(mode);
          await tester.pumpAndSettle();
          await tester.tap(find.byTooltip('New pot or group'));
          await tester.pumpAndSettle();
          await expectLater(
            find.byType(MaterialApp),
            matchesGoldenFile(
              'goldens/chat_new_${width.toInt()}_${mode.name}.png',
            ),
          );
          await disposeApp(tester);
        }, tags: ['golden']);
      }
    }
  });
}
