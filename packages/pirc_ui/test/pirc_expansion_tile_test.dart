import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_ui/pirc_ui.dart';

const _tileKey = Key('expansion-tile');
const _bodyText = 'Expanded detail';

Future<void> _pumpMotion(
  WidgetTester tester,
  ValueNotifier<PircMotionPreference> preference,
  Widget child, {
  Brightness brightness = Brightness.light,
  bool systemReduced = false,
  Size size = const Size(375, 800),
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: PircTheme.of(brightness),
      builder: (context, appChild) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: systemReduced),
        child: appChild!,
      ),
      home: ValueListenableBuilder<PircMotionPreference>(
        valueListenable: preference,
        builder: (context, value, _) => PircMotionScope(
          preference: value,
          child: Scaffold(body: SingleChildScrollView(child: child)),
        ),
      ),
    ),
  );
}

Widget _tile({
  Key key = _tileKey,
  ValueChanged<bool>? onExpansionChanged,
  bool initiallyExpanded = false,
  List<Widget>? children,
  Widget? title,
  Widget? subtitle,
}) => PircExpansionTile(
  key: key,
  initiallyExpanded: initiallyExpanded,
  onExpansionChanged: onExpansionChanged,
  title: title ?? const Text('Details'),
  subtitle: subtitle,
  children: children ?? const [Text(_bodyText)],
);

double _tileHeight(WidgetTester tester, [Key key = _tileKey]) =>
    tester.getSize(find.byKey(key)).height;

double _bodyOpacity(WidgetTester tester, [Key key = _tileKey]) => tester
    .widget<Opacity>(
      find.descendant(of: find.byKey(key), matching: find.byType(Opacity)),
    )
    .opacity;

bool _focusInsideTile(WidgetTester tester, [Key key = _tileKey]) {
  final tile = tester.element(find.byKey(key));
  final focused = FocusManager.instance.primaryFocus?.context;
  if (focused == null) return false;
  var inside = focused == tile;
  focused.visitAncestorElements((element) {
    if (element == tile) {
      inside = true;
      return false;
    }
    return true;
  });
  return inside;
}

