import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_ui/pirc_ui.dart';

const _icons = [
  Icons.chat_bubble_outline,
  Icons.work_outline,
  Icons.notifications_none,
  Icons.calendar_today_outlined,
];

const _labels = ['Chat', 'Work', 'Activity', 'Calendar'];

List<PircDestination> _destinations({int chatBadge = 0}) => [
  PircDestination(icon: _icons[0], label: _labels[0], badge: chatBadge),
  PircDestination(icon: _icons[1], label: _labels[1]),
  PircDestination(icon: _icons[2], label: _labels[2]),
  PircDestination(icon: _icons[3], label: _labels[3]),
];

class _Harness extends StatefulWidget {
  const _Harness({
    super.key,
    required this.width,
    this.preference = PircMotionPreference.full,
    this.chatBadge = 0,
    this.onSelected,
  });

  final double width;
  final PircMotionPreference preference;
  final int chatBadge;
  final ValueChanged<int>? onSelected;

  @override
  State<_Harness> createState() => _HarnessState();
}

class _HarnessState extends State<_Harness> {
  late PircMotionPreference preference = widget.preference;
  late List<PircDestination> destinations = _destinations(
    chatBadge: widget.chatBadge,
  );
  int selected = 0;

  void setPreference(PircMotionPreference value) {
    setState(() => preference = value);
  }

  void setSelected(int index) {
    widget.onSelected?.call(index);
    setState(() => selected = index);
  }

  void setChatBadge(int? badge) {
    final old = destinations[0];
    setState(() {
      destinations = [
        PircDestination(
          icon: old.icon,
          selectedIcon: old.selectedIcon,
          label: old.label,
          badge: badge,
        ),
        ...destinations.skip(1),
      ];
    });
  }

  void rebuildSameCounts() {
    setState(() {
      destinations = [
        for (final d in destinations)
          PircDestination(
            icon: d.icon,
            selectedIcon: d.selectedIcon,
            label: d.label,
            badge: d.badge,
          ),
      ];
    });
  }

  @override
  Widget build(BuildContext context) {
    return MediaQuery(
      data: MediaQueryData(size: Size(widget.width, 800), devicePixelRatio: 1),
      child: MaterialApp(
        theme: PircTheme.of(Brightness.light),
        home: PircMotionScope(
          preference: preference,
          child: AdaptiveScaffold(
            destinations: destinations,
            selectedIndex: selected,
            onDestinationSelected: setSelected,
            list: const SizedBox.expand(),
          ),
        ),
      ),
    );
  }
}

void _setWidth(WidgetTester tester, double width) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 800);
  addTearDown(tester.view.reset);
}

Future<_HarnessState> _pumpHarness(
  WidgetTester tester, {
  required double width,
  PircMotionPreference preference = PircMotionPreference.full,
  int chatBadge = 0,
  ValueChanged<int>? onSelected,
}) async {
  _setWidth(tester, width);
  final key = GlobalKey<_HarnessState>();
  await tester.pumpWidget(
    _Harness(
      key: key,
      width: width,
      preference: preference,
      chatBadge: chatBadge,
      onSelected: onSelected,
    ),
  );
  await tester.pumpAndSettle();
  return key.currentState!;
}

Color? _labelColor(WidgetTester tester, String label) =>
    tester.widget<Text>(find.text(label)).style?.color;

double _iconScale(WidgetTester tester, String label) {
  final transform = tester.widget<Transform>(
    find.byKey(ValueKey('tab-icon-bounce-$label')),
  );
  return transform.transform.entry(0, 0);
}

Finder _badgeOf(IconData icon) =>
    find.ancestor(of: find.byIcon(icon), matching: find.byType(PircTabBadge));

double _badgeScale(WidgetTester tester, IconData icon) {
  final transform = tester.widget<Transform>(
    find.descendant(
      of: _badgeOf(icon),
      matching: find.byKey(const ValueKey('tab-badge-scale')),
    ),
  );
  return transform.transform.entry(0, 0);
}

double _badgeOpacity(WidgetTester tester, IconData icon) {
  final opacity = tester.widget<Opacity>(
    find.descendant(of: _badgeOf(icon), matching: find.byType(Opacity)),
  );
  return opacity.opacity;
}

