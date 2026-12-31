import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_ui/pirc_ui.dart';

/// All text drawn inside [area], one line for each paragraph.
String drawnTextIn(WidgetTester tester, Finder area) => tester
    .widgetList<RichText>(
      find.descendant(of: area, matching: find.byType(RichText)),
    )
    .map((text) => text.text.toPlainText())
    .join('\n');

/// The hostile message of the conversation tests: its Markdown is drawn, its
/// HTML and its image show as text.
void expectSafeMarkdown(WidgetTester tester, Finder area) {
  final drawn = drawnTextIn(tester, area);
  expect(drawn, isNot(contains('**')));
  expect(drawn, contains('Pay now open'));
  expect(drawn, contains('<img src="https://evil.example/p.png">'));
  expect(drawn, contains('photo (https://evil.example/q.png)'));
  expect(drawn, contains('<form action="/api/devices"><button>Send</button>'));
  expect(drawn, contains('<div><img src="https://evil.example/r.png"></div>'));
}

/// The text of the user's [bubble]: links in it have a style of their own.
String plainTextOf(Bubble bubble) => switch (bubble.text) {
  final InlineSpan span => span.toPlainText(),
  final text => '$text',
};
