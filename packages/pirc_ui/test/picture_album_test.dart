import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_ui/pirc_ui.dart';

void main() {
  Future<List<int>> pump(WidgetTester tester, int count) async {
    final opened = <int>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: PircTheme.of(Brightness.light),
        home: Center(
          child: SizedBox(
            width: 282,
            child: PircPictureAlbum(
              count: count,
              labelOf: (index) => 'Picture $index',
              onOpen: opened.add,
              tileBuilder: (_, index) => SizedBox(key: ValueKey(index)),
            ),
          ),
        ),
      ),
    );
    return opened;
  }

  Rect tile(WidgetTester tester, int index) =>
      tester.getRect(find.byKey(ValueKey(index)));

  testWidgets('two stand beside each other', (tester) async {
    await pump(tester, 2);
    expect(tile(tester, 0).top, tile(tester, 1).top);
    expect(tile(tester, 0).size, const Size(140, 140));
    expect(tile(tester, 1).size, const Size(140, 140));
  });

  testWidgets('of three the first is wide', (tester) async {
    await pump(tester, 3);
    expect(tile(tester, 0).width, 282);
    expect(tile(tester, 1).top, greaterThan(tile(tester, 0).bottom));
    expect(tile(tester, 1).top, tile(tester, 2).top);
  });

  testWidgets('more than four fill a square, and the last says how many', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final opened = await pump(tester, 6);
    expect(find.byKey(const ValueKey(4)), findsNothing);
    expect(tile(tester, 2).left, tile(tester, 0).left);
    expect(tile(tester, 3).left, tile(tester, 1).left);
    expect(find.text('+2'), findsOneWidget);
    expect(find.bySemanticsLabel('Picture 3, +2'), findsOneWidget);
    await tester.tapAt(tile(tester, 3).center);
    await tester.tapAt(tile(tester, 0).center);
    expect(opened, [3, 0]);
    semantics.dispose();
  });

  testWidgets('four have no count over them', (tester) async {
    await pump(tester, 4);
    expect(find.textContaining('+'), findsNothing);
  });
}
