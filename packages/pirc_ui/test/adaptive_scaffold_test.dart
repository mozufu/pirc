import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_ui/pirc_ui.dart';

const _destinations = [
  PircDestination(icon: Icons.chat_bubble_outline, label: 'Chat', badge: 3),
  PircDestination(icon: Icons.work_outline, label: 'Work'),
  PircDestination(icon: Icons.notifications_none, label: 'Activity'),
  PircDestination(icon: Icons.calendar_today_outlined, label: 'Calendar'),
];

const _tabIcons = [
  Icons.chat_bubble_outline,
  Icons.work_outline,
  Icons.notifications_none,
  Icons.calendar_today_outlined,
];

const _tabLabels = ['Chat', 'Work', 'Activity', 'Calendar'];

List<PircDestination> _tabsWithBadge(int badge) => [
  PircDestination(icon: _tabIcons[0], label: _tabLabels[0], badge: badge),
  PircDestination(icon: _tabIcons[1], label: _tabLabels[1], badge: badge),
  PircDestination(icon: _tabIcons[2], label: _tabLabels[2], badge: badge),
  PircDestination(icon: _tabIcons[3], label: _tabLabels[3]),
];

Widget _tabsFrame({
  required int badge,
  required int selectedIndex,
  double textScale = 1,
  double keyboardInset = 0,
  ValueChanged<int>? onSelected,
  PircMotionPreference motion = PircMotionPreference.full,
  bool disableAnimations = false,
  TextDirection textDirection = TextDirection.ltr,
  EdgeInsets padding = EdgeInsets.zero,
  Brightness brightness = Brightness.light,
}) {
  final frame = MediaQuery(
    data: MediaQueryData(
      textScaler: TextScaler.linear(textScale),
      viewInsets: EdgeInsets.only(bottom: keyboardInset),
      disableAnimations: disableAnimations,
      padding: padding,
    ),
    child: MaterialApp(
      theme: PircTheme.of(brightness),
      home: Directionality(
        textDirection: textDirection,
        child: AdaptiveScaffold(
          destinations: _tabsWithBadge(badge),
          selectedIndex: selectedIndex,
          onDestinationSelected: onSelected ?? (_) {},
          list: const SizedBox(),
        ),
      ),
    ),
  );
  return PircMotionScope(preference: motion, child: frame);
}

Widget _frame({
  bool open = false,
  bool side = false,
  VoidCallback? onSideDismiss,
}) => MaterialApp(
  theme: PircTheme.of(Brightness.light),
  home: AdaptiveScaffold(
    destinations: _destinations,
    selectedIndex: 0,
    onDestinationSelected: (_) {},
    list: ListView.builder(
      key: const Key('list'),
      itemCount: 100,
      itemBuilder: (_, i) => SizedBox(height: 48, child: Text('item $i')),
    ),
    content: open
        ? const Material(
            key: Key('content'),
            child: TextField(key: Key('draft')),
          )
        : null,
    side: side ? const Text('side', key: Key('side')) : null,
    onSideDismiss: onSideDismiss,
    placeholder: const Center(child: Text('Nothing open')),
  ),
);

Future<void> _size(WidgetTester tester, double width) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 800);
  await tester.pump();
}

/// Finders skip offstage subtrees, so this is "shown in this layout".
bool _visible(WidgetTester tester, Key key) =>
    find.byKey(key).evaluate().isNotEmpty;