void main() {
  testWidgets('full motion expands with callback, height, fade and chevron', (
    tester,
  ) async {
    final preference = ValueNotifier(PircMotionPreference.full);
    addTearDown(preference.dispose);
    final changes = <bool>[];
    var bodyBuilds = 0;
    await _pumpMotion(
      tester,
      preference,
      _tile(
        onExpansionChanged: changes.add,
        children: [
          Builder(
            builder: (context) {
              bodyBuilds++;
              return const Text(_bodyText);
            },
          ),
        ],
      ),
    );

    final collapsedHeight = _tileHeight(tester);
    expect(find.text(_bodyText), findsNothing);
    expect(find.byIcon(LucideIcons.chevronDown), findsOneWidget);
    expect(find.byIcon(LucideIcons.chevronUp), findsNothing);
    expect(changes, isEmpty);
    expect(bodyBuilds, 0);

    await tester.tap(find.byKey(_tileKey));
    await tester.pump();
    expect(changes, [true]);
    expect(find.byIcon(LucideIcons.chevronUp), findsOneWidget);
    expect(find.byIcon(LucideIcons.chevronDown), findsNothing);
    expect(bodyBuilds, 1);

    await tester.pump(const Duration(milliseconds: 150));
    final midHeight = _tileHeight(tester);
    expect(midHeight, greaterThan(collapsedHeight));
    expect(_bodyOpacity(tester), greaterThan(0));
    expect(_bodyOpacity(tester), lessThan(1));
    expect(bodyBuilds, 1, reason: 'animation ticks must not rebuild children');

    await tester.pumpAndSettle();
    final expandedHeight = _tileHeight(tester);
    expect(midHeight, lessThan(expandedHeight));
    expect(_bodyOpacity(tester), 1);
    expect(find.text(_bodyText), findsOneWidget);
    expect(changes, [true]);
    expect(bodyBuilds, 1);
    expect(tester.binding.hasScheduledFrame, isFalse);

    await tester.tap(find.byKey(_tileKey));
    await tester.pump();
    expect(changes, [true, false]);
    expect(find.byIcon(LucideIcons.chevronDown), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 100));
    expect(_tileHeight(tester), lessThan(expandedHeight));
    expect(_bodyOpacity(tester), greaterThan(0));
    expect(_bodyOpacity(tester), lessThan(1));
    await tester.pumpAndSettle();
    expect(find.text(_bodyText), findsNothing);
    expect(_tileHeight(tester), collapsedHeight);
    expect(bodyBuilds, 1);
    expect(changes, [true, false]);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('initiallyExpanded starts open without calling the callback', (
    tester,
  ) async {
    final preference = ValueNotifier(PircMotionPreference.full);
    addTearDown(preference.dispose);
    final changes = <bool>[];
    await _pumpMotion(
      tester,
      preference,
      _tile(
        initiallyExpanded: true,
        onExpansionChanged: changes.add,
        children: const [SelectableText(_bodyText)],
      ),
    );
    await tester.pumpAndSettle();
    expect(changes, isEmpty);
    expect(find.byIcon(LucideIcons.chevronUp), findsOneWidget);
    expect(find.widgetWithText(SelectableText, _bodyText), findsOneWidget);
    expect(_tileHeight(tester), greaterThan(56));

    await tester.tap(find.byKey(_tileKey));
    await tester.pumpAndSettle();
    expect(changes, [false]);
    expect(find.byIcon(LucideIcons.chevronDown), findsOneWidget);
    expect(find.byType(SelectableText), findsNothing);
  });

  testWidgets('reduced motion fades at full height for both open and close', (
    tester,
  ) async {
    final preference = ValueNotifier(PircMotionPreference.reduced);
    addTearDown(preference.dispose);
    final changes = <bool>[];
    await _pumpMotion(
      tester,
      preference,
      _tile(onExpansionChanged: changes.add),
    );
    final collapsedHeight = _tileHeight(tester);

    await tester.tap(find.byKey(_tileKey));
    await tester.pump();
    expect(find.byIcon(LucideIcons.chevronUp), findsOneWidget);
    final openingHeight = _tileHeight(tester);
    expect(openingHeight, greaterThan(collapsedHeight));
    expect(_bodyOpacity(tester), 0);
    await tester.pump(const Duration(milliseconds: 75));
    expect(_tileHeight(tester), closeTo(openingHeight, 0.01));
    expect(_bodyOpacity(tester), closeTo(0.5, 0.05));
    await tester.pumpAndSettle();
    final expandedHeight = _tileHeight(tester);
    expect(expandedHeight, closeTo(openingHeight, 0.01));
    expect(_bodyOpacity(tester), 1);

    await tester.tap(find.byKey(_tileKey));
    await tester.pump();
    expect(find.byIcon(LucideIcons.chevronDown), findsOneWidget);
    expect(_tileHeight(tester), closeTo(expandedHeight, 0.01));
    await tester.pump(const Duration(milliseconds: 75));
    expect(find.text(_bodyText), findsOneWidget);
    expect(_tileHeight(tester), closeTo(expandedHeight, 0.01));
    expect(_bodyOpacity(tester), closeTo(0.5, 0.05));
    await tester.pumpAndSettle();
    expect(find.text(_bodyText), findsNothing);
    expect(_tileHeight(tester), collapsedHeight);
    expect(changes, [true, false]);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('off motion jumps immediately without scheduling frames', (
    tester,
  ) async {
    final preference = ValueNotifier(PircMotionPreference.off);
    addTearDown(preference.dispose);
    final changes = <bool>[];
    await _pumpMotion(
      tester,
      preference,
      _tile(onExpansionChanged: changes.add),
    );
    final collapsedHeight = _tileHeight(tester);

    await tester.tap(find.byKey(_tileKey));
    await tester.pump();
    expect(changes, [true]);
    expect(find.byIcon(LucideIcons.chevronUp), findsOneWidget);
    expect(find.text(_bodyText), findsOneWidget);
    expect(_bodyOpacity(tester), 1);
    final expandedHeight = _tileHeight(tester);
    expect(expandedHeight, greaterThan(collapsedHeight));
    await tester.pumpAndSettle();
    expect(tester.binding.hasScheduledFrame, isFalse);

    await tester.tap(find.byKey(_tileKey));
    await tester.pump();
    expect(changes, [true, false]);
    expect(find.byIcon(LucideIcons.chevronDown), findsOneWidget);
    expect(find.text(_bodyText), findsNothing);
    expect(_tileHeight(tester), collapsedHeight);
    await tester.pumpAndSettle();
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('system reduce motion wins over full preference', (tester) async {
    final preference = ValueNotifier(PircMotionPreference.full);
    addTearDown(preference.dispose);
    await _pumpMotion(tester, preference, _tile(), systemReduced: true);
    final collapsedHeight = _tileHeight(tester);
    await tester.tap(find.byKey(_tileKey));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 75));
    final height = _tileHeight(tester);
    expect(height, greaterThan(collapsedHeight));
    expect(_bodyOpacity(tester), closeTo(0.5, 0.05));
    final expandedHeight = height;
    await tester.pumpAndSettle();
    expect(_tileHeight(tester), closeTo(expandedHeight, 0.01));
    expect(_bodyOpacity(tester), 1);
  });

  testWidgets(
    'live policy changes finish off and reduced without rebuilding children',
    (tester) async {
      final preference = ValueNotifier(PircMotionPreference.full);
      addTearDown(preference.dispose);
      final changes = <bool>[];
      var bodyBuilds = 0;
      await _pumpMotion(
        tester,
        preference,
        _tile(
          onExpansionChanged: changes.add,
          children: [
            Builder(
              builder: (context) {
                bodyBuilds++;
                return const Text(_bodyText);
              },
            ),
          ],
        ),
      );
      final collapsedHeight = _tileHeight(tester);

      // Full -> off mid-flight lands on the final expanded state at once.
      await tester.tap(find.byKey(_tileKey));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(_bodyOpacity(tester), lessThan(1));
      final halfway = _tileHeight(tester);
      preference.value = PircMotionPreference.off;
      await tester.pump();
      expect(find.byIcon(LucideIcons.chevronUp), findsOneWidget);
      expect(_bodyOpacity(tester), 1);
      final expandedHeight = _tileHeight(tester);
      expect(expandedHeight, greaterThan(halfway));
      await tester.pumpAndSettle();
      expect(tester.binding.hasScheduledFrame, isFalse);
      expect(changes, [true]);
      expect(bodyBuilds, 1);

      // Off collapse is immediate, then full -> reduced mid-flight keeps the
      // final height while the opacity continues linearly.
      await tester.tap(find.byKey(_tileKey));
      await tester.pump();
      expect(find.text(_bodyText), findsNothing);
      expect(_tileHeight(tester), collapsedHeight);
      preference.value = PircMotionPreference.full;
      await tester.pump();
      await tester.tap(find.byKey(_tileKey));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      final fullMid = _bodyOpacity(tester);
      expect(fullMid, greaterThan(0));
      expect(fullMid, lessThan(1));
      final fullHeight = _tileHeight(tester);
      expect(fullHeight, lessThan(expandedHeight));

      preference.value = PircMotionPreference.reduced;
      await tester.pump();
      await tester.pump();
      expect(_tileHeight(tester), closeTo(expandedHeight, 0.01));
      expect(find.byIcon(LucideIcons.chevronUp), findsOneWidget);
      final reducedStart = _bodyOpacity(tester);
      expect(reducedStart, isNotNull);
      expect(reducedStart, greaterThan(fullMid));
      expect(reducedStart, lessThan(1));
      await tester.pump(const Duration(milliseconds: 75));
      final reducedMid = _bodyOpacity(tester);
      expect(reducedMid, greaterThan(reducedStart));
      expect(reducedMid, lessThan(1));
      expect(_tileHeight(tester), closeTo(expandedHeight, 0.01));
      await tester.pumpAndSettle();
      expect(_bodyOpacity(tester), 1);
      expect(changes, [true, false, true]);
      expect(bodyBuilds, 2);
      await tester.pumpAndSettle();
      expect(tester.binding.hasScheduledFrame, isFalse);

      // Reduced -> off while closing removes the fading body immediately.
      preference.value = PircMotionPreference.reduced;
      await tester.pump();
      await tester.tap(find.byKey(_tileKey));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 75));
      expect(find.text(_bodyText), findsOneWidget);
      expect(_bodyOpacity(tester), closeTo(0.5, 0.05));
      preference.value = PircMotionPreference.off;
      await tester.pump();
      expect(find.text(_bodyText), findsNothing);
      await tester.pumpAndSettle();
      expect(tester.binding.hasScheduledFrame, isFalse);
      expect(changes, [true, false, true, false]);
    },
  );

  testWidgets('keyboard toggle keeps focus on the tile', (tester) async {
    final preference = ValueNotifier(PircMotionPreference.full);
    addTearDown(preference.dispose);
    final changes = <bool>[];
    await _pumpMotion(
      tester,
      preference,
      _tile(
        onExpansionChanged: changes.add,
        children: const [SelectableText(_bodyText)],
      ),
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(_focusInsideTile(tester), isTrue);
    expect(FocusManager.instance.highlightMode, FocusHighlightMode.traditional);

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(changes, [true]);
    expect(_focusInsideTile(tester), isTrue);
    expect(find.byType(SelectableText), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(_focusInsideTile(tester), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(changes, [true, false]);
    expect(_focusInsideTile(tester), isTrue);
    expect(find.byType(SelectableText), findsNothing);
  });

  testWidgets('disabled tile is skipped by focus and taps', (tester) async {
    final preference = ValueNotifier(PircMotionPreference.full);
    addTearDown(preference.dispose);
    await _pumpMotion(
      tester,
      preference,
      const PircExpansionTile(
        key: _tileKey,
        enabled: false,
        title: Text('Details'),
        children: [Text(_bodyText)],
      ),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(_focusInsideTile(tester), isFalse);
    await tester.tap(find.byKey(_tileKey));
    await tester.pumpAndSettle();
    expect(find.text(_bodyText), findsNothing);
  });

  testWidgets(
    'chevron follows state and the trailing edge in both directions',
    (tester) async {
      final preference = ValueNotifier(PircMotionPreference.off);
      addTearDown(preference.dispose);
      for (final direction in TextDirection.values) {
        await _pumpMotion(
          tester,
          preference,
          KeyedSubtree(
            key: ValueKey(direction),
            child: Directionality(textDirection: direction, child: _tile()),
          ),
        );
        final title = find.text('Details');
        final collapsed = tester.getCenter(
          find.byIcon(LucideIcons.chevronDown),
        );
        if (direction == TextDirection.ltr) {
          expect(collapsed.dx, greaterThan(tester.getCenter(title).dx));
        } else {
          expect(collapsed.dx, lessThan(tester.getCenter(title).dx));
        }
        await tester.tap(find.byKey(_tileKey));
        await tester.pump();
        expect(find.byIcon(LucideIcons.chevronUp), findsOneWidget);
        expect(find.byIcon(LucideIcons.chevronDown), findsNothing);
        final expanded = tester.getCenter(find.byIcon(LucideIcons.chevronUp));
        expect(expanded.dx, closeTo(collapsed.dx, 0.01));
      }
    },
  );

  testWidgets('semantics expose button, expanded state and tap hint', (
    tester,
  ) async {
    final preference = ValueNotifier(PircMotionPreference.reduced);
    addTearDown(preference.dispose);
    final changes = <bool>[];
    await _pumpMotion(
      tester,
      preference,
      _tile(onExpansionChanged: changes.add),
    );
    final semantics = tester.getSemantics(find.text('Details'));
    var data = semantics.getSemanticsData();
    expect(data.flagsCollection.isButton, isTrue);
    expect(data.flagsCollection.isExpanded, ui.Tristate.isFalse);
    expect(data.hasAction(ui.SemanticsAction.tap), isTrue);
    expect(data.hint, isNotEmpty);

    await tester.tap(find.byKey(_tileKey));
    await tester.pumpAndSettle();
    final expanded = tester.getSemantics(find.text('Details'));
    data = expanded.getSemanticsData();
    expect(data.flagsCollection.isExpanded, ui.Tristate.isTrue);
    expect(data.hint, isNotEmpty);
    expect(changes, [true]);
  });

  testWidgets('theme colors and padding apply to header and chevron', (
    tester,
  ) async {
    final preference = ValueNotifier(PircMotionPreference.off);
    addTearDown(preference.dispose);
    final colors = PircTheme.colors(Brightness.dark);
    await _pumpMotion(
      tester,
      preference,
      _tile(subtitle: const Text('Supporting')),
      brightness: Brightness.dark,
    );
    final tile = find.byKey(_tileKey);
    final padding = tester.widget<ListTile>(
      find.descendant(of: tile, matching: find.byType(ListTile)),
    );
    expect(
      padding.contentPadding,
      PircTheme.of(Brightness.dark).expansionTileTheme.tilePadding,
    );
    final icon = find.byIcon(LucideIcons.chevronDown);
    expect(
      tester
          .renderObject<RenderParagraph>(
            find.descendant(of: icon, matching: find.byType(RichText)),
          )
          .text
          .style
          ?.color,
      colors['text.secondary'],
    );
  });
}
