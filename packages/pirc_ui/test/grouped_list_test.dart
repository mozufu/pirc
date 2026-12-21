import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_ui/pirc_ui.dart';

Future<void> _pump(
  WidgetTester tester,
  Widget child, {
  Brightness brightness = Brightness.light,
  PircMotionPreference preference = PircMotionPreference.full,
  Size size = const Size(375, 900),
  double textScale = 1,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: PircTheme.of(brightness),
      home: PircMotionScope(
        preference: preference,
        child: MediaQuery(
          data: MediaQueryData(
            size: size,
            textScaler: TextScaler.linear(textScale),
          ),
          child: Scaffold(body: SingleChildScrollView(child: child)),
        ),
      ),
    ),
  );
  await tester.pump();
}

Color _pressColor(WidgetTester tester, Finder root) {
  final container = tester.widget<AnimatedContainer>(
    find.descendant(of: root, matching: find.byType(AnimatedContainer)).first,
  );
  return (container.decoration! as BoxDecoration).color!;
}

Color? _focusColor(WidgetTester tester, Finder root) {
  final container = tester.widget<AnimatedContainer>(
    find.descendant(of: root, matching: find.byType(AnimatedContainer)).first,
  );
  final foreground = container.foregroundDecoration as BoxDecoration?;
  final border = foreground?.border as Border?;
  if (border == null || border.top.color == Colors.transparent) return null;
  return border.top.color;
}

List<MethodCall> _recordHaptics(WidgetTester tester) {
  final calls = <MethodCall>[];
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'HapticFeedback.vibrate') calls.add(call);
    return null;
  });
  addTearDown(
    () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
  );
  return calls;
}

Finder _semanticsOf(WidgetTester tester, Finder root) =>
    find.descendant(of: root, matching: find.byType(Semantics)).first;

