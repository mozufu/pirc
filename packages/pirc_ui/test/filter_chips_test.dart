import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_ui/pirc_ui.dart';

Future<void> _pump(
  WidgetTester tester,
  Widget child, {
  Brightness brightness = Brightness.light,
  PircMotionPreference preference = PircMotionPreference.full,
  bool systemReduced = false,
  double width = 375,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 500);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    PircMotionScope(
      preference: preference,
      child: MediaQuery(
        data: MediaQueryData(
          size: Size(width, 500),
          disableAnimations: systemReduced,
        ),
        child: MaterialApp(
          theme: PircTheme.of(brightness),
          home: Scaffold(body: child),
        ),
      ),
    ),
  );
}

Color _materialColor(WidgetTester tester, Key key) =>
    tester.widget<Material>(find.byKey(key)).color!;

TextStyle _labelStyle(WidgetTester tester, Key key, String label) => tester
    .widget<Text>(
      find.descendant(of: find.byKey(key), matching: find.text(label)),
    )
    .style!;

class _Host extends StatefulWidget {
  const _Host({
    required this.items,
    this.initial,
    this.revealSelected = false,
    this.padding = EdgeInsets.zero,
  });

  final List<FilterChipItem<String>> items;
  final String? initial;
  final bool revealSelected;
  final EdgeInsets padding;

  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  late String selected = widget.initial ?? widget.items.first.value;
  final taps = <String>[];

  void select(String value) {
    taps.add(value);
    setState(() => selected = value);
  }

  @override
  Widget build(BuildContext context) {
    final chips = FilterChips<String>(
      items: widget.items,
      selected: selected,
      onSelected: select,
      padding: widget.padding,
      revealSelected: widget.revealSelected,
    );
    return Align(
      alignment: Alignment.topLeft,
      child: SizedBox(width: 375, child: chips),
    );
  }
}

