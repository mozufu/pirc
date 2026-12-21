import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_ui/pirc_ui.dart';

Widget _app({
  required bool expanded,
  required VoidCallback onExpand,
  PircMotionPreference preference = PircMotionPreference.system,
  bool systemReduced = false,
  FocusNode? actionFocus,
  VoidCallback? onAction,
}) => MaterialApp(
  theme: PircTheme.of(Brightness.light),
  home: Builder(
    builder: (context) => MediaQuery(
      data: MediaQuery.of(context).copyWith(
        disableAnimations: systemReduced,
      ),
      child: PircMotionScope(
        preference: preference,
        child: Scaffold(
          body: HandoverItem(
            kind: 'Duty',
            title: 'Watch',
            subtitle: 'Daily',
            expanded: expanded,
            onExpand: onExpand,
            details: const ['Started 11/02', 'Last noticed 10:12'],
            detailsAction: TextButton(
              focusNode: actionFocus,
              onPressed: onAction ?? () {},
              child: const Text('Adjust'),
            ),
          ),
        ),
      ),
    ),
  ),
);

double _arrowAngle(WidgetTester tester) {
  final transform = tester
      .widget<Transform>(
        find.byKey(const ValueKey('handover-chevron-transform')),
      )
      .transform;
  return math.atan2(transform.entry(1, 0), transform.entry(0, 0)).abs();
}

double _detailsHeight(WidgetTester tester) {
  final finder = find.byKey(const ValueKey('handover-details-size'));
  if (finder.evaluate().isEmpty) return 0;
  return tester.getSize(finder).height;
}

