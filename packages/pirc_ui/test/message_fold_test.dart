import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_ui/pirc_ui.dart';

void main() {
  const body = Key('body');

  Future<void> pump(
    WidgetTester tester, {
    bool overflows = true,
    bool expanded = false,
    bool fade = true,
    double bodyWidth = 40,
    CrossAxisAlignment alignment = CrossAxisAlignment.start,
    VoidCallback? onToggle,
  }) => tester.pumpWidget(
    MaterialApp(
      theme: PircTheme.of(Brightness.light),
      home: Scaffold(
        body: Center(
          child: PircMessageFold(
            overflows: overflows,
            expanded: expanded,
            fade: fade,
            alignment: alignment,
            expandLabel: 'Show full message',
            collapseLabel: 'Collapse',
            onToggle: onToggle ?? () {},
            child: SizedBox(key: body, width: bodyWidth, height: 200),
          ),
        ),
      ),
    ),
  );

  bool fades() {
    var found = false;
    void visit(RenderObject object) {
      // ignore: invalid_use_of_protected_member
      if (object.debugLayer is ShaderMaskLayer) found = true;
      object.visitChildren(visit);
    }

    visit(find.byType(PircMessageFold).evaluate().single.renderObject!);
    return found;
  }

  testWidgets('a folded message fades out above its button', (tester) async {
    await pump(tester);
    expect(fades(), isTrue);
    expect(find.text('Show full message'), findsOneWidget);
    expect(
      tester.getTopLeft(find.byType(TextButton)).dy,
      greaterThanOrEqualTo(tester.getBottomLeft(find.byKey(body)).dy),
    );
  });

  testWidgets('the button is words and an arrow without a frame', (
    tester,
  ) async {
    for (final expanded in [false, true]) {
      await pump(tester, expanded: expanded);
      final material = tester.widget<Material>(
        find.descendant(
          of: find.byType(TextButton),
          matching: find.byType(Material),
        ),
      );
      expect(material.color?.a ?? 0, 0);
      expect((material.shape! as OutlinedBorder).side, BorderSide.none);
      expect(
        tester.getSize(find.byType(TextButton)).height,
        greaterThanOrEqualTo(44),
      );
    }
  });

  testWidgets('an open or a short message does not fade', (tester) async {
    await pump(tester, expanded: true);
    expect(fades(), isFalse);
    expect(find.text('Collapse'), findsOneWidget);
    // Text being selected stays clear to its end.
    await pump(tester, fade: false);
    expect(fades(), isFalse);
    await pump(tester, overflows: false);
    expect(fades(), isFalse);
    expect(find.byType(TextButton), findsNothing);
  });

  testWidgets('the button is in the middle and stretches nothing', (
    tester,
  ) async {
    await pump(tester, bodyWidth: 500);
    final wide = tester.getRect(find.byType(PircMessageFold));
    expect(wide.width, 500);
    expect(
      tester.getCenter(find.text('Show full message')).dx,
      closeTo(wide.center.dx, 14),
    );
    for (final (alignment, left) in [
      (CrossAxisAlignment.start, true),
      (CrossAxisAlignment.end, false),
    ]) {
      await pump(tester, alignment: alignment);
      final fold = tester.getRect(find.byType(PircMessageFold));
      final text = tester.getRect(find.byKey(body));
      expect(fold.width, lessThan(400));
      expect(left ? text.left : text.right, left ? fold.left : fold.right);
    }
  });

  testWidgets('a screen reader hears one button and its state', (tester) async {
    final semantics = tester.ensureSemantics();
    var toggles = 0;
    for (final (expanded, label) in [
      (false, 'Show full message'),
      (true, 'Collapse'),
    ]) {
      await pump(tester, expanded: expanded, onToggle: () => toggles++);
      final data = tester
          .getSemantics(find.byType(TextButton))
          .getSemanticsData();
      expect(data.label, label);
      expect(data.flagsCollection.isButton, isTrue);
      expect(
        data.flagsCollection.isExpanded,
        expanded ? Tristate.isTrue : Tristate.isFalse,
      );
      expect(data.hasAction(SemanticsAction.tap), isTrue);
    }
    await tester.tap(find.byType(TextButton));
    expect(toggles, 1);
    semantics.dispose();
  });
}