void main() {
  group('tab selection motion', () {
    for (final width in [375.0, 700.0]) {
      testWidgets(
        '${width.toInt()} px: selected icon bounces over 420 ms and label '
        'color crosses over 250 ms',
        (tester) async {
          final state = await _pumpHarness(tester, width: width);
          final colors = PircColorTokens(PircTheme.colors(Brightness.light));
          final selected = colors['accent.onSoft'];
          final muted = colors['text.muted'];

          expect(_iconScale(tester, 'Work'), 1);
          expect(_labelColor(tester, 'Work'), muted);
          expect(_labelColor(tester, 'Chat'), selected);

          state.setSelected(1);
          await tester.pump();
          expect(_iconScale(tester, 'Work'), 1);
          expect(_labelColor(tester, 'Work'), muted);

          // Quarter of the way through: the text color is between the two
          // tones, and the new icon has started its bounce while the previous
          // icon stays still.
          await tester.pump(const Duration(milliseconds: 125));
          expect(_labelColor(tester, 'Work'), isNot(muted));
          expect(_labelColor(tester, 'Work'), isNot(selected));
          expect(_iconScale(tester, 'Work'), greaterThan(1));
          expect(_iconScale(tester, 'Chat'), 1);

          // 45% of 420 ms is the 1.14 peak.
          await tester.pump(const Duration(milliseconds: 64));
          expect(_iconScale(tester, 'Work'), closeTo(1.14, 0.01));

          // 250 ms is the label color target.
          await tester.pump(const Duration(milliseconds: 61));
          expect(_labelColor(tester, 'Work'), selected);
          expect(_labelColor(tester, 'Chat'), muted);

          // 420 ms ends the bounce at rest.
          await tester.pump(const Duration(milliseconds: 170));
          expect(_iconScale(tester, 'Work'), closeTo(1, 0.001));
          expect(tester.takeException(), isNull);
        },
      );
    }

    testWidgets(
      'reduced motion keeps a 150 ms linear label fade and no bounce',
      (tester) async {
        final state = await _pumpHarness(
          tester,
          width: 375,
          preference: PircMotionPreference.reduced,
        );
        final colors = PircColorTokens(PircTheme.colors(Brightness.light));
        final selected = colors['accent.onSoft'];
        final muted = colors['text.muted'];

        state.setSelected(1);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 75));
        expect(_iconScale(tester, 'Work'), 1);
        expect(_labelColor(tester, 'Work'), Color.lerp(muted, selected, 0.5));
        await tester.pump(const Duration(milliseconds: 75));
        expect(_labelColor(tester, 'Work'), selected);
        expect(_iconScale(tester, 'Work'), 1);
      },
    );

    testWidgets('motion off jumps straight to the selected state', (
      tester,
    ) async {
      final state = await _pumpHarness(
        tester,
        width: 375,
        preference: PircMotionPreference.off,
      );
      final colors = PircColorTokens(PircTheme.colors(Brightness.light));

      state.setSelected(1);
      await tester.pump();
      expect(_labelColor(tester, 'Work'), colors['accent.onSoft']);
      expect(_labelColor(tester, 'Chat'), colors['text.muted']);
      expect(_iconScale(tester, 'Work'), 1);
      await tester.pump(const Duration(milliseconds: 100));
      expect(_iconScale(tester, 'Work'), 1);
    });

    testWidgets('changing the motion preference midway finishes at the target '
        'without replay', (tester) async {
      final state = await _pumpHarness(tester, width: 375);
      final colors = PircColorTokens(PircTheme.colors(Brightness.light));

      state.setSelected(1);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(_iconScale(tester, 'Work'), greaterThan(1));
      expect(_labelColor(tester, 'Work'), isNot(colors['accent.onSoft']));

      state.setPreference(PircMotionPreference.off);
      await tester.pump();
      expect(_iconScale(tester, 'Work'), 1);
      expect(_labelColor(tester, 'Work'), colors['accent.onSoft']);

      state.setPreference(PircMotionPreference.full);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(_iconScale(tester, 'Work'), 1);
      expect(_labelColor(tester, 'Work'), colors['accent.onSoft']);
    });
  });

  testWidgets('only the selected tab has the soft pill, and it fades with the '
      'selection', (tester) async {
    Color? pill(String label) =>
        (tester
                    .widget<Container>(find.byKey(ValueKey('tab-pill-$label')))
                    .decoration!
                as BoxDecoration)
            .color;
    for (final width in [375.0, 700.0]) {
      final state = await _pumpHarness(tester, width: width);
      final soft = PircColorTokens(
        PircTheme.colors(Brightness.light),
      )['accent.soft'];
      expect(pill('Chat'), soft);
      for (final label in _labels.skip(1)) {
        expect(pill(label)!.a, 0, reason: label);
      }

      state.setSelected(1);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(pill('Work')!.a, inExclusiveRange(0, 1));
      expect(pill('Chat')!.a, inExclusiveRange(0, 1));
      await tester.pumpAndSettle();
      expect(pill('Work'), soft);
      expect(pill('Chat')!.a, 0);
    }
  });

  group('tab badge motion', () {
    testWidgets('new badge pops 0.4 to 1.12 to 1 over 400 ms', (tester) async {
      final state = await _pumpHarness(tester, width: 375);
      final badge = _badgeOf(_icons[0]);
      expect(
        find.descendant(of: badge, matching: find.text('3')),
        findsNothing,
      );

      state.setChatBadge(3);
      await tester.pump();
      expect(
        find.descendant(of: badge, matching: find.text('3')),
        findsOneWidget,
      );
      expect(_badgeScale(tester, _icons[0]), closeTo(0.4, 0.001));
      expect(_badgeOpacity(tester, _icons[0]), closeTo(0, 0.001));

      await tester.pump(const Duration(milliseconds: 280));
      expect(_badgeScale(tester, _icons[0]), closeTo(1.12, 0.01));
      expect(_badgeOpacity(tester, _icons[0]), closeTo(1, 0.001));

      await tester.pump(const Duration(milliseconds: 120));
      expect(_badgeScale(tester, _icons[0]), closeTo(1, 0.001));
      expect(_badgeOpacity(tester, _icons[0]), closeTo(1, 0.001));
    });

    testWidgets('badge number rolls up from 70% below over 320 ms and does not '
        'replay for unchanged counts', (tester) async {
      final state = await _pumpHarness(tester, width: 375, chatBadge: 3);
      final badge = _badgeOf(_icons[0]);
      expect(_badgeScale(tester, _icons[0]), closeTo(1, 0.001));

      state.setChatBadge(4);
      await tester.pump();
      expect(_badgeScale(tester, _icons[0]), closeTo(1, 0.001));
      final incoming = find
          .ancestor(
            of: find.descendant(of: badge, matching: find.text('4')),
            matching: find.byType(SlideTransition),
          )
          .first;
      expect(incoming, findsOneWidget);
      expect(
        tester.widget<SlideTransition>(incoming).position.value.dy,
        closeTo(0.7, 0.02),
      );

      await tester.pump(const Duration(milliseconds: 160));
      final mid = tester.widget<SlideTransition>(incoming).position.value.dy;
      expect(mid, greaterThan(0));
      expect(mid, lessThan(0.7));
      expect(
        find.descendant(of: badge, matching: find.text('3')),
        findsOneWidget,
      );

      await tester.pump(const Duration(milliseconds: 160));
      await tester.pump(const Duration(milliseconds: 1));
      expect(
        find.descendant(of: badge, matching: find.text('3')),
        findsNothing,
      );
      expect(
        find.descendant(of: badge, matching: find.text('4')),
        findsOneWidget,
      );
      expect(_badgeScale(tester, _icons[0]), closeTo(1, 0.001));

      // A parent rebuild with the same real count does not animate again.
      state.rebuildSameCounts();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(
        find.descendant(of: badge, matching: find.text('4')),
        findsOneWidget,
      );
      expect(_badgeScale(tester, _icons[0]), closeTo(1, 0.001));
      expect(
        find.descendant(of: badge, matching: find.text('3')),
        findsNothing,
      );
    });

    testWidgets('a rebuild while a new badge pops continues the same pop', (
      tester,
    ) async {
      final state = await _pumpHarness(tester, width: 375);
      state.setChatBadge(3);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      final before = _badgeScale(tester, _icons[0]);
      expect(before, greaterThan(0.4));
      expect(before, lessThan(1.12));

      state.rebuildSameCounts();
      await tester.pump();
      expect(_badgeScale(tester, _icons[0]), closeTo(before, 0.01));

      await tester.pump(const Duration(milliseconds: 100));
      expect(_badgeScale(tester, _icons[0]), greaterThan(before));
      await tester.pumpAndSettle();
      expect(_badgeScale(tester, _icons[0]), closeTo(1, 0.001));
    });

    testWidgets('badges cap the visible number at 99+ without rolling again', (
      tester,
    ) async {
      final state = await _pumpHarness(tester, width: 375, chatBadge: 99);
      final badge = _badgeOf(_icons[0]);
      expect(
        find.descendant(of: badge, matching: find.text('99')),
        findsOneWidget,
      );

      state.setChatBadge(100);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 320));
      await tester.pump(const Duration(milliseconds: 1));
      expect(
        find.descendant(of: badge, matching: find.text('99+')),
        findsOneWidget,
      );

      state.setChatBadge(101);
      await tester.pump();
      expect(
        find.descendant(of: badge, matching: find.text('99+')),
        findsOneWidget,
      );
      expect(_badgeScale(tester, _icons[0]), closeTo(1, 0.001));
      await tester.pump(const Duration(milliseconds: 100));
      expect(
        find.descendant(of: badge, matching: find.text('99+')),
        findsOneWidget,
      );
      expect(_badgeScale(tester, _icons[0]), closeTo(1, 0.001));
    });

    testWidgets(
      'reduced motion fades a new badge over 150 ms without scaling',
      (tester) async {
        final state = await _pumpHarness(
          tester,
          width: 375,
          preference: PircMotionPreference.reduced,
        );
        state.setChatBadge(3);
        await tester.pump();
        expect(_badgeScale(tester, _icons[0]), 1);
        expect(_badgeOpacity(tester, _icons[0]), closeTo(0, 0.001));

        await tester.pump(const Duration(milliseconds: 75));
        expect(_badgeScale(tester, _icons[0]), 1);
        expect(_badgeOpacity(tester, _icons[0]), closeTo(0.5, 0.02));

        await tester.pump(const Duration(milliseconds: 75));
        expect(_badgeScale(tester, _icons[0]), 1);
        expect(_badgeOpacity(tester, _icons[0]), closeTo(1, 0.001));
      },
    );

    testWidgets('motion off shows a new badge immediately', (tester) async {
      final state = await _pumpHarness(
        tester,
        width: 375,
        preference: PircMotionPreference.off,
      );
      state.setChatBadge(3);
      await tester.pump();
      expect(_badgeScale(tester, _icons[0]), 1);
      expect(_badgeOpacity(tester, _icons[0]), 1);
      await tester.pump(const Duration(milliseconds: 100));
      expect(_badgeScale(tester, _icons[0]), 1);
    });

    testWidgets('switching motion off during a pop shows the badge at rest', (
      tester,
    ) async {
      final state = await _pumpHarness(tester, width: 375);
      state.setChatBadge(3);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(_badgeScale(tester, _icons[0]), greaterThan(0.4));

      state.setPreference(PircMotionPreference.off);
      await tester.pump();
      expect(_badgeScale(tester, _icons[0]), 1);
      expect(_badgeOpacity(tester, _icons[0]), 1);
      await tester.pump(const Duration(milliseconds: 100));
      expect(_badgeScale(tester, _icons[0]), 1);
    });
  });

  group('optical rhythm', () {
    testWidgets('bottom bar and rail center the icon and label evenly with a '
        'tight gap and a smaller upper trailing badge', (tester) async {
      for (final width in [320.0, 375.0, 700.0, 1300.0]) {
        await _pumpHarness(tester, width: width, chatBadge: 3);
        final item = tester.getRect(
          find
              .ancestor(
                of: find.text('Chat'),
                matching: find.byWidgetPredicate((w) => w is InkResponse),
              )
              .first,
        );
        final icon = tester.getRect(find.byIcon(_icons[0]));
        final label = tester.getRect(find.text('Chat'));
        final pill = tester.getRect(
          find.byKey(const ValueKey('tab-pill-Chat')),
        );
        final reason = 'w=$width';
        expect(
          item.height,
          greaterThanOrEqualTo(PircSize.touchTargetMin),
          reason: reason,
        );
        expect(
          item.width,
          greaterThanOrEqualTo(PircSize.touchTargetMin),
          reason: reason,
        );
        expect(icon.center.dx, closeTo(label.center.dx, 0.01), reason: reason);
        expect(pill.height, PircSize.tabIndicatorHeight, reason: reason);
        expect(pill.center.dx, closeTo(icon.center.dx, 0.01), reason: reason);
        expect(pill.center.dy, closeTo(icon.center.dy, 0.01), reason: reason);
        expect(label.top - pill.bottom, closeTo(3, 0.6), reason: reason);
        final topGap = pill.top - item.top;
        final bottomGap = item.bottom - label.bottom;
        expect(topGap, closeTo(bottomGap, 0.6), reason: reason);

        final badge = tester.getRect(
          find.descendant(
            of: _badgeOf(_icons[0]),
            matching: find.byType(Container),
          ),
        );
        expect(badge.height, closeTo(14, 0.01), reason: reason);
        expect(badge.width, greaterThanOrEqualTo(14), reason: reason);
        expect(badge.left, closeTo(icon.right - 5, 0.6), reason: reason);
        // The middle of the icon stays free.
        expect(badge.left, greaterThan(icon.center.dx + 5), reason: reason);
        expect(badge.top, closeTo(icon.top - 3, 0.6), reason: reason);
        expect(badge.right, greaterThan(icon.right), reason: reason);
        expect(badge.top, lessThan(icon.top), reason: reason);
        expect(badge.bottom, lessThan(label.top), reason: reason);
        expect(badge.left, greaterThanOrEqualTo(item.left), reason: reason);
        expect(badge.right, lessThanOrEqualTo(item.right), reason: reason);
      }
    });

    testWidgets('three-digit tab badges stay inside the smaller pill', (
      tester,
    ) async {
      await _pumpHarness(tester, width: 320, chatBadge: 100);
      final badge = tester.getRect(
        find.descendant(
          of: _badgeOf(_icons[0]),
          matching: find.byType(Container),
        ),
      );
      expect(badge.height, closeTo(14, 0.01));
      expect(
        find.descendant(of: _badgeOf(_icons[0]), matching: find.text('99+')),
        findsOneWidget,
      );
      final icon = tester.getRect(find.byIcon(_icons[0]));
      expect(badge.right, lessThanOrEqualTo(icon.right + 24.5));
      expect(badge.right, lessThanOrEqualTo(320 / _icons.length));
    });
  });

  group('navigation accessibility', () {
    testWidgets('tabs expose tab roles, selection, counts, focus and keyboard '
        'activation in the bottom bar and rail', (tester) async {
      final semantics = tester.ensureSemantics();
      try {
        for (final width in [375.0, 700.0]) {
          var activations = 0;
          final state = await _pumpHarness(
            tester,
            width: width,
            chatBadge: 3,
            onSelected: (_) => activations++,
          );

          final chat = tester
              .getSemantics(find.text('Chat'))
              .getSemanticsData();
          expect(chat.role, ui.SemanticsRole.tab, reason: 'w=$width');
          expect(
            chat.flagsCollection.isSelected,
            ui.Tristate.isTrue,
            reason: 'w=$width',
          );
          expect(chat.label, contains('Chat'), reason: 'w=$width');
          expect(chat.label, contains('3'), reason: 'w=$width');
          expect(
            chat.hasAction(ui.SemanticsAction.tap),
            isTrue,
            reason: 'w=$width',
          );
          expect(
            chat.hasAction(ui.SemanticsAction.focus),
            isTrue,
            reason: 'w=$width',
          );

          final work = tester
              .getSemantics(find.text('Work'))
              .getSemanticsData();
          expect(work.role, ui.SemanticsRole.tab, reason: 'w=$width');
          expect(
            work.flagsCollection.isSelected,
            ui.Tristate.isFalse,
            reason: 'w=$width',
          );
          expect(work.label, 'Work', reason: 'w=$width');

          final focus = Focus.of(tester.element(find.text('Work')));
          focus.requestFocus();
          await tester.pump();
          expect(focus.hasFocus, isTrue, reason: 'w=$width focus');
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await tester.pumpAndSettle();
          expect(activations, 1, reason: 'w=$width keyboard activation');
          expect(state.selected, 1, reason: 'w=$width selected work');

          state.setChatBadge(4);
          await tester.pump();
          final updated = tester
              .getSemantics(find.text('Chat'))
              .getSemanticsData();
          expect(
            updated.label,
            contains('4'),
            reason: 'w=$width updated count',
          );
          expect(
            updated.label,
            isNot(contains('3')),
            reason: 'w=$width old count',
          );
        }
      } finally {
        semantics.dispose();
      }
    });

    testWidgets('bottom bar keeps token press feedback and shows no selection '
        'fill or indicator', (tester) async {
      await _pumpHarness(tester, width: 375, chatBadge: 3);
      final colors = PircColorTokens(PircTheme.colors(Brightness.light));
      final bar = find.byType(NavigationBar);
      expect(
        find.descendant(of: bar, matching: find.byType(NavigationIndicator)),
        findsNothing,
      );
      final inks = tester
          .widgetList<InkResponse>(
            find.descendant(
              of: bar,
              matching: find.byWidgetPredicate(
                (widget) => widget is InkResponse,
              ),
            ),
          )
          .toList();
      expect(inks, hasLength(4));
      for (final ink in inks) {
        expect(
          ink.overlayColor?.resolve({WidgetState.pressed}),
          colors['fill.hoverStrong'],
        );
        expect(
          ink.overlayColor?.resolve({WidgetState.hovered}),
          colors['fill.hover'],
        );
      }
    });
  });
}