void main() {
  tearDown(() {
    final view = TestWidgetsFlutterBinding.instance.platformDispatcher.views;
    for (final v in view) {
      v.resetPhysicalSize();
      v.resetDevicePixelRatio();
    }
  });

  test('layouts follow the window width', () {
    expect(PircLayout.forWidth(375), PircLayout.compact);
    expect(PircLayout.forWidth(599), PircLayout.compact);
    expect(PircLayout.forWidth(600), PircLayout.portrait);
    expect(PircLayout.forWidth(700), PircLayout.portrait);
    expect(PircLayout.forWidth(1000), PircLayout.landscape);
    expect(PircLayout.forWidth(1199), PircLayout.landscape);
    expect(PircLayout.forWidth(1300), PircLayout.desktop);
  });

  testWidgets('375: one screen with a bottom tab bar', (tester) async {
    await _size(tester, 375);
    await tester.pumpWidget(_frame());
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(_visible(tester, const Key('list')), isTrue);
    expect(find.text('3'), findsOneWidget, reason: 'tab badge');
    await tester.pumpWidget(_frame(open: true));
    // The list stays painted on the first enter frame while the incoming
    // content is still at +100%, but it is inert to pointer, focus and
    // semantics. Once settled it is offstage again.
    expect(_visible(tester, const Key('list')), isTrue);
    expect(_visible(tester, const Key('content')), isTrue);
    final list = find.byKey(const Key('list'));
    expect(
      tester
          .widgetList<IgnorePointer>(
            find.ancestor(of: list, matching: find.byType(IgnorePointer)),
          )
          .any((w) => w.ignoring),
      isTrue,
    );
    expect(
      tester
          .widgetList<ExcludeFocus>(
            find.ancestor(of: list, matching: find.byType(ExcludeFocus)),
          )
          .any((w) => w.excluding),
      isTrue,
    );
    expect(
      tester
          .widgetList<ExcludeSemantics>(
            find.ancestor(of: list, matching: find.byType(ExcludeSemantics)),
          )
          .any((w) => w.excluding),
      isTrue,
    );
    expect(find.byKey(const Key('list')), findsOneWidget);
    await tester.pumpAndSettle();
    expect(_visible(tester, const Key('list')), isFalse);
    expect(_visible(tester, const Key('content')), isTrue);
  });

  testWidgets('enter and exit measure half-frame content, list and scrim', (
    tester,
  ) async {
    await _size(tester, 375);
    final colors = PircColorTokens(PircTheme.colors(Brightness.light));
    await tester.pumpWidget(_frame());
    await tester.pumpWidget(_frame(open: true));
    await tester.pump(const Duration(milliseconds: 150));
    final enter = PircMotion.enterCurve.transform(0.5);
    expect(
      tester.getTopLeft(find.byKey(const Key('content'))).dx,
      closeTo((1 - enter) * 375, 0.2),
    );
    expect(
      tester.getTopLeft(find.byKey(const Key('list'))).dx,
      closeTo(-0.26 * enter * 375, 0.2),
    );
    expect(
      tester.widget<ColoredBox>(find.byKey(PircPaneKeys.scrim)).color.a,
      closeTo(colors['scrim.push'].a * enter, 0.001),
    );
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.byKey(const Key('content'))).dx,
      closeTo(0, 0.01),
    );
    await tester.pumpWidget(_frame(open: false));
    await tester.pump(const Duration(milliseconds: 100));
    final exit = PircMotion.exitCurve.transform(0.5);
    expect(
      tester.getTopLeft(find.byKey(const Key('content'))).dx,
      closeTo(exit * 375, 0.2),
    );
    expect(
      tester.getTopLeft(find.byKey(const Key('list'))).dx,
      closeTo(-0.26 * (1 - exit) * 375, 0.2),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('content')), findsNothing);
    expect(find.byKey(const Key('list')), findsOneWidget);
  });

  testWidgets('reduced motion cold start with no open item shows the list', (
    tester,
  ) async {
    await _size(tester, 375);
    await tester.pumpWidget(
      PircMotionScope(
        preference: PircMotionPreference.reduced,
        child: _frame(),
      ),
    );
    expect(find.byKey(const Key('list')), findsOneWidget);
    expect(find.byKey(const Key('content')), findsNothing);
    expect(tester.getTopLeft(find.byKey(const Key('list'))).dx, 0);
    expect(find.text('Nothing open'), findsNothing);
  });

  testWidgets('700: rail and one pane; info slides over at 440', (
    tester,
  ) async {
    await _size(tester, 700);
    await tester.pumpWidget(_frame(open: true, side: true));
    expect(find.text('Calendar'), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
    expect(tester.getTopLeft(find.byKey(const Key('content'))).dx, 76 + 1);
    expect(_visible(tester, const Key('list')), isFalse);
    expect(_visible(tester, const Key('content')), isTrue);
    expect(tester.getTopRight(find.byKey(const Key('side'))).dx, 700);
    expect(tester.getTopLeft(find.byKey(const Key('side'))).dx, 700 - 440);
  });

  testWidgets('700: tapping outside the 440 pane dismisses it', (tester) async {
    await _size(tester, 700);
    var dismissed = false;
    await tester.pumpWidget(
      _frame(open: true, side: true, onSideDismiss: () => dismissed = true),
    );
    await tester.tapAt(const Offset(100, 200));
    expect(dismissed, isTrue);
  });

  testWidgets('1000: list 320 and content; side replaces content', (
    tester,
  ) async {
    await _size(tester, 1000);
    await tester.pumpWidget(_frame(open: true));
    expect(tester.getSize(find.byKey(const Key('list'))).width, 320);
    expect(_visible(tester, const Key('content')), isTrue);
    await tester.pumpWidget(_frame(open: true, side: true));
    await tester.pumpAndSettle();
    expect(_visible(tester, const Key('content')), isFalse);
    expect(_visible(tester, const Key('side')), isTrue);
  });

  testWidgets('1300: rail 72, list 340, content max 760 and side 400', (
    tester,
  ) async {
    await _size(tester, 1300);
    await tester.pumpWidget(_frame());
    expect(find.text('Nothing open'), findsOneWidget);
    await tester.pumpWidget(_frame(open: true));
    expect(tester.getTopLeft(find.byKey(const Key('list'))).dx, 72 + 1);
    expect(tester.getSize(find.byKey(const Key('list'))).width, 340);
    expect(tester.getSize(find.byKey(const Key('content'))).width, 760);
    await tester.pumpWidget(_frame(open: true, side: true));
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byKey(const Key('side'))).width, 400);
    expect(_visible(tester, const Key('side')), isTrue);
    expect(tester.getTopRight(find.byKey(const Key('side'))).dx, 1300);
  });

  testWidgets('a layout change keeps the draft and the list position', (
    tester,
  ) async {
    await _size(tester, 1300);
    await tester.pumpWidget(_frame(open: true));
    await tester.enterText(find.byKey(const Key('draft')), 'half a thought');
    await tester.drag(find.byKey(const Key('list')), const Offset(0, -480));
    await tester.pump();
    final listState = tester.state<ScrollableState>(
      find.descendant(
        of: find.byKey(const Key('list')),
        matching: find.byType(Scrollable),
      ),
    );
    final offset = listState.position.pixels;
    expect(offset, greaterThan(0));
    for (final width in [1000.0, 700.0, 375.0, 1300.0]) {
      await _size(tester, width);
      expect(find.text('half a thought'), findsOneWidget, reason: '$width');
    }
    final after = tester.state<ScrollableState>(
      find.descendant(
        of: find.byKey(const Key('list')),
        matching: find.byType(Scrollable),
      ),
    );
    expect(identical(after, listState), isTrue);
    expect(after.position.pixels, offset);
  });

  testWidgets('rail selected and unselected colors follow the theme tokens', (
    tester,
  ) async {
    await _size(tester, 1300);
    for (final brightness in Brightness.values) {
      final theme = PircTheme.of(brightness);
      final colors = PircColorTokens(PircTheme.colors(brightness));
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: AdaptiveScaffold(
            destinations: _destinations,
            selectedIndex: 0,
            onDestinationSelected: (_) {},
            list: const SizedBox(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final selectedIcon = tester.element(
        find.byIcon(Icons.chat_bubble_outline).first,
      );
      expect(
        IconTheme.of(selectedIcon).color,
        colors['accent.onSoft'],
        reason: '$brightness selected icon',
      );
      expect(
        tester.widget<Text>(find.text('Chat')).style?.color,
        colors['accent.onSoft'],
        reason: '$brightness selected label',
      );
      final unselectedIcon = tester.element(
        find.byIcon(Icons.work_outline).first,
      );
      expect(
        IconTheme.of(unselectedIcon).color,
        colors['text.muted'],
        reason: '$brightness unselected icon',
      );
      expect(
        tester.widget<Text>(find.text('Work')).style?.color,
        colors['text.muted'],
        reason: '$brightness unselected label',
      );
    }
  });

  testWidgets('tab counts keep icons and labels centered inside every width, '
      'selected tab and text scale', (tester) async {
    for (final width in [320.0, 375.0, 700.0, 1300.0]) {
      final rail = width >= 600;
      final railWidth = PircLayout.forWidth(width).railWidth;
      final slotWidth = rail ? railWidth : width / 4;
      for (final badge in [0, 1, 12, 100]) {
        for (final scale in [1.0, 1.3, 2.0]) {
          await _size(tester, width);
          for (var selected = 0; selected < 4; selected++) {
            await tester.pumpWidget(
              _tabsFrame(
                badge: badge,
                selectedIndex: selected,
                textScale: scale,
              ),
            );
            await tester.pumpAndSettle();
            final reason =
                'w=$width badge=$badge scale=$scale selected=$selected';
            expect(tester.takeException(), isNull, reason: reason);
            final scaffold = find.byType(AdaptiveScaffold);
            final badges = find.descendant(
              of: scaffold,
              matching: find.byType(Badge),
            );
            expect(
              badges,
              badge == 0 ? findsNothing : findsNWidgets(3),
              reason: reason,
            );
            for (var i = 0; i < 4; i++) {
              final iconRect = tester.getRect(
                find.descendant(
                  of: scaffold,
                  matching: find.byIcon(_tabIcons[i]),
                ),
              );
              final label = find.descendant(
                of: scaffold,
                matching: find.text(_tabLabels[i]),
              );
              expect(label, findsOneWidget, reason: '$reason tab $i');
              final labelRect = tester.getRect(label);
              final center = rail ? railWidth / 2 : slotWidth * (i + 0.5);
              expect(
                iconRect.center.dx,
                closeTo(center, 0.01),
                reason: '$reason icon $i center',
              );
              expect(
                labelRect.center.dx,
                closeTo(center, 0.01),
                reason: '$reason label $i center',
              );
              expect(
                iconRect.bottom,
                lessThanOrEqualTo(labelRect.top),
                reason: '$reason icon $i above its label',
              );
              final itemLeft = rail ? 0.0 : slotWidth * i;
              expect(
                labelRect.left,
                greaterThanOrEqualTo(itemLeft - 0.01),
                reason: '$reason label $i left clip',
              );
              expect(
                labelRect.right,
                lessThanOrEqualTo(itemLeft + slotWidth + 0.01),
                reason: '$reason label $i right clip',
              );
            }
            if (badge == 0) continue;
            final expected = badge > 99 ? '99+' : '$badge';
            final navBar = rail
                ? null
                : tester.getRect(find.byType(NavigationBar));
            for (var i = 0; i < 3; i++) {
              final badgeFinder = badges.at(i);
              final badgeBox = find.descendant(
                of: badgeFinder,
                matching: find.byType(Container),
              );
              expect(badgeBox, findsOneWidget, reason: '$reason badge $i');
              final badgeRect = tester.getRect(badgeBox);
              final iconRect = tester.getRect(
                find.descendant(
                  of: scaffold,
                  matching: find.byIcon(_tabIcons[i]),
                ),
              );
              final labelRect = tester.getRect(
                find.descendant(
                  of: scaffold,
                  matching: find.text(_tabLabels[i]),
                ),
              );
              final itemRect = rail
                  ? tester.getRect(
                      find.ancestor(
                        of: find.text(_tabLabels[i]),
                        matching: find.byType(InkWell),
                      ),
                    )
                  : Rect.fromLTRB(
                      slotWidth * i,
                      navBar!.top,
                      slotWidth * (i + 1),
                      navBar.bottom,
                    );
              expect(
                badgeRect.left,
                greaterThanOrEqualTo(itemRect.left - 0.01),
                reason: '$reason badge $i left clip',
              );
              expect(
                badgeRect.right,
                lessThanOrEqualTo(itemRect.right + 0.01),
                reason: '$reason badge $i right clip',
              );
              if (rail) {
                expect(
                  badgeRect.top,
                  greaterThanOrEqualTo(itemRect.top - 0.01),
                  reason: '$reason badge $i top clip',
                );
                expect(
                  badgeRect.bottom,
                  lessThanOrEqualTo(itemRect.bottom + 0.01),
                  reason: '$reason badge $i bottom clip',
                );
              } else {
                // The Material bar lays its label out with the test font
                // metrics, so only check the painted badge stays on screen.
                expect(
                  badgeRect.top,
                  greaterThanOrEqualTo(0),
                  reason: '$reason badge $i top clip',
                );
                expect(
                  badgeRect.bottom,
                  lessThanOrEqualTo(
                    tester.view.physicalSize.height /
                        tester.view.devicePixelRatio,
                  ),
                  reason: '$reason badge $i bottom clip',
                );
              }
              expect(
                badgeRect.overlaps(labelRect),
                isFalse,
                reason: '$reason badge $i covers its label',
              );
              expect(
                badgeRect.overlaps(iconRect),
                isTrue,
                reason: '$reason badge $i sits on its icon',
              );
              expect(
                badgeRect.right,
                greaterThanOrEqualTo(iconRect.right),
                reason: '$reason badge $i is right aligned',
              );
              expect(
                badgeRect.top,
                lessThanOrEqualTo(iconRect.top),
                reason: '$reason badge $i is top aligned',
              );
              expect(
                find.descendant(of: badgeFinder, matching: find.text(expected)),
                findsOneWidget,
                reason: '$reason badge $i text',
              );
            }
          }
        }
      }
    }
  });

  testWidgets(
    'tabs keep focus and selected semantics without a selected fill',
    (tester) async {
      final semantics = tester.ensureSemantics();
      try {
        for (final width in [375.0, 700.0]) {
          await _size(tester, width);
          var selected = -1;
          await tester.pumpWidget(
            _tabsFrame(
              badge: 0,
              selectedIndex: 1,
              onSelected: (index) => selected = index,
            ),
          );
          await tester.pumpAndSettle();
          final reason = 'w=$width';
          expect(
            tester
                .getSemantics(find.text('Work'))
                .getSemanticsData()
                .flagsCollection
                .isSelected,
            ui.Tristate.isTrue,
            reason: '$reason selected tab semantics',
          );
          expect(
            tester
                .getSemantics(find.text('Chat'))
                .getSemanticsData()
                .flagsCollection
                .isSelected,
            ui.Tristate.isFalse,
            reason: '$reason unselected tab semantics',
          );
          final focus = Focus.of(tester.element(find.text('Work')));
          expect(focus.canRequestFocus, isTrue, reason: '$reason focusable');
          focus.requestFocus();
          await tester.pump();
          expect(focus.hasFocus, isTrue, reason: '$reason focus reached');
          if (width >= 600) {
            final item = find.ancestor(
              of: find.text('Work'),
              matching: find.byType(InkWell),
            );
            expect(
              find.descendant(of: item, matching: find.byType(Container)),
              findsNothing,
              reason: '$reason selected rail tab has no fill',
            );
          } else {
            final indicators = tester.widgetList<NavigationIndicator>(
              find.descendant(
                of: find.byType(AdaptiveScaffold),
                matching: find.byType(NavigationIndicator),
              ),
            );
            expect(indicators, isNotEmpty, reason: reason);
            for (final indicator in indicators) {
              expect(
                indicator.color,
                Colors.transparent,
                reason: '$reason selected bar has no fill',
              );
            }
          }
          await tester.tap(find.text('Activity'));
          await tester.pumpAndSettle();
          expect(selected, 2, reason: '$reason tap still selects');
        }
      } finally {
        semantics.dispose();
      }
    },
  );

  testWidgets(
    'bottom tab indicator is a 20x3 accent line above the selected icon',
    (tester) async {
      await _size(tester, 375);
      for (final brightness in Brightness.values) {
        final colors = PircColorTokens(PircTheme.colors(brightness));
        await tester.pumpWidget(
          _tabsFrame(badge: 100, selectedIndex: 1, brightness: brightness),
        );
        await tester.pumpAndSettle();
        final indicatorFinder = find.byKey(PircNavigationKeys.indicator);
        expect(indicatorFinder, findsOneWidget);
        final indicator = tester.getRect(indicatorFinder);
        expect(indicator.size, const Size(20, 3));
        final scaffold = find.byType(AdaptiveScaffold);
        final icon = tester.getRect(
          find.descendant(of: scaffold, matching: find.byIcon(_tabIcons[1])),
        );
        expect(indicator.center.dx, closeTo(icon.center.dx, 0.001));
        expect(indicator.bottom, lessThanOrEqualTo(icon.top));
        final badges = find.descendant(
          of: scaffold,
          matching: find.byType(Badge),
        );
        final badge = tester.getRect(
          find.descendant(of: badges.at(1), matching: find.byType(Container)),
        );
        expect(
          indicator.overlaps(badge),
          isFalse,
          reason: '$brightness indicator clears the badge',
        );
        expect(indicator.bottom, lessThan(badge.top));
        final decorated = tester.widget<DecoratedBox>(
          find.descendant(
            of: indicatorFinder,
            matching: find.byType(DecoratedBox),
          ),
        );
        final decoration = decorated.decoration as BoxDecoration;
        expect(decoration.color, colors['accent.default']);
        expect(decoration.borderRadius, BorderRadius.circular(1.5));
        final selectedLabel = tester.widget<Text>(find.text('Work'));
        final unselectedLabel = tester.widget<Text>(find.text('Chat'));
        expect(selectedLabel.style?.fontWeight, FontWeight.w600);
        expect(unselectedLabel.style?.fontWeight, FontWeight.w500);
        expect(
          selectedLabel.style!.fontWeight!.value,
          greaterThan(unselectedLabel.style!.fontWeight!.value),
        );
      }
    },
  );

  testWidgets('indicator clears badges at every text scale and stays off '
      'the rail', (tester) async {
    for (final width in [320.0, 375.0]) {
      await _size(tester, width);
      for (final scale in [1.0, 1.3, 2.0]) {
        for (final badge in [1, 12, 100]) {
          await tester.pumpWidget(
            _tabsFrame(badge: badge, selectedIndex: 0, textScale: scale),
          );
          await tester.pumpAndSettle();
          final reason = 'w=$width scale=$scale badge=$badge';
          expect(tester.takeException(), isNull, reason: reason);
          final indicatorFinder = find.byKey(PircNavigationKeys.indicator);
          final indicator = tester.getRect(indicatorFinder);
          expect(indicator.size, const Size(20, 3), reason: reason);
          final scaffold = find.byType(AdaptiveScaffold);
          final icon = tester.getRect(
            find.descendant(of: scaffold, matching: find.byIcon(_tabIcons[0])),
          );
          expect(
            indicator.center.dx,
            closeTo(icon.center.dx, 0.001),
            reason: reason,
          );
          final badges = find.descendant(
            of: scaffold,
            matching: find.byType(Badge),
          );
          final badgeRect = tester.getRect(
            find.descendant(of: badges.first, matching: find.byType(Container)),
          );
          expect(
            indicator.overlaps(badgeRect),
            isFalse,
            reason: '$reason badge overlap',
          );
          expect(
            indicator.bottom,
            lessThan(badgeRect.top),
            reason: '$reason badge gap',
          );
        }
      }
    }
    await _size(tester, 700);
    await tester.pumpWidget(_tabsFrame(badge: 12, selectedIndex: 1));
    await tester.pumpAndSettle();
    expect(find.byKey(PircNavigationKeys.indicator), findsNothing);
    expect(
      tester.widget<Text>(find.text('Work')).style?.fontWeight,
      FontWeight.w400,
      reason: 'the rail keeps its existing label weight',
    );
  });

  testWidgets('indicator follows RTL slot centers inside safe area padding', (
    tester,
  ) async {
    await _size(tester, 375);
    const padding = EdgeInsets.fromLTRB(8, 0, 12, 34);
    final slotWidth = (375 - padding.horizontal) / 4;
    for (final index in [0, 3]) {
      await tester.pumpWidget(
        _tabsFrame(
          badge: 12,
          selectedIndex: index,
          textDirection: TextDirection.rtl,
          padding: padding,
        ),
      );
      await tester.pumpAndSettle();
      final nav = tester.getRect(find.byType(NavigationBar));
      expect(nav.bottom, closeTo(800, 0.01));
      expect(nav.height, closeTo(PircSize.tabBarHeight + 34, 0.01));
      final indicator = tester.getRect(
        find.byKey(PircNavigationKeys.indicator),
      );
      final icon = tester.getRect(
        find.descendant(
          of: find.byType(AdaptiveScaffold),
          matching: find.byIcon(_tabIcons[index]),
        ),
      );
      expect(
        indicator.center.dx,
        closeTo(icon.center.dx, 0.001),
        reason: 'rtl selected $index',
      );
      final expectedCenter =
          padding.left + (375 - padding.horizontal) - slotWidth * (index + 0.5);
      expect(indicator.center.dx, closeTo(expectedCenter, 0.001));
      expect(indicator.top, greaterThanOrEqualTo(nav.top));
    }
  });

  testWidgets('indicator slides between tabs only with full motion', (
    tester,
  ) async {
    await _size(tester, 375);
    final indicator = find.byKey(PircNavigationKeys.indicator);
    double centerX() => tester.getCenter(indicator).dx;
    double slotCenter(int index) => 375 * (index + 0.5) / 4;
    Future<void> pumpAt(
      PircMotionPreference motion,
      int selected, {
      bool disableAnimations = false,
    }) => tester.pumpWidget(
      _tabsFrame(
        badge: 0,
        selectedIndex: selected,
        motion: motion,
        disableAnimations: disableAnimations,
      ),
    );

    await pumpAt(PircMotionPreference.full, 0);
    await tester.pumpAndSettle();
    expect(centerX(), closeTo(slotCenter(0), 0.001));
    await pumpAt(PircMotionPreference.full, 2);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    final middle = centerX();
    expect(middle, greaterThan(slotCenter(0)));
    expect(middle, lessThan(slotCenter(2)));
    await tester.pumpAndSettle();
    expect(centerX(), closeTo(slotCenter(2), 0.001));

    for (final (motion, disable) in [
      (PircMotionPreference.reduced, false),
      (PircMotionPreference.off, false),
      (PircMotionPreference.full, true),
    ]) {
      await pumpAt(motion, 0, disableAnimations: disable);
      await tester.pumpAndSettle();
      await pumpAt(motion, 3, disableAnimations: disable);
      await tester.pump();
      final reason = '$motion disableAnimations=$disable';
      expect(centerX(), closeTo(slotCenter(3), 0.001), reason: reason);
      await tester.pump(const Duration(milliseconds: 150));
      expect(centerX(), closeTo(slotCenter(3), 0.001), reason: reason);
    }

    await pumpAt(PircMotionPreference.full, 0);
    await tester.pumpAndSettle();
    await pumpAt(PircMotionPreference.full, 2);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(centerX(), lessThan(slotCenter(2)));
    await pumpAt(PircMotionPreference.off, 2);
    await tester.pump();
    expect(centerX(), closeTo(slotCenter(2), 0.001));
  });

  testWidgets('dark theme builds the frame', (tester) async {
    await _size(tester, 1000);
    await tester.pumpWidget(
      MaterialApp(
        theme: PircTheme.of(Brightness.dark),
        home: AdaptiveScaffold(
          destinations: _destinations,
          selectedIndex: 1,
          onDestinationSelected: (_) {},
          list: const SizedBox(),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'rail scrolls to every tab when the keyboard reduces the height',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(812, 375);
      addTearDown(tester.view.reset);
      var selected = -1;
      await tester.pumpWidget(
        _tabsFrame(
          badge: 100,
          selectedIndex: 0,
          keyboardInset: 120,
          onSelected: (index) => selected = index,
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final scroll = find.descendant(
        of: find.byType(AdaptiveScaffold),
        matching: find.byType(SingleChildScrollView),
      );
      expect(scroll, findsOneWidget);
      final position = tester
          .state<ScrollableState>(
            find.descendant(of: scroll, matching: find.byType(Scrollable)),
          )
          .position;
      final viewport = tester.getRect(scroll);
      expect(viewport.height, closeTo(255, 0.01));
      expect(position.maxScrollExtent, closeTo(9, 0.01));
      expect(
        tester.getRect(find.text('Calendar')).bottom,
        greaterThan(viewport.bottom),
        reason: 'the last tab starts clipped in the reduced rail',
      );
      for (var index = 0; index < _tabLabels.length; index++) {
        await tester.ensureVisible(find.text(_tabLabels[index]));
        await tester.pumpAndSettle();
        final label = tester.getRect(find.text(_tabLabels[index]));
        expect(label.top, greaterThanOrEqualTo(viewport.top - 0.01));
        expect(label.bottom, lessThanOrEqualTo(viewport.bottom + 0.01));
        await tester.tap(find.text(_tabLabels[index]));
        await tester.pumpAndSettle();
        expect(selected, index);
      }
    },
  );

  testWidgets('rail scrolls when its height is directly constrained', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(812, 900);
    addTearDown(tester.view.reset);
    var selected = -1;
    await tester.pumpWidget(
      _tabsFrame(
        badge: 12,
        selectedIndex: 0,
        onSelected: (index) => selected = index,
      ),
    );
    await tester.pumpAndSettle();
    final scroll = find.descendant(
      of: find.byType(AdaptiveScaffold),
      matching: find.byType(SingleChildScrollView),
    );
    final state = tester.state<ScrollableState>(
      find.descendant(of: scroll, matching: find.byType(Scrollable)),
    );
    expect(state.position.maxScrollExtent, 0);
    tester.view.physicalSize = const Size(812, 180);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final viewport = tester.getRect(scroll);
    expect(viewport.height, closeTo(180, 0.01));
    expect(state.position.maxScrollExtent, closeTo(84, 0.01));
    for (var index = 0; index < _tabLabels.length; index++) {
      await tester.ensureVisible(find.text(_tabLabels[index]));
      await tester.pumpAndSettle();
      final label = tester.getRect(find.text(_tabLabels[index]));
      expect(label.top, greaterThanOrEqualTo(viewport.top - 0.01));
      expect(label.bottom, lessThanOrEqualTo(viewport.bottom + 0.01));
      await tester.tap(find.text(_tabLabels[index]));
      await tester.pumpAndSettle();
      expect(selected, index);
    }
  });
}