void main() {
  final light = PircTheme.colors(Brightness.light);
  final dark = PircTheme.colors(Brightness.dark);

  group('GroupedRow states and keyboard', () {
    testWidgets('hover, press, cancel and disabled use the row fills', (
      tester,
    ) async {
      var taps = 0;
      final row = find.byKey(const Key('row'));
      await _pump(
        tester,
        Column(
          children: [
            GroupedList(
              children: [
                GroupedRow(
                  key: const Key('row'),
                  title: 'Row',
                  subtitle: 'Detail',
                  onTap: () => taps++,
                ),
                GroupedRow(
                  key: const Key('disabled'),
                  title: 'Disabled',
                  enabled: false,
                  onTap: () => taps++,
                ),
              ],
            ),
          ],
        ),
      );
      expect(_pressColor(tester, row), Colors.transparent);

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(tester.getCenter(row));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(_pressColor(tester, row), light['fill.hover']);

      await mouse.moveTo(const Offset(1, 1));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(_pressColor(tester, row), Colors.transparent);

      final press = await tester.startGesture(tester.getCenter(row));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(_pressColor(tester, row), light['fill.hoverStrong']);
      await press.cancel();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(_pressColor(tester, row), Colors.transparent);
      expect(taps, 0);

      await tester.tap(row);
      expect(taps, 1);
      await tester.tap(find.byKey(const Key('disabled')));
      expect(taps, 1);
      expect(
        tester
            .widget<Opacity>(
              find
                  .descendant(
                    of: find.byKey(const Key('disabled')),
                    matching: find.byType(Opacity),
                  )
                  .first,
            )
            .opacity,
        0.45,
      );
    });

    testWidgets(
      'focus ring, Enter and Space trigger once; text wraps at 200%',
      (tester) async {
        var taps = 0;
        final row = find.byKey(const Key('row'));
        await _pump(
          tester,
          GroupedList(
            children: [
              GroupedRow(
                key: const Key('row'),
                title: 'A long title that wraps with large text',
                subtitle: 'A multi-line explanation under the title that wraps',
                wrapSubtitle: true,
                onTap: () => taps++,
              ),
            ],
          ),
          size: const Size(320, 900),
          textScale: 2,
        );
        expect(tester.takeException(), isNull);
        final subtitle = tester.widget<Text>(
          find.text('A multi-line explanation under the title that wraps'),
        );
        expect(subtitle.maxLines, isNull);
        expect(tester.getSize(row).height, greaterThan(56));

        Focus.of(
          tester.element(find.textContaining('A long title')),
        ).requestFocus();
        await tester.pumpAndSettle();
        expect(_focusColor(tester, row), light['accent.default']);

        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        expect(taps, 1);
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.pump();
        expect(taps, 2);
      },
    );

    testWidgets('selected rows use fill.active, a check and selected state', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      try {
        var taps = 0;
        final row = find.byKey(const Key('selected'));
        await _pump(
          tester,
          GroupedList(
            children: [
              GroupedRow(
                key: const Key('selected'),
                title: 'Selected',
                subtitle: 'Wins',
                selected: true,
                onTap: () => taps++,
              ),
              GroupedRow(
                key: const Key('plain'),
                title: 'Plain',
                onTap: () => taps++,
              ),
            ],
          ),
        );
        expect(_pressColor(tester, row), light['fill.active']);
        expect(
          find.descendant(of: row, matching: find.byIcon(LucideIcons.check)),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('plain')),
            matching: find.byIcon(LucideIcons.check),
          ),
          findsNothing,
        );
        expect(
          tester.getSemantics(_semanticsOf(tester, row)),
          isSemantics(
            label: 'Selected\nWins',
            isButton: true,
            isEnabled: true,
            isSelected: true,
            hasTapAction: true,
          ),
        );
        await tester.tap(row);
        expect(taps, 1);
      } finally {
        semantics.dispose();
      }
    });
  });

  group('GroupedSwitchRow shared toggle', () {
    testWidgets(
      'row and switch toggle once with one haptic and one semantics node',
      (tester) async {
        final calls = _recordHaptics(tester);
        final semantics = tester.ensureSemantics();
        try {
          var value = false;
          var changes = 0;
          late StateSetter setState;
          final row = find.byKey(const Key('switch-row'));
          await _pump(
            tester,
            StatefulBuilder(
              builder: (context, update) {
                setState = update;
                return GroupedList(
                  children: [
                    GroupedSwitchRow(
                      key: const Key('switch-row'),
                      title: 'Preference',
                      subtitle: 'Shared detail',
                      value: value,
                      onChanged: (next) {
                        changes++;
                        setState(() => value = next);
                      },
                    ),
                  ],
                );
              },
            ),
          );
          final switchFinder = find.descendant(
            of: row,
            matching: find.byType(PircSwitch),
          );
          final node = tester.getSemantics(_semanticsOf(tester, row));
          expect(node.label, 'Preference');
          expect(node.hint, 'Shared detail');
          expect(
            node.getSemanticsData().flagsCollection.isToggled,
            ui.Tristate.isFalse,
          );
          expect(
            node.getSemanticsData().hasAction(ui.SemanticsAction.tap),
            isTrue,
          );
          expect(find.bySemanticsLabel('Preference'), findsOneWidget);

          await tester.tapAt(tester.getCenter(switchFinder));
          await tester.pumpAndSettle();
          expect(value, isTrue);
          expect(changes, 1);
          expect(calls, hasLength(1));

          await tester.tap(row);
          await tester.pumpAndSettle();
          expect(value, isFalse);
          expect(changes, 2);
          expect(calls, hasLength(2));
        } finally {
          semantics.dispose();
        }
      },
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );

    testWidgets(
      'dragging the switch follows, cancels and toggles once with one haptic',
      (tester) async {
        final calls = _recordHaptics(tester);
        var value = false;
        var changes = 0;
        await _pump(
          tester,
          StatefulBuilder(
            builder: (context, setState) => GroupedList(
              children: [
                GroupedSwitchRow(
                  key: const Key('switch-row'),
                  switchKey: const Key('inner-switch'),
                  title: 'Preference',
                  subtitle: 'Shared detail',
                  value: value,
                  onChanged: (next) {
                    changes++;
                    setState(() => value = next);
                  },
                ),
              ],
            ),
          ),
        );
        final row = find.byKey(const Key('switch-row'));
        final switchFinder = find.byKey(const Key('inner-switch'));
        final knob = find.descendant(
          of: row,
          matching: find.byKey(const ValueKey('pirc-switch-knob')),
        );
        double knobLeft() =>
            tester.getTopLeft(knob).dx - tester.getTopLeft(switchFinder).dx;
        expect(knobLeft(), 4);

        final cancel = await tester.startGesture(
          tester.getCenter(switchFinder),
        );
        await cancel.moveBy(const Offset(24, 0));
        await tester.pump();
        await cancel.moveBy(const Offset(-8, 0));
        await tester.pump();
        expect(knobLeft(), inExclusiveRange(4, 24));
        await cancel.cancel();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(knobLeft(), 4);
        expect(value, isFalse);
        expect(changes, 0);
        expect(calls, isEmpty);

        final drag = await tester.startGesture(tester.getCenter(switchFinder));
        await drag.moveBy(const Offset(24, 0));
        await tester.pump();
        expect(knobLeft(), greaterThan(4));
        await drag.up();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(value, isTrue);
        expect(changes, 1);
        expect(calls, hasLength(1));
        expect(knobLeft(), 24);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );

    testWidgets(
      'a vertical scroll over the switch scrolls and does not toggle',
      (tester) async {
        final calls = _recordHaptics(tester);
        var value = false;
        var changes = 0;
        await _pump(
          tester,
          StatefulBuilder(
            builder: (context, setState) => Column(
              children: [
                const SizedBox(height: 200),
                GroupedList(
                  children: [
                    GroupedSwitchRow(
                      key: const Key('switch-row'),
                      title: 'Preference',
                      subtitle: 'Scrollable detail',
                      value: value,
                      onChanged: (next) {
                        changes++;
                        setState(() => value = next);
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 900),
              ],
            ),
          ),
          size: const Size(375, 500),
        );
        final scrollable = tester.state<ScrollableState>(
          find.byType(Scrollable).first,
        );
        expect(scrollable.position.pixels, 0);
        final switchFinder = find.descendant(
          of: find.byKey(const Key('switch-row')),
          matching: find.byType(PircSwitch),
        );
        expect(scrollable.position.maxScrollExtent, greaterThan(0));
        await tester.drag(switchFinder, const Offset(0, -120));
        await tester.pumpAndSettle();
        expect(scrollable.position.pixels, greaterThan(0));
        expect(value, isFalse);
        expect(changes, 0);
        expect(calls, isEmpty);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );

    testWidgets(
      'haptic off gives no buzz; keyboard focus activates once per key',
      (tester) async {
        final calls = _recordHaptics(tester);
        var value = false;
        var changes = 0;
        late StateSetter setState;
        await _pump(
          tester,
          StatefulBuilder(
            builder: (context, update) {
              setState = update;
              return Column(
                children: [
                  GroupedList(
                    children: [
                      GroupedSwitchRow(
                        key: const Key('switch-row'),
                        title: 'Updates',
                        subtitle: 'Quiet row',
                        haptic: false,
                        value: value,
                        onChanged: (next) {
                          changes++;
                          setState(() => value = next);
                        },
                      ),
                    ],
                  ),
                ],
              );
            },
          ),
        );
        final row = find.byKey(const Key('switch-row'));
        Focus.of(tester.element(find.text('Updates'))).requestFocus();
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(value, isTrue);
        expect(changes, 1);
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.pumpAndSettle();
        expect(value, isFalse);
        expect(changes, 2);

        final switchFinder = find.descendant(
          of: row,
          matching: find.byType(PircSwitch),
        );
        await tester.tapAt(tester.getCenter(switchFinder));
        await tester.pumpAndSettle();
        expect(value, isTrue);
        expect(changes, 3);
        expect(calls, isEmpty);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );

    testWidgets('disabled gives zero and wraps at large text', (tester) async {
      var changes = 0;
      await _pump(
        tester,
        Column(
          children: [
            GroupedList(
              children: [
                GroupedSwitchRow(
                  key: const Key('off'),
                  title: 'A disabled long preference title that wraps',
                  subtitle: 'A long explanation that wraps over more lines',
                  wrapSubtitle: true,
                  value: false,
                  onChanged: null,
                ),
              ],
            ),
          ],
        ),
        size: const Size(320, 900),
        textScale: 2,
      );
      expect(tester.takeException(), isNull);
      await tester.tap(find.byKey(const Key('off')));
      await tester.pump();
      expect(changes, 0);
      expect(
        tester
            .widget<Opacity>(
              find
                  .descendant(
                    of: find.byKey(const Key('off')),
                    matching: find.byType(Opacity),
                  )
                  .first,
            )
            .opacity,
        0.45,
      );
      expect(
        tester.getSize(find.byKey(const Key('off'))).height,
        greaterThan(56),
      );
    });
  });

  group('PircSwitch drag and motion', () {
    testWidgets(
      'tap uses enter for the knob and standard for the track',
      (tester) async {
        var value = false;
        final calls = _recordHaptics(tester);
        await _pump(
          tester,
          StatefulBuilder(
            builder: (context, setState) => Center(
              child: PircSwitch(
                key: const Key('switch'),
                value: value,
                onChanged: (next) {
                  calls.add(MethodCall('changed', next));
                  setState(() => value = next);
                },
              ),
            ),
          ),
        );
        final switchFinder = find.byKey(const Key('switch'));
        final knob = find.byKey(const ValueKey('pirc-switch-knob'));
        final track = find
            .descendant(
              of: switchFinder,
              matching: find.byType(AnimatedContainer),
            )
            .first;
        final positioned = find
            .descendant(
              of: switchFinder,
              matching: find.byType(AnimatedPositioned),
            )
            .first;
        expect(tester.getSize(switchFinder), const Size(52, 32));
        expect(
          tester.getTopLeft(knob).dx - tester.getTopLeft(switchFinder).dx,
          4,
        );
        expect(
          tester.widget<AnimatedContainer>(track).duration,
          PircMotion.standard,
        );
        expect(tester.widget<AnimatedContainer>(track).curve, PircMotion.ease);
        expect(
          tester.widget<AnimatedPositioned>(positioned).duration,
          PircMotion.enter,
        );
        expect(
          tester.widget<AnimatedPositioned>(positioned).curve,
          PircMotion.enterCurve,
        );

        await tester.tap(switchFinder);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 150));
        expect(
          tester.getTopLeft(knob).dx - tester.getTopLeft(switchFinder).dx,
          inExclusiveRange(4, 24),
        );
        await tester.pump(const Duration(milliseconds: 200));
        expect(
          tester.getTopLeft(knob).dx - tester.getTopLeft(switchFinder).dx,
          24,
        );
        expect(
          (tester.widget<AnimatedContainer>(track).decoration! as BoxDecoration)
              .color,
          light['accent.default'],
        );
        expect(calls.where((c) => c.method == 'changed'), hasLength(1));
      },
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );

    testWidgets('drag follows, cancel restores and release toggles once', (
      tester,
    ) async {
      var value = false;
      var changes = 0;
      await _pump(
        tester,
        StatefulBuilder(
          builder: (context, setState) => Center(
            child: PircSwitch(
              key: const Key('switch'),
              value: value,
              onChanged: (next) {
                changes++;
                setState(() => value = next);
              },
            ),
          ),
        ),
      );
      final switchFinder = find.byKey(const Key('switch'));
      final knob = find.byKey(const ValueKey('pirc-switch-knob'));
      double knobLeft() =>
          tester.getTopLeft(knob).dx - tester.getTopLeft(switchFinder).dx;

      final cancel = await tester.startGesture(tester.getCenter(switchFinder));
      await cancel.moveBy(const Offset(24, 0));
      await tester.pump();
      await cancel.moveBy(const Offset(-10, 0));
      await tester.pump();
      expect(knobLeft(), inExclusiveRange(4, 24));
      await cancel.cancel();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(knobLeft(), 4);
      expect(changes, 0);

      final drag = await tester.startGesture(tester.getCenter(switchFinder));
      await drag.moveBy(const Offset(24, 0));
      await tester.pump();
      await drag.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(changes, 1);
      expect(value, isTrue);
      expect(knobLeft(), 24);
    });

    testWidgets('a rejected change returns the knob to its parent value', (
      tester,
    ) async {
      var changes = 0;
      await _pump(
        tester,
        Center(
          child: PircSwitch(
            key: const Key('switch'),
            value: false,
            onChanged: (_) => changes++,
          ),
        ),
      );
      final switchFinder = find.byKey(const Key('switch'));
      final knob = find.byKey(const ValueKey('pirc-switch-knob'));
      double knobLeft() =>
          tester.getTopLeft(knob).dx - tester.getTopLeft(switchFinder).dx;
      final drag = await tester.startGesture(tester.getCenter(switchFinder));
      await drag.moveBy(const Offset(24, 0));
      await tester.pump();
      await drag.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(changes, 1);
      expect(knobLeft(), 4);
    });

    testWidgets('disabled ignores tap and drag', (tester) async {
      await _pump(
        tester,
        const Center(
          child: PircSwitch(key: Key('switch'), value: false, onChanged: null),
        ),
      );
      final switchFinder = find.byKey(const Key('switch'));
      final knob = find.byKey(const ValueKey('pirc-switch-knob'));
      double knobLeft() =>
          tester.getTopLeft(knob).dx - tester.getTopLeft(switchFinder).dx;
      await tester.tap(switchFinder);
      await tester.pump();
      expect(knobLeft(), 4);
      final drag = await tester.startGesture(tester.getCenter(switchFinder));
      await drag.moveBy(const Offset(24, 0));
      await tester.pump();
      await drag.up();
      await tester.pump();
      expect(knobLeft(), 4);
      expect(
        tester
            .widget<Opacity>(
              find
                  .descendant(of: switchFinder, matching: find.byType(Opacity))
                  .first,
            )
            .opacity,
        0.5,
      );
    });
  });

  group('Segmented slider and states', () {
    testWidgets(
      'one layer slider moves with standard; none and disabled work',
      (tester) async {
        var selected = 'a';
        var changes = 0;
        late StateSetter setState;
        await _pump(
          tester,
          StatefulBuilder(
            builder: (context, update) {
              setState = update;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Segmented<String>(
                      key: const Key('seg'),
                      items: const [
                        SegmentedItem('a', 'All', key: ValueKey('seg-a')),
                        SegmentedItem('b', 'Off', key: ValueKey('seg-b')),
                        SegmentedItem('c', 'Later', key: ValueKey('seg-c')),
                      ],
                      selected: selected,
                      onSelected: (value) {
                        changes++;
                        setState(() => selected = value);
                      },
                    ),
                  ),
                  const Padding(
                    padding: EdgeInsets.all(16),
                    child: Segmented<String>(
                      key: Key('none'),
                      items: [
                        SegmentedItem('a', 'All'),
                        SegmentedItem('b', 'Off'),
                      ],
                      selected: null,
                      onSelected: null,
                    ),
                  ),
                ],
              );
            },
          ),
          preference: PircMotionPreference.full,
        );
        expect(
          find.byKey(const ValueKey('segmented-indicator')),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('none')),
            matching: find.byKey(const ValueKey('segmented-indicator')),
          ),
          findsNothing,
        );
        final indicator = find.byKey(const ValueKey('segmented-indicator'));
        final slider = tester.widget<AnimatedPositioned>(indicator);
        expect(slider.duration, PircMotion.standard);
        expect(slider.curve, PircMotion.ease);
        final decoration =
            tester
                    .widget<DecoratedBox>(
                      find
                          .descendant(
                            of: indicator,
                            matching: find.byType(DecoratedBox),
                          )
                          .first,
                    )
                    .decoration
                as BoxDecoration;
        expect(decoration.color, light['surface.layer']);
        expect(
          decoration.borderRadius,
          BorderRadius.circular(PircRadius.md - 2),
        );
        expect(decoration.boxShadow, hasLength(1));

        final trackLeft = tester
            .getTopLeft(
              find
                  .descendant(
                    of: find.byKey(const Key('seg')),
                    matching: find.byType(Row),
                  )
                  .first,
            )
            .dx;
        final firstLeft = tester.getTopLeft(indicator).dx;
        expect(firstLeft, closeTo(trackLeft, 0.1));

        await tester.tap(find.byKey(const ValueKey('seg-b')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 125));
        final mid = tester.getTopLeft(indicator).dx;
        expect(mid, greaterThan(firstLeft));
        expect(
          mid,
          lessThan(tester.getTopLeft(find.byKey(const ValueKey('seg-b'))).dx),
        );
        await tester.pump(const Duration(milliseconds: 200));
        expect(
          tester.getTopLeft(indicator).dx,
          closeTo(
            tester.getTopLeft(find.byKey(const ValueKey('seg-b'))).dx,
            0.1,
          ),
        );
        expect(changes, 1);

        await tester.tap(find.byKey(const ValueKey('seg-a')));
        await tester.pumpAndSettle();
        expect(selected, 'a');
      },
    );

    testWidgets('semantics, keyboard, width change, large text and disabled', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      try {
        var selected = 'a';
        var changes = 0;
        final width = ValueNotifier<double>(320);
        await _pump(
          tester,
          StatefulBuilder(
            builder: (context, setState) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ValueListenableBuilder<double>(
                  valueListenable: width,
                  builder: (context, w, _) => Center(
                    child: SizedBox(
                      width: w,
                      child: Segmented<String>(
                        key: const Key('seg'),
                        items: const [
                          SegmentedItem('a', 'All', key: ValueKey('seg-a')),
                          SegmentedItem('b', 'Off', key: ValueKey('seg-b')),
                        ],
                        selected: selected,
                        onSelected: (value) {
                          changes++;
                          setState(() => selected = value);
                        },
                      ),
                    ),
                  ),
                ),
                SizedBox(
                  width: 320,
                  child: Segmented<String>(
                    key: const Key('locked'),
                    items: const [
                      SegmentedItem('a', 'All', key: ValueKey('locked-a')),
                      SegmentedItem('b', 'Off', key: ValueKey('locked-b')),
                    ],
                    selected: 'a',
                    onSelected: null,
                  ),
                ),
                SizedBox(
                  width: 280,
                  child: Segmented<String>(
                    key: const Key('wrap'),
                    items: const [
                      SegmentedItem(
                        'a',
                        'A longer option',
                        key: ValueKey('wrap-a'),
                      ),
                      SegmentedItem('b', 'Another', key: ValueKey('wrap-b')),
                      SegmentedItem('c', 'Later', key: ValueKey('wrap-c')),
                    ],
                    selected: 'b',
                    onSelected: (_) {},
                  ),
                ),
              ],
            ),
          ),
          size: const Size(375, 900),
          textScale: 2,
        );
        expect(tester.takeException(), isNull);
        final a = find.byKey(const ValueKey('seg-a'));
        final b = find.byKey(const ValueKey('seg-b'));
        expect(
          tester.getSemantics(a),
          isSemantics(
            label: 'All',
            isButton: true,
            isEnabled: true,
            isChecked: true,
            isInMutuallyExclusiveGroup: true,
            hasTapAction: true,
          ),
        );
        expect(
          tester.getSemantics(b),
          isSemantics(
            label: 'Off',
            isButton: true,
            isEnabled: true,
            isChecked: false,
            isInMutuallyExclusiveGroup: true,
            hasTapAction: true,
          ),
        );
        expect(
          tester.getSemantics(find.byKey(const ValueKey('locked-a'))),
          isSemantics(
            label: 'All',
            isButton: true,
            isEnabled: false,
            isChecked: true,
            isInMutuallyExclusiveGroup: true,
          ),
        );

        Focus.of(tester.element(find.text('Off').first)).requestFocus();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(changes, 1);
        expect(selected, 'b');
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.pumpAndSettle();
        expect(changes, 2);

        final indicator = find
            .byKey(const ValueKey('segmented-indicator'))
            .first;
        final beforeWidth = tester.widget<AnimatedPositioned>(indicator).width!;
        width.value = 240;
        await tester.pump();
        final after = tester.widget<AnimatedPositioned>(indicator);
        expect(after.duration, Duration.zero);
        expect(after.width, lessThan(beforeWidth));
        expect(tester.getSize(find.byKey(const ValueKey('seg'))).width, 240);

        await tester.tap(find.byKey(const ValueKey('locked-b')));
        await tester.pump();
        expect(selected, 'b');
        expect(
          find.descendant(
            of: find.byKey(const Key('locked')),
            matching: find.byType(Opacity),
          ),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const ValueKey('wrap-a')));
        await tester.pump();
        expect(tester.takeException(), isNull);
      } finally {
        semantics.dispose();
      }
    });

    testWidgets(
      'a value change gives one haptic and reselecting gives none',
      (tester) async {
        final calls = _recordHaptics(tester);
        var selected = 'a';
        await _pump(
          tester,
          StatefulBuilder(
            builder: (context, setState) => Segmented<String>(
              items: const [
                SegmentedItem('a', 'All'),
                SegmentedItem('b', 'Off'),
              ],
              selected: selected,
              onSelected: (value) => setState(() => selected = value),
            ),
          ),
        );
        await tester.tap(find.text('All'));
        await tester.pump();
        expect(calls, isEmpty);
        await tester.tap(find.text('Off'));
        await tester.pump();
        expect(calls, hasLength(1));
        await tester.tap(find.text('Off'));
        await tester.pump();
        expect(calls, hasLength(1));
      },
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );
  });

  group('PillChip and RadioRow states', () {
    testWidgets('PillChip hover, press scale, cancel, disabled and keyboard', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      try {
        var taps = 0;
        await _pump(
          tester,
          Column(
            children: [
              Wrap(
                children: [
                  PillChip(
                    key: const Key('chip'),
                    label: 'Rigorous',
                    selected: true,
                    onTap: () => taps++,
                  ),
                  PillChip(
                    key: const Key('off'),
                    label: 'Calm',
                    selected: false,
                    onTap: () => taps++,
                  ),
                  const PillChip(
                    key: Key('disabled'),
                    label: 'Disabled',
                    selected: false,
                    onTap: null,
                  ),
                ],
              ),
            ],
          ),
        );
        final chip = find.byKey(const Key('chip'));
        expect(tester.getSize(chip).height, 38);
        expect(_pressColor(tester, chip), light['action.primary']);
        expect(
          tester.getSemantics(chip),
          isSemantics(
            label: 'Rigorous',
            isButton: true,
            isEnabled: true,
            isSelected: true,
            hasTapAction: true,
          ),
        );
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        addTearDown(mouse.removePointer);
        await mouse.addPointer(location: Offset.zero);
        await mouse.moveTo(tester.getCenter(find.byKey(const Key('off'))));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        expect(
          _pressColor(tester, find.byKey(const Key('off'))),
          light['fill.hoverStrong'],
        );

        final press = await tester.startGesture(tester.getCenter(chip));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        expect(
          tester
              .widget<AnimatedScale>(
                find.descendant(of: chip, matching: find.byType(AnimatedScale)),
              )
              .scale,
          PircMotion.pressScale,
        );
        await press.cancel();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        expect(
          tester
              .widget<AnimatedScale>(
                find.descendant(of: chip, matching: find.byType(AnimatedScale)),
              )
              .scale,
          1,
        );
        expect(taps, 0);

        await tester.tap(chip);
        expect(taps, 1);
        Focus.of(tester.element(find.text('Rigorous'))).requestFocus();
        await tester.pump();
        expect(_focusColor(tester, chip), light['accent.default']);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        expect(taps, 2);
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.pump();
        expect(taps, 3);

        await tester.tap(find.byKey(const Key('disabled')));
        expect(taps, 3);
        expect(
          tester
              .widget<Opacity>(
                find
                    .descendant(
                      of: find.byKey(const Key('disabled')),
                      matching: find.byType(Opacity),
                    )
                    .first,
              )
              .opacity,
          0.45,
        );
      } finally {
        semantics.dispose();
      }
    });

    testWidgets('RadioRow selects with group semantics and keyboard', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      try {
        var taps = 0;
        final radio = find.byKey(const Key('radio'));
        await _pump(
          tester,
          GroupedList(
            children: [
              RadioRow(
                key: const Key('radio'),
                title: 'Only answer you',
                subtitle: 'A wrapping subtitle that stays readable',
                selected: true,
                onTap: () => taps++,
              ),
            ],
          ),
        );
        expect(
          tester.getSemantics(_semanticsOf(tester, radio)),
          isSemantics(
            label: 'Only answer you\nA wrapping subtitle that stays readable',
            isChecked: true,
            isInMutuallyExclusiveGroup: true,
            hasTapAction: true,
          ),
        );
        expect(_pressColor(tester, radio), light['fill.active']);
        Focus.of(tester.element(find.text('Only answer you'))).requestFocus();
        await tester.pumpAndSettle();
        expect(_focusColor(tester, radio), light['accent.default']);
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.pump();
        expect(taps, 1);
      } finally {
        semantics.dispose();
      }
    });
  });

  testWidgets('dark tokens keep the same state fills', (tester) async {
    var value = false;
    await _pump(
      tester,
      StatefulBuilder(
        builder: (context, setState) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Segmented<String>(
                items: const [
                  SegmentedItem('a', 'All'),
                  SegmentedItem('b', 'Off'),
                ],
                selected: 'a',
                onSelected: (_) {},
              ),
            ),
            GroupedList(
              children: [
                GroupedRow(
                  key: const Key('selected'),
                  title: 'Selected',
                  selected: true,
                  onTap: () {},
                ),
                GroupedSwitchRow(
                  key: const Key('switch'),
                  title: 'Switch',
                  value: value,
                  onChanged: (next) => setState(() => value = next),
                ),
              ],
            ),
          ],
        ),
      ),
      brightness: Brightness.dark,
    );
    expect(
      _pressColor(tester, find.byKey(const Key('selected'))),
      dark['fill.active'],
    );
    expect(dark['surface.layer'], isNot(light['surface.layer']));
  });
}