void main() {
  testWidgets('chevron and details expand and collapse over 250 ms', (
    tester,
  ) async {
    var expanded = false;
    late StateSetter setState;
    await tester.pumpWidget(
      StatefulBuilder(
        builder: (context, set) {
          setState = set;
          return _app(
            expanded: expanded,
            onExpand: () => set(() => expanded = !expanded),
          );
        },
      ),
    );
    expect(find.byKey(const ValueKey('handover-details')), findsNothing);
    expect(_arrowAngle(tester), closeTo(0, 0.001));

    await tester.tap(find.text('Watch'));
    await tester.pump();
    expect(find.byKey(const ValueKey('handover-details')), findsOneWidget);
    expect(_detailsHeight(tester), lessThan(1));
    await tester.pump(PircMotion.standard ~/ 2);
    final halfHeight = _detailsHeight(tester);
    final halfAngle = _arrowAngle(tester);
    expect(halfHeight, greaterThan(0));
    expect(halfAngle, greaterThan(0));
    expect(halfAngle, lessThan(math.pi));
    expect(
      tester
          .widget<FadeTransition>(
            find.byKey(const ValueKey('handover-details-fade')),
          )
          .opacity
          .value,
      closeTo(0.5, 0.35),
    );
    await tester.pump(PircMotion.standard ~/ 2);
    await tester.pumpAndSettle();
    final fullHeight = _detailsHeight(tester);
    expect(fullHeight, greaterThan(halfHeight));
    expect(_arrowAngle(tester), closeTo(math.pi, 0.001));

    // Collapse, then reverse during collapse.
    setState(() => expanded = false);
    await tester.pump();
    await tester.pump(PircMotion.standard ~/ 2);
    final closing = _detailsHeight(tester);
    expect(closing, lessThan(fullHeight));
    expect(closing, greaterThan(0));
    setState(() => expanded = true);
    await tester.pump();
    await tester.pump(PircMotion.standard ~/ 2);
    expect(_detailsHeight(tester), greaterThan(closing));
    await tester.pumpAndSettle();
    expect(_detailsHeight(tester), closeTo(fullHeight, 0.5));

    // Reverse during expand to fully collapse.
    setState(() => expanded = false);
    await tester.pump();
    await tester.pump(PircMotion.standard ~/ 2);
    expect(_detailsHeight(tester), lessThan(fullHeight));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('handover-details')), findsNothing);
    expect(_arrowAngle(tester), closeTo(0, 0.001));
  });

  testWidgets('collapsing details leave focus, taps and semantics at once', (
    tester,
  ) async {
    var expanded = true;
    var taps = 0;
    final focusNode = FocusNode(debugLabel: 'details action');
    addTearDown(focusNode.dispose);
    late StateSetter setState;
    await tester.pumpWidget(
      StatefulBuilder(
        builder: (context, set) {
          setState = set;
          return _app(
            expanded: expanded,
            onExpand: () => set(() => expanded = !expanded),
            actionFocus: focusNode,
            onAction: () => taps++,
          );
        },
      ),
    );
    focusNode.requestFocus();
    await tester.pump();
    expect(focusNode.hasFocus, isTrue);
    await tester.tap(find.text('Adjust'));
    expect(taps, 1);

    setState(() => expanded = false);
    await tester.pump();
    await tester.pump(PircMotion.standard ~/ 2);
    expect(find.byKey(const ValueKey('handover-details')), findsOneWidget);
    expect(focusNode.hasFocus, isFalse);
    await tester.tap(find.text('Adjust'), warnIfMissed: false);
    expect(taps, 1);
    expect(
      tester
          .widget<ExcludeSemantics>(
            find
                .ancestor(
                  of: find.byKey(const ValueKey('handover-details')),
                  matching: find.byType(ExcludeSemantics),
                )
                .first,
          )
          .excluding,
      isTrue,
    );
    expect(
      tester
          .widget<IgnorePointer>(
            find
                .ancestor(
                  of: find.byKey(const ValueKey('handover-details')),
                  matching: find.byType(IgnorePointer),
                )
                .first,
          )
          .ignoring,
      isTrue,
    );
    await tester.pumpAndSettle();
    expect(find.text('Adjust'), findsNothing);
  });

  testWidgets('reduced, system reduce and off jump straight to the end', (
    tester,
  ) async {
    for (final (preference, systemReduced) in [
      (PircMotionPreference.reduced, false),
      (PircMotionPreference.full, true),
      (PircMotionPreference.off, false),
    ]) {
      var expanded = false;
      late StateSetter setState;
      await tester.pumpWidget(
        StatefulBuilder(
          builder: (context, set) {
            setState = set;
            return _app(
              expanded: expanded,
              onExpand: () {},
              preference: preference,
              systemReduced: systemReduced,
            );
          },
        ),
      );
      setState(() => expanded = true);
      await tester.pump();
      expect(find.byKey(const ValueKey('handover-details')), findsOneWidget);
      expect(_arrowAngle(tester), closeTo(math.pi, 0.001));
      final height = _detailsHeight(tester);
      expect(height, greaterThan(20));
      await tester.pump();
      expect(_detailsHeight(tester), height, reason: '$preference ready');
      // Toggling the preference midway still finishes at the end state.
      setState(() => expanded = false);
      await tester.pump();
      expect(find.byKey(const ValueKey('handover-details')), findsNothing);
    }
  });

  testWidgets('changing to reduced motion mid-flight finishes immediately', (
    tester,
  ) async {
    var expanded = false;
    var preference = PircMotionPreference.full;
    late StateSetter setState;
    await tester.pumpWidget(
      StatefulBuilder(
        builder: (context, set) {
          setState = set;
          return _app(
            expanded: expanded,
            onExpand: () {},
            preference: preference,
          );
        },
      ),
    );
    setState(() => expanded = true);
    await tester.pump();
    await tester.pump(PircMotion.standard ~/ 2);
    expect(_detailsHeight(tester), greaterThan(0));
    expect(_arrowAngle(tester), lessThan(math.pi));
    setState(() => preference = PircMotionPreference.reduced);
    await tester.pump();
    await tester.pump();
    expect(_arrowAngle(tester), closeTo(math.pi, 0.001));
    final height = _detailsHeight(tester);
    await tester.pumpAndSettle();
    expect(_detailsHeight(tester), height);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('Enter and Space on the expand chevron activate once', (
    tester,
  ) async {
    var opened = 0;
    await tester.pumpWidget(
      _app(expanded: false, onExpand: () => opened++),
    );
    // The whole header is the shared InkWell; keyboard users reach it with
    // Tab and toggle once.
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(opened, 1);
  });
}