void main() {
  final light = PircTheme.colors(Brightness.light);

  testWidgets(
    'renders items with leading content, counts, keys and semantics',
    (tester) async {
      final handle = tester.ensureSemantics();
      await _pump(
        tester,
        _Host(
          initial: 'pots',
          padding: const EdgeInsets.symmetric(horizontal: 8),
          items: const [
            FilterChipItem('all', 'All', key: ValueKey('chip-all')),
            FilterChipItem(
              'pots',
              'Pots',
              count: 2,
              leading: SizedBox.square(dimension: 28),
              key: ValueKey('chip-pots'),
            ),
          ],
        ),
      );
      expect(
        _materialColor(tester, const ValueKey('chip-all')),
        light['fill.hover'],
      );
      expect(
        _materialColor(tester, const ValueKey('chip-pots')),
        light['action.primary'],
      );
      expect(
        _labelStyle(tester, const ValueKey('chip-pots'), 'Pots').color,
        light['action.onPrimary'],
      );
      expect(
        _labelStyle(tester, const ValueKey('chip-all'), 'All').color,
        light['text.secondary'],
      );
      final count = tester.widget<Text>(
        find.descendant(
          of: find.byKey(const ValueKey('chip-pots')),
          matching: find.text('2'),
        ),
      );
      expect(count.style?.color, light['action.onPrimary']);
      expect(count.style?.fontSize, PircType.captionSmall.size);
      expect(tester.getSize(find.byKey(const ValueKey('chip-all'))).height, 34);
      expect(
        tester.getSize(find.byKey(const ValueKey('chip-pots'))).height,
        36,
      );
      expect(find.bySemanticsLabel('All'), findsOneWidget);
      final selected = tester.getSemantics(
        find.byKey(const ValueKey('chip-pots')),
      );
      expect(
        selected.getSemanticsData().flagsCollection.isSelected,
        ui.Tristate.isTrue,
      );
      final unselected = tester.getSemantics(
        find.byKey(const ValueKey('chip-all')),
      );
      expect(
        unselected.getSemanticsData().flagsCollection.isSelected,
        ui.Tristate.isFalse,
      );

      await tester.tap(find.byKey(const ValueKey('chip-all')));
      await tester.pumpAndSettle();
      expect(
        _materialColor(tester, const ValueKey('chip-all')),
        light['action.primary'],
      );
      expect(
        _materialColor(tester, const ValueKey('chip-pots')),
        light['fill.hover'],
      );
      handle.dispose();
    },
  );

  testWidgets('background, label and count animate together with 150 ms fast', (
    tester,
  ) async {
    await _pump(
      tester,
      _Host(
        items: const [
          FilterChipItem('all', 'All', key: ValueKey('all')),
          FilterChipItem('needs', 'Needs', count: 3, key: ValueKey('needs')),
        ],
      ),
    );
    final oldBg = light['fill.hover']!;
    final newBg = light['action.primary']!;
    final oldFg = light['text.secondary']!;
    final newFg = light['action.onPrimary']!;
    final oldCount = light['text.warning']!;

    await tester.tap(find.byKey(const ValueKey('needs')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 75));
    final midBg = _materialColor(tester, const ValueKey('needs'));
    expect(midBg, isNot(oldBg));
    expect(midBg, isNot(newBg));
    final midFg = _labelStyle(tester, const ValueKey('needs'), 'Needs').color;
    expect(midFg, isNot(oldFg));
    expect(midFg, isNot(newFg));
    final midCount = tester
        .widget<Text>(
          find.descendant(
            of: find.byKey(const ValueKey('needs')),
            matching: find.text('3'),
          ),
        )
        .style!
        .color;
    expect(midCount, isNot(oldCount));
    expect(midCount, isNot(newFg));

    await tester.pump(const Duration(milliseconds: 75));
    expect(_materialColor(tester, const ValueKey('needs')), newBg);
    expect(_labelStyle(tester, const ValueKey('needs'), 'Needs').color, newFg);
    expect(
      tester
          .widget<Text>(
            find.descendant(
              of: find.byKey(const ValueKey('needs')),
              matching: find.text('3'),
            ),
          )
          .style!
          .color,
      newFg,
    );
  });

  testWidgets(
    'reduced motion keeps a 150 ms linear color fade; off is instant',
    (tester) async {
      await _pump(
        tester,
        _Host(
          items: const [
            FilterChipItem('a', 'A', key: ValueKey('a')),
            FilterChipItem('b', 'B', key: ValueKey('b')),
          ],
        ),
        systemReduced: true,
      );
      final lightColors = PircTheme.colors(Brightness.light);
      await tester.tap(find.byKey(const ValueKey('b')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 75));
      expect(
        _materialColor(tester, const ValueKey('b')),
        Color.lerp(
          lightColors['fill.hover'],
          lightColors['action.primary'],
          0.5,
        ),
      );
      await tester.pump(const Duration(milliseconds: 75));
      expect(
        _materialColor(tester, const ValueKey('b')),
        lightColors['action.primary'],
      );

      await _pump(
        tester,
        _Host(
          items: const [
            FilterChipItem('a', 'A', key: ValueKey('a')),
            FilterChipItem('b', 'B', key: ValueKey('b')),
          ],
        ),
        preference: PircMotionPreference.off,
      );
      await tester.tap(find.byKey(const ValueKey('b')));
      await tester.pump();
      expect(
        _materialColor(tester, const ValueKey('b')),
        light['action.primary'],
      );
    },
  );

  testWidgets('reselecting keeps the scroll offset and selected chip steady', (
    tester,
  ) async {
    final items = [
      for (var i = 0; i < 8; i++)
        FilterChipItem('i$i', 'I$i', key: ValueKey('i$i')),
    ];
    await _pump(tester, _Host(items: items, initial: 'i0'), width: 340);
    final scroll = tester.state<ScrollableState>(
      find.descendant(
        of: find.byType(FilterChips<String>),
        matching: find.byType(Scrollable),
      ),
    );
    await tester.drag(find.byType(FilterChips<String>), const Offset(-120, 0));
    await tester.pumpAndSettle();
    final dragged = scroll.position.pixels;
    expect(dragged, greaterThan(0));

    final visible = <String>[];
    final before = <String, Rect>{};
    for (final item in items) {
      final finder = find.byKey(ValueKey(item.value));
      if (finder.evaluate().isNotEmpty) {
        final rect = tester.getRect(finder);
        if (rect.left >= 0 && rect.right <= 340) {
          visible.add(item.value);
          before[item.value] = rect;
        }
      }
    }
    expect(visible.length, greaterThanOrEqualTo(3));
    // Pick a chip with a neighbour on both sides, so its own, the previous
    // chip and the following chip are all checked after selection.
    final target = visible[1];
    expect(target, isNot('i0'));
    await tester.tap(find.byKey(ValueKey(target)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 75));
    expect(scroll.position.pixels, dragged);
    for (final key in visible) {
      expect(
        tester.getRect(find.byKey(ValueKey(key))),
        before[key],
        reason: key,
      );
    }
    await tester.pumpAndSettle();
    expect(scroll.position.pixels, dragged);
    for (final key in visible) {
      expect(
        tester.getRect(find.byKey(ValueKey(key))),
        before[key],
        reason: key,
      );
    }
    // Tapping the already selected chip a second time does not move it.
    await tester.tap(find.byKey(ValueKey(target)));
    await tester.pump();
    expect(scroll.position.pixels, dragged);
    for (final key in visible) {
      expect(
        tester.getRect(find.byKey(ValueKey(key))),
        before[key],
        reason: key,
      );
    }
  });

  testWidgets('revealSelected scrolls an off-screen chip into view with '
      'standard/ease, jumping under reduced motion', (tester) async {
    final items = [
      for (var i = 0; i < 10; i++)
        FilterChipItem('i$i', 'Item $i', key: ValueKey('i$i')),
    ];
    await _pump(
      tester,
      _Host(
        items: items,
        initial: 'i7',
        revealSelected: true,
        padding: const EdgeInsets.symmetric(horizontal: 16),
      ),
      width: 300,
    );
    // The reveal starts after the first frame and runs for standard 250 ms.
    await tester.pump();
    await tester.pump();
    final scroll = tester.state<ScrollableState>(
      find.descendant(
        of: find.byType(FilterChips<String>),
        matching: find.byType(Scrollable),
      ),
    );
    await tester.pump(const Duration(milliseconds: 125));
    final mid = scroll.position.pixels;
    expect(mid, greaterThan(0));
    await tester.pumpAndSettle();
    final end = scroll.position.pixels;
    expect(end, greaterThan(mid));
    final rect = tester.getRect(find.byKey(const ValueKey('i7')));
    expect(rect.left, greaterThanOrEqualTo(0));
    expect(rect.right, lessThanOrEqualTo(300));

    // Selecting a visible chip keeps it in place and does not shift the row.
    String? visibleKey;
    for (final item in items.reversed) {
      if (item.value == 'i7') continue;
      final finder = find.byKey(ValueKey(item.value));
      if (finder.evaluate().isEmpty) continue;
      final r = tester.getRect(finder);
      if (r.left >= 0 && r.right <= 300) {
        visibleKey = item.value;
        break;
      }
    }
    expect(visibleKey, isNotNull);
    final before = scroll.position.pixels;
    await tester.tap(find.byKey(ValueKey(visibleKey!)));
    await tester.pumpAndSettle();
    final selectedRect = tester.getRect(find.byKey(ValueKey(visibleKey)));
    expect(selectedRect.left, greaterThanOrEqualTo(0));
    expect(selectedRect.right, lessThanOrEqualTo(300));
    expect(scroll.position.pixels, before);

    await _pump(
      tester,
      _Host(
        items: items,
        initial: 'i7',
        revealSelected: true,
        padding: const EdgeInsets.symmetric(horizontal: 16),
      ),
      width: 300,
      preference: PircMotionPreference.off,
    );
    await tester.pump();
    await tester.pump();
    final jumpScroll = tester.state<ScrollableState>(
      find.descendant(
        of: find.byType(FilterChips<String>),
        matching: find.byType(Scrollable),
      ),
    );
    expect(jumpScroll.position.pixels, greaterThan(0));
    final jumpRect = tester.getRect(find.byKey(const ValueKey('i7')));
    expect(jumpRect.left, greaterThanOrEqualTo(0));
    expect(jumpRect.right, lessThanOrEqualTo(300));
  });
}
