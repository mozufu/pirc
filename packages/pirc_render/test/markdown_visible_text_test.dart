import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_render/pirc_render.dart';

import 'support/render_theme.dart';

void main() {
  test('the visible text has no markers', () {
    for (final (source, visible) in [
      ('## Plan', 'Plan'),
      ('hello **big *old* world**', 'hello big old world'),
      ('- one\n- **two**\n  1. three', 'one\ntwo\nthree'),
      ('Run `make all` now', 'Run make all now'),
      ('```sh\nmake **all**\n```', 'make **all**'),
      ('[the page](https://example.com/a)', 'the page'),
      ('| a | b |\n| - | - |\n| **c** | `d` |', 'a\nb\nc\nd'),
      (r'so $x^2$ is', 'so x^2 is'),
      ('![a cat](https://example.com/cat.png)', 'a cat'),
      ('a <b>bold</b> word', 'a bold word'),
      ('<p>shown<script>hidden()</script></p>', 'shown'),
      ('one\ntwo', 'one two'),
      ('plain', 'plain'),
      ('', ''),
    ]) {
      expect(NativeMarkdown.visibleText(source), visible, reason: source);
    }
    for (final (source, visible) in [
      ('one\ntwo  \nthree', 'one\ntwo\nthree'),
      ('a <b>bold</b> **word**', 'a <b>bold</b> word'),
      ('<div>\n**x**\n</div>\n\nafter', '<div>\n**x**\n</div>\nafter'),
      (
        'see ![a cat](https://a.example/c.png)',
        'see a cat (https://a.example/c.png)',
      ),
      ('![](https://a.example/c.png)', 'https://a.example/c.png'),
      ('![dot](data:image/png;base64,AAAA)', 'dot (data:)'),
      (
        '![held][ref]\n\n[ref]: https://a.example/r.png',
        'held (https://a.example/r.png)',
      ),
      (
        '| a |\n| - |\n| <i>x</i> ![y](https://a.example/y.png) |',
        'a\n<i>x</i> y (https://a.example/y.png)',
      ),
    ]) {
      expect(
        NativeMarkdown.visibleText(source, chat: true),
        visible,
        reason: source,
      );
    }
  });

  testWidgets('a chat message keeps its line breaks, folded and open', (
    tester,
  ) async {
    Future<String> drawn({required bool chat, double? limit}) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: renderTestTheme(),
          home: Scaffold(
            body: NativeMarkdown(
              source: 'one\ntwo',
              chat: chat,
              previewMaxHeight: limit,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return tester.widget<Text>(find.byType(Text)).textSpan!.toPlainText();
    }

    expect(await drawn(chat: true), 'one\ntwo');
    expect(await drawn(chat: true, limit: 200), 'one\ntwo');
    expect(await drawn(chat: false), 'one two');
  });
}
