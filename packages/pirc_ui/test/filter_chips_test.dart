import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';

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
    this.width = 375,
    this.textScale = 1.0,
  });

  final List<FilterChipItem<String>> items;
  final String? initial;
  final bool revealSelected;
  final EdgeInsets padding;
  final double width;
  final double textScale;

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
      child: MediaQuery(
        data: MediaQuery.of(context).copyWith(
          size: Size(widget.width, 500),
          textScaler: TextScaler.linear(widget.textScale),
        ),
        child: SizedBox(width: widget.width, child: chips),
      ),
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

  testWidgets('a width change reveals a newly clipped active chip and does not '
      'move the row when it is still visible', (tester) async {
    const items = [
      FilterChipItem('a', 'A', key: ValueKey('a')),
      FilterChipItem('b', 'B', key: ValueKey('b')),
      FilterChipItem('c', 'C', key: ValueKey('c')),
      FilterChipItem('d', 'D', key: ValueKey('d')),
      FilterChipItem('e', 'E', key: ValueKey('e')),
    ];
    await _pump(
      tester,
      _Host(items: items, initial: 'a', revealSelected: true, width: 200),
      width: 200,
    );
    await tester.pumpAndSettle();
    final scroll = tester.state<ScrollableState>(
      find.descendant(
        of: find.byType(FilterChips<String>),
        matching: find.byType(Scrollable),
      ),
    );
    expect(scroll.position.pixels, 0);
    // Selecting a visible chip does not move the row.
    await tester.tap(find.byKey(const ValueKey('d')));
    await tester.pumpAndSettle();
    expect(scroll.position.pixels, 0);
    final original = tester.getRect(find.byKey(const ValueKey('d')));
    expect(original.right, lessThanOrEqualTo(200));

    await _pump(
      tester,
      _Host(items: items, initial: 'a', revealSelected: true, width: 140),
      width: 140,
    );
    await tester.pumpAndSettle();
    final target = original.right - 140;
    expect(target, greaterThan(0));
    expect(scroll.position.pixels, closeTo(target, 0.5));
    final clipped = tester.getRect(find.byKey(const ValueKey('d')));
    expect(clipped.left, closeTo(original.left - target, 0.5));
    expect(clipped.right, closeTo(140, 0.5));

    // Growing the strip again while D is already visible keeps the offset.
    await _pump(
      tester,
      _Host(items: items, initial: 'a', revealSelected: true, width: 180),
      width: 180,
    );
    await tester.pumpAndSettle();
    expect(scroll.position.pixels, closeTo(target, 0.5));
    final visible = tester.getRect(find.byKey(const ValueKey('d')));
    expect(visible.left, closeTo(clipped.left, 0.5));
    expect(visible.right, closeTo(clipped.right, 0.5));
  });

  testWidgets('larger text reveals a clipped active chip and leaves a visible '
      'one in place', (tester) async {
    const items = [
      FilterChipItem('all', 'All', key: ValueKey('all')),
      FilterChipItem('unread', 'Unread', key: ValueKey('unread')),
      FilterChipItem('pots', 'Pots', key: ValueKey('pots')),
      FilterChipItem('groups', 'Groups', key: ValueKey('groups')),
    ];
    await _pump(
      tester,
      _Host(items: items, initial: 'pots', revealSelected: true, width: 300),
      width: 300,
    );
    await tester.pumpAndSettle();
    final scroll = tester.state<ScrollableState>(
      find.descendant(
        of: find.byType(FilterChips<String>),
        matching: find.byType(Scrollable),
      ),
    );
    expect(scroll.position.pixels, 0);
    expect(
      tester.getRect(find.byKey(const ValueKey('pots'))).right,
      lessThanOrEqualTo(300),
    );

    await _pump(
      tester,
      _Host(
        items: items,
        initial: 'pots',
        revealSelected: true,
        width: 300,
        textScale: 1.3,
      ),
      width: 300,
    );
    await tester.pumpAndSettle();
    expect(scroll.position.pixels, greaterThan(0));
    final revealed = tester.getRect(find.byKey(const ValueKey('pots')));
    expect(revealed.left, greaterThanOrEqualTo(0));
    expect(revealed.right, lessThanOrEqualTo(300));

    // Selecting a different chip that already fits keeps the same offset.
    final before = scroll.position.pixels;
    await tester.tap(find.byKey(const ValueKey('unread')));
    await tester.pumpAndSettle();
    expect(scroll.position.pixels, before);
    final visible = tester.getRect(find.byKey(const ValueKey('unread')));
    expect(visible.left, greaterThanOrEqualTo(0));
    expect(visible.right, lessThanOrEqualTo(300));
  });

  testWidgets('manual scrolling cancels the reveal and is not overridden by '
      'later width or text changes', (tester) async {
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
        width: 300,
      ),
      width: 300,
    );
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    final scroll = tester.state<ScrollableState>(
      find.descendant(
        of: find.byType(FilterChips<String>),
        matching: find.byType(Scrollable),
      ),
    );
    expect(scroll.position.pixels, greaterThan(0));

    // Drag back toward the start while the reveal animation is running.
    await tester.drag(find.byType(FilterChips<String>), const Offset(500, 0));
    await tester.pumpAndSettle();
    final manualOffset = scroll.position.pixels;
    expect(manualOffset, 0);
    expect(find.byKey(const ValueKey('i7')), findsNothing);

    await _pump(
      tester,
      _Host(
        items: items,
        initial: 'i7',
        revealSelected: true,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        width: 280,
        textScale: 1.2,
      ),
      width: 280,
    );
    await tester.pumpAndSettle();
    expect(scroll.position.pixels, manualOffset);
    expect(find.byKey(const ValueKey('i7')), findsNothing);
  });

  testWidgets('a font that loads late measures the labels again', (
    tester,
  ) async {
    const label = 'Waiting for you';
    final base = PircTheme.of(Brightness.light);
    await _pump(
      tester,
      Theme(
        data: base.copyWith(
          textTheme: base.textTheme.apply(fontFamily: 'PircLateFont'),
        ),
        child: const Material(
          child: _Host(items: [FilterChipItem('a', label, key: Key('chip-a'))]),
        ),
      ),
    );
    double laidOut() => tester
        .getSize(
          find
              .ancestor(of: find.text(label), matching: find.byType(SizedBox))
              .first,
        )
        .width;
    double text() =>
        tester.renderObject<RenderBox>(find.text(label)).size.width;
    final before = laidOut();
    await tester.runAsync(() async {
      final flutter = Platform.environment['FLUTTER_ROOT']!;
      final bytes = await File(
        '$flutter/bin/cache/artifacts/material_fonts/Roboto-Regular.ttf',
      ).readAsBytes();
      await (FontLoader(
        'PircLateFont',
      )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
    });
    await tester.pumpAndSettle();
    expect(laidOut(), isNot(before));
    expect(laidOut(), moreOrLessEquals(text(), epsilon: 1));
  });

  testWidgets('a mouse drags a strip wider than its place', (tester) async {
    await _pump(
      tester,
      _Host(
        items: [
          for (var i = 0; i < 8; i++) FilterChipItem('$i', 'Project number $i'),
        ],
      ),
    );
    ScrollPosition position() =>
        tester.state<ScrollableState>(find.byType(Scrollable).first).position;
    expect(position().maxScrollExtent, greaterThan(0));
    final gesture = await tester.startGesture(
      tester.getCenter(find.text('Project number 0')),
      kind: ui.PointerDeviceKind.mouse,
    );
    for (var i = 0; i < 6; i++) {
      await gesture.moveBy(const Offset(-20, 0));
    }
    await gesture.up();
    await tester.pumpAndSettle();
    expect(position().pixels, greaterThan(0));
  });
}
