import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_render/pirc_render.dart';

import 'support/render_theme.dart';

String _lines(int count) =>
    [for (var i = 1; i <= count; i++) 'Preview line $i'].join('\u2028');

Widget _host(
  String source, {
  required double maxHeight,
  ValueChanged<bool>? onOverflow,
  bool streaming = false,
  double width = 300,
}) => MaterialApp(
  theme: renderTestTheme(),
  home: Scaffold(
    body: Align(
      alignment: Alignment.topLeft,
      child: SizedBox(
        width: width,
        child: NativeMarkdown(
          source: source,
          fontSize: 10,
          lineHeight: 1.5,
          streaming: streaming,
          previewMaxHeight: maxHeight,
          onPreviewOverflowChanged: onOverflow,
        ),
      ),
    ),
  ),
);

void main() {
  testWidgets('12 whole lines fit and 13 lines overflow the preview budget', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 800);
    addTearDown(tester.view.reset);
    var overflow = false;
    await tester.pumpWidget(
      _host(_lines(12), maxHeight: 12 * 15, onOverflow: (v) => overflow = v),
    );
    await tester.pumpAndSettle();
    expect(overflow, isFalse);
    expect(tester.getSize(find.byType(NativeMarkdown)).height, closeTo(180, 1));

    await tester.pumpWidget(
      _host(_lines(13), maxHeight: 12 * 15, onOverflow: (v) => overflow = v),
    );
    await tester.pumpAndSettle();
    expect(overflow, isTrue);
    expect(
      tester.getSize(find.byType(NativeMarkdown)).height,
      lessThanOrEqualTo(180.5),
    );
    expect(
      find.textContaining('Preview line 1', findRichText: true),
      findsOneWidget,
    );
  });

  testWidgets('later blocks are whole: an overflowing block is not painted', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 800);
    addTearDown(tester.view.reset);
    var overflow = false;
    const source = 'First paragraph\n\nSecond paragraph\n\nThird paragraph';
    await tester.pumpWidget(
      _host(source, maxHeight: 40, onOverflow: (v) => overflow = v),
    );
    await tester.pumpAndSettle();
    expect(overflow, isTrue);
    expect(
      find.textContaining('First paragraph', findRichText: true),
      findsOneWidget,
    );
    expect(
      find.textContaining('Second paragraph', findRichText: true),
      findsOneWidget,
    );
    expect(
      find.textContaining('Third paragraph', findRichText: true),
      findsNothing,
    );

    await tester.pumpWidget(
      _host(source, maxHeight: 70, onOverflow: (v) => overflow = v),
    );
    await tester.pumpAndSettle();
    expect(overflow, isFalse);
    expect(
      find.textContaining('Third paragraph', findRichText: true),
      findsOneWidget,
    );
  });

  testWidgets('an overlong first code block is capped to whole lines', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 800);
    addTearDown(tester.view.reset);
    var overflow = false;
    final code = List.generate(40, (i) => 'code line $i').join('\n');
    final source = '```text\n$code\n```';
    await tester.pumpWidget(
      _host(source, maxHeight: 120, onOverflow: (v) => overflow = v),
    );
    await tester.pumpAndSettle();
    expect(overflow, isTrue);
    final block = find.byType(NativeCodeBlock);
    expect(block, findsOneWidget);
    expect(tester.getSize(block).height, lessThanOrEqualTo(120.5));
    expect(
      find.textContaining('code line 39', findRichText: true),
      findsNothing,
    );
  });

  testWidgets('a long first paragraph is actually truncated, not clipped', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 800);
    addTearDown(tester.view.reset);
    var overflow = false;
    await tester.pumpWidget(
      _host(_lines(30), maxHeight: 3 * 15, onOverflow: (v) => overflow = v),
    );
    await tester.pumpAndSettle();
    expect(overflow, isTrue);
    expect(
      tester.getSize(find.byType(NativeMarkdown)).height,
      lessThanOrEqualTo(45.5),
    );
    expect(
      find.textContaining('Preview line 3', findRichText: true),
      findsOneWidget,
    );
    expect(
      find.textContaining('Preview line 4', findRichText: true),
      findsNothing,
    );
    final semantics = tester.ensureSemantics();
    expect(find.bySemanticsLabel(RegExp('Preview line 4')), findsNothing);
    semantics.dispose();

    // A wrapped English paragraph is measured by lines, not source newlines.
    final longText = List.generate(60, (i) => 'word${i + 1}').join(' ');
    await tester.pumpWidget(
      _host(longText, maxHeight: 3 * 15, onOverflow: (v) => overflow = v),
    );
    await tester.pumpAndSettle();
    expect(overflow, isTrue);
    expect(
      tester.getSize(find.byType(NativeMarkdown)).height,
      lessThanOrEqualTo(45.5),
    );
    expect(find.textContaining('word60', findRichText: true), findsNothing);
    final wideText = tester
        .widgetList<RichText>(
          find.descendant(
            of: find.byType(NativeMarkdown),
            matching: find.byType(RichText),
          ),
        )
        .map((rich) => rich.text.toPlainText())
        .join('\n');

    await tester.pumpWidget(
      _host(
        longText,
        maxHeight: 3 * 15,
        width: 120,
        onOverflow: (v) => overflow = v,
      ),
    );
    await tester.pumpAndSettle();
    expect(overflow, isTrue);
    expect(
      tester.getSize(find.byType(NativeMarkdown)).height,
      lessThanOrEqualTo(45.5),
    );
    final narrowText = tester
        .widgetList<RichText>(
          find.descendant(
            of: find.byType(NativeMarkdown),
            matching: find.byType(RichText),
          ),
        )
        .map((rich) => rich.text.toPlainText())
        .join('\n');
    expect(narrowText.length, lessThan(wideText.length));
    expect(narrowText, isNot(contains('word60')));

    // Inline links are kept in the actual bounded preview while hidden text
    // still disappears from the tree, selection and semantics.
    final linked =
        'Read [the guide](https://example.test) then ${List.generate(50, (i) => 'tail${i + 1}').join(' ')}';
    await tester.pumpWidget(
      _host(
        linked,
        maxHeight: 3 * 15,
        width: 300,
        onOverflow: (v) => overflow = v,
      ),
    );
    await tester.pumpAndSettle();
    expect(overflow, isTrue);
    expect(
      tester.getSize(find.byType(NativeMarkdown)).height,
      lessThanOrEqualTo(45.5),
    );
    expect(
      find.textContaining('the guide', findRichText: true),
      findsOneWidget,
    );
    expect(find.textContaining('tail50', findRichText: true), findsNothing);
  });

  testWidgets('a folded paragraph keeps spaces after inline formatting', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 800);
    addTearDown(tester.view.reset);

    String shownText() => tester
        .widgetList<RichText>(
          find.descendant(
            of: find.byType(NativeMarkdown),
            matching: find.byType(RichText),
          ),
        )
        .map((rich) => rich.text.toPlainText())
        .join();

    Future<String> shown(String source, {double? maxHeight}) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(
        MaterialApp(
          theme: renderTestTheme(),
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 300,
                child: NativeMarkdown(
                  source: source,
                  fontSize: 10,
                  lineHeight: 1.5,
                  previewMaxHeight: maxHeight,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return shownText();
    }

    final words = List.filled(60, 'please read this').join(' ');
    for (final (source, firstPhrase) in [
      ('**Note:** $words', 'Note: please read this'),
      (
        'See [the guide](https://example.test/a) $words',
        'See the guide please read this',
      ),
      ('This is *very* $words', 'This is very please read this'),
    ]) {
      final whole = await shown(source);
      final folded = await shown(source, maxHeight: 3 * 15);
      expect(folded.length, lessThan(whole.length), reason: 'it is folded');
      expect(whole, startsWith(firstPhrase), reason: source);
      expect(folded, startsWith(firstPhrase), reason: source);
      expect(whole, startsWith(folded), reason: source);
    }
  });

  testWidgets('streaming freezes the preview until a resize recomputes it', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 800);
    addTearDown(tester.view.reset);
    var overflow = false;
    await tester.pumpWidget(
      _host(
        _lines(2),
        maxHeight: 3 * 15,
        streaming: true,
        onOverflow: (v) => overflow = v,
      ),
    );
    await tester.pumpAndSettle();
    expect(overflow, isFalse);

    await tester.pumpWidget(
      _host(
        _lines(10),
        maxHeight: 3 * 15,
        streaming: true,
        onOverflow: (v) => overflow = v,
      ),
    );
    await tester.pumpAndSettle();
    expect(overflow, isTrue);
    expect(
      tester.getSize(find.byType(NativeMarkdown)).height,
      lessThanOrEqualTo(30.5),
    );
    expect(
      find.textContaining('Preview line 3', findRichText: true),
      findsNothing,
    );

    await tester.pumpWidget(
      _host(
        _lines(11),
        maxHeight: 3 * 15,
        streaming: true,
        onOverflow: (v) => overflow = v,
      ),
    );
    await tester.pumpAndSettle();
    expect(
      tester.getSize(find.byType(NativeMarkdown)).height,
      lessThanOrEqualTo(30.5),
    );

    // A larger budget clears the frozen preview and re-measures the current
    // received text.
    await tester.pumpWidget(
      _host(
        _lines(11),
        maxHeight: 11 * 15,
        streaming: true,
        onOverflow: (v) => overflow = v,
      ),
    );
    await tester.pumpAndSettle();
    expect(overflow, isFalse);
    expect(
      find.textContaining('Preview line 11', findRichText: true),
      findsOneWidget,
    );
  });

  testWidgets('an oversized nontext first block hides clipped semantics', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 800);
    addTearDown(tester.view.reset);
    var overflow = false;
    final rows = [
      for (var i = 0; i < 80; i++) '| cell $i | hidden row $i |',
    ].join('\n');
    final source = '| Name | Value |\n| --- | --- |\n$rows';
    await tester.pumpWidget(
      _host(source, maxHeight: 80, onOverflow: (v) => overflow = v),
    );
    await tester.pumpAndSettle();
    expect(overflow, isTrue);
    expect(
      tester.getSize(find.byType(NativeMarkdown).first).height,
      lessThanOrEqualTo(80.5),
    );
    final semantics = tester.ensureSemantics();
    expect(find.bySemanticsLabel(RegExp('hidden row 79')), findsNothing);
    semantics.dispose();
  });
}
