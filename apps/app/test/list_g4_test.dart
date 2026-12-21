import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/chat/chat_data.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/work/work_data.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/activity_fixtures.dart';
import 'support/chat_fixtures.dart';
import 'support/harness.dart';
import 'support/work_fixtures.dart';

const _g4Widths = <double>[375, 599, 600, 899, 900, 1199, 1200, 1300];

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

Saved _prefs({bool zh = false, bool dark = false, double textScale = 1.0}) =>
    Saved(
      prefs: {
        PrefKeys.gatewayUrl: 'https://gateway.test/',
        if (zh) PrefKeys.language: 'zh-TW',
        if (dark) PrefKeys.appearance: 'dark',
        if (textScale != 1.0) PrefKeys.textScale: textScale,
      },
    );

Future<void> _expectInside(
  WidgetTester tester,
  Finder finder,
  double width,
) async {
  expect(finder, findsOneWidget);
  final rect = tester.getRect(finder);
  expect(rect.left, greaterThanOrEqualTo(-0.5));
  expect(rect.right, lessThanOrEqualTo(width + 0.5));
  expect(rect.top, greaterThanOrEqualTo(-0.5));
}

void main() {
  appTest('search and filter controls stay inside every G4 width boundary', (
    tester,
  ) async {
    for (final width in _g4Widths) {
      // Chat
      await pumpApp(
        tester,
        gateway: _quietChat().install(),
        width: width,
        height: 720,
        location: '/chat',
        saved: _prefs(),
        reduceMotion: true,
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
      );
      final chatField = find.byKey(const ValueKey('list-search-field'));
      await _expectInside(tester, chatField, width);
      await tester.tap(chatField);
      await tester.pumpAndSettle();
      await _expectInside(tester, chatField, width);
      await _expectInside(
        tester,
        find.byKey(const ValueKey('search-cancel')),
        width,
      );
      await tester.enterText(chatField, 'hotel');
      await tester.pumpAndSettle();
      expect(
        find.byWidgetPredicate((w) => w is ChatRow && w.title == 'Trip plan'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await tester.tap(find.byKey(const ValueKey('search-cancel')));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<Opacity>(find.byKey(const ValueKey('search-title-opacity')))
            .opacity,
        1,
      );
      await disposeApp(tester);

      // Work
      await pumpApp(
        tester,
        gateway: WorkFixture().install(),
        width: width,
        height: 720,
        location: '/work',
        saved: _prefs(),
        reduceMotion: true,
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
      );
      final workField = find.byKey(const ValueKey('list-search-field'));
      await _expectInside(tester, workField, width);
      await tester.tap(workField);
      await tester.pumpAndSettle();
      await _expectInside(tester, workField, width);
      await _expectInside(
        tester,
        find.byKey(const ValueKey('search-cancel')),
        width,
      );
      await tester.enterText(workField, 'travel');
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Weekend trip budget', findRichText: true),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await tester.tap(find.byKey(const ValueKey('search-cancel')));
      await tester.pumpAndSettle();
      await disposeApp(tester);

      // Activity pot chips
      await pumpApp(
        tester,
        gateway: _quietActivity().install(),
        width: width,
        height: 720,
        location: '/activity?pot=p-research',
        saved: _prefs(),
        reduceMotion: true,
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
      );
      await _expectInside(
        tester,
        find.byKey(const ValueKey('pot-filter-p-research')),
        width,
      );
      expect(tester.takeException(), isNull);
      await disposeApp(tester);
    }
  });

  appTest('active search keeps its query, focus and results across every G4 '
      'layout boundary', (tester) async {
    await pumpApp(
      tester,
      gateway: _quietChat().install(),
      width: 1300,
      height: 720,
      location: '/chat',
      saved: _prefs(),
      reduceMotion: true,
      overrides: [clockProvider.overrideWithValue(() => fixedNow)],
    );
    final field = find.byKey(const ValueKey('list-search-field'));
    await tester.tap(field);
    await tester.pumpAndSettle();
    await tester.enterText(field, 'hotel');
    await tester.pumpAndSettle();
    void expectActive() {
      expect(find.byKey(const ValueKey('search-cancel')), findsOneWidget);
      expect(tester.widget<TextField>(field).controller?.text, 'hotel');
      expect(
        tester
            .widget<EditableText>(
              find.descendant(of: field, matching: find.byType(EditableText)),
            )
            .focusNode
            .hasFocus,
        isTrue,
      );
      expect(
        find.byWidgetPredicate((w) => w is ChatRow && w.title == 'Trip plan'),
        findsOneWidget,
      );
    }

    expectActive();
    for (final width in [
      1199.0,
      1200.0,
      899.0,
      900.0,
      599.0,
      600.0,
      375.0,
      600.0,
      899.0,
      1199.0,
      1200.0,
      1300.0,
    ]) {
      tester.view.physicalSize = Size(width, 720);
      await tester.pumpAndSettle();
      expectActive();
      expect(tester.takeException(), isNull);
      await _expectInside(tester, field, width);
      await _expectInside(
        tester,
        find.byKey(const ValueKey('search-cancel')),
        width,
      );
    }
    await tester.tap(find.byKey(const ValueKey('search-cancel')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('search-cancel')), findsNothing);
    expect(
      find.byWidgetPredicate((w) => w is ChatRow && w.title == 'Butler'),
      findsOneWidget,
    );
  });

  appTest('large zh-TW dark text keeps list search and filters inside 375', (
    tester,
  ) async {
    await pumpApp(
      tester,
      gateway: _quietChat().install(),
      width: 375,
      height: 720,
      location: '/chat',
      saved: _prefs(zh: true, dark: true, textScale: 1.3),
      reduceMotion: true,
      overrides: [clockProvider.overrideWithValue(() => fixedNow)],
    );
    final field = find.byKey(const ValueKey('list-search-field'));
    await _expectInside(tester, field, 375);
    await tester.tap(field);
    await tester.pumpAndSettle();
    await _expectInside(tester, field, 375);
    await _expectInside(
      tester,
      find.byKey(const ValueKey('search-cancel')),
      375,
    );
    await tester.enterText(field, 'hotel');
    await tester.pumpAndSettle();
    expect(find.text('取消'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await disposeApp(tester);

    await pumpApp(
      tester,
      gateway: WorkFixture().install(),
      width: 375,
      height: 720,
      location: '/work',
      saved: _prefs(zh: true, dark: true, textScale: 1.3),
      reduceMotion: true,
      overrides: [clockProvider.overrideWithValue(() => fixedNow)],
    );
    final workField = find.byKey(const ValueKey('list-search-field'));
    await tester.tap(workField);
    await tester.pumpAndSettle();
    await _expectInside(tester, workField, 375);
    await _expectInside(
      tester,
      find.byKey(const ValueKey('search-cancel')),
      375,
    );
    await tester.enterText(workField, 'travel');
    await tester.pumpAndSettle();
    expect(find.text('取消'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await disposeApp(tester);

    await pumpApp(
      tester,
      gateway: _quietActivity().install(),
      width: 375,
      height: 720,
      location: '/activity?pot=p-research',
      saved: _prefs(zh: true, dark: true, textScale: 1.3),
      reduceMotion: true,
      overrides: [clockProvider.overrideWithValue(() => fixedNow)],
    );
    await _expectInside(
      tester,
      find.byKey(const ValueKey('pot-filter-p-research')),
      375,
    );
    expect(find.byType(FilterChips<String?>), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  appTest('a clipped active filter chip is revealed at 375, after resize and '
      'with large text', (tester) async {
    // Work at 375: the selected last chip starts clipped on the right.
    final work = await pumpApp(
      tester,
      gateway: WorkFixture().install(),
      width: 375,
      height: 720,
      location: '/work',
      saved: _prefs(),
      reduceMotion: true,
      overrides: [clockProvider.overrideWithValue(() => fixedNow)],
    );
    work.read(workFilterProvider.notifier).select(WorkFilter.pots);
    await tester.pumpAndSettle();
    final workPots = find.descendant(
      of: find.byType(FilterChips<WorkFilter>),
      matching: find.text('Opened by pots'),
    );
    await _expectInside(tester, workPots, 375);
    final workScroll = tester.state<ScrollableState>(
      find.descendant(
        of: find.byType(FilterChips<WorkFilter>),
        matching: find.byType(Scrollable),
      ),
    );
    expect(workScroll.position.pixels, greaterThan(0));
    await disposeApp(tester);

    // Work after resizing: the selected chip fits at 899 at small text, then
    // becomes clipped when the window narrows to 375.
    final resized = await pumpApp(
      tester,
      gateway: WorkFixture().install(),
      width: 899,
      height: 720,
      location: '/work',
      saved: _prefs(textScale: 0.9),
      reduceMotion: true,
      overrides: [clockProvider.overrideWithValue(() => fixedNow)],
    );
    resized.read(workFilterProvider.notifier).select(WorkFilter.pots);
    await tester.pumpAndSettle();
    final resizePots = find.descendant(
      of: find.byType(FilterChips<WorkFilter>),
      matching: find.text('Opened by pots'),
    );
    await _expectInside(tester, resizePots, 899);
    final resizeScroll = tester.state<ScrollableState>(
      find.descendant(
        of: find.byType(FilterChips<WorkFilter>),
        matching: find.byType(Scrollable),
      ),
    );
    expect(resizeScroll.position.pixels, 0);
    tester.view.physicalSize = const Size(375, 720);
    await tester.pumpAndSettle();
    await _expectInside(tester, resizePots, 375);
    expect(resizeScroll.position.pixels, greaterThan(0));
    await disposeApp(tester);

    // Chat at 375 with large text: the last chip needs a minimal reveal.
    final chat = await pumpApp(
      tester,
      gateway: _quietChat().install(),
      width: 375,
      height: 720,
      location: '/chat',
      saved: _prefs(textScale: 1.3),
      reduceMotion: true,
      overrides: [clockProvider.overrideWithValue(() => fixedNow)],
    );
    chat.read(chatFilterProvider.notifier).select(ChatFilter.groups);
    await tester.pumpAndSettle();
    final groups = find.descendant(
      of: find.byType(FilterChips<ChatFilter>),
      matching: find.text('Groups'),
    );
    await _expectInside(tester, groups, 375);
    final chatScroll = tester.state<ScrollableState>(
      find.descendant(
        of: find.byType(FilterChips<ChatFilter>),
        matching: find.byType(Scrollable),
      ),
    );
    expect(chatScroll.position.pixels, greaterThan(0));
    expect(tester.takeException(), isNull);
    await disposeApp(tester);
  });
}
