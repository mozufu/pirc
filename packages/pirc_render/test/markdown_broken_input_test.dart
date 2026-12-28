import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_render/pirc_render.dart';

import 'support/render_theme.dart';

/// Each source, and the text around or inside it that must stay readable.
const _cases = {
  'a line break in an inline formula': (r'before $a \\ b$ after', r'a \\ b'),
  'a line break in a parenthesis formula': (
    'before \\(a \\\\\nb\\) after',
    r'a \\',
  ),
  'one backslash too many': (r'before $\\frac{1}{2}$ after', r'\\frac{1}{2}'),
  'a trailing backslash pair': (r'before $a\\$ after', r'a\\'),
  'a line break inside a fraction': (
    r'before $\frac{a\\b}{2}$ after',
    r'\frac{a\\b}{2}',
  ),
  'a bracket with a final backslash': (
    'before\n\n[see the path C:\\\n\nafter',
    r'[see the path C:\',
  ),
  'a bracket with a final backslash in a list': (
    'before\n\n- [a\\\n\nafter',
    r'[a\',
  ),
  'a destination with a final backslash': (
    'before\n\n[a]: <b\\\n\nafter',
    r'[a]: <b\',
  ),
};

String _text(WidgetTester tester) => tester
    .widgetList(find.byWidgetPredicate((widget) => widget is RichText))
    .map((widget) => (widget as RichText).text.toPlainText())
    .join('\n');

void main() {
  for (final MapEntry(key: name, value: (source, kept)) in _cases.entries) {
    testWidgets('$name leaves the rest of the message', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: renderTestTheme(),
          home: Scaffold(
            body: SingleChildScrollView(child: NativeMarkdown(source: source)),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      expect(find.byType(ErrorWidget), findsNothing);
      final shown = _text(tester);
      expect(shown, contains('before'));
      expect(shown, contains('after'));
      expect(shown, contains(kept));
    });
  }

  testWidgets('a definition after text that is not one still resolves', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: renderTestTheme(),
        home: const Scaffold(
          body: NativeMarkdown(source: 'see [a]\n\n[b\\\n\n[a]: /u'),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(_text(tester), isNot(contains('/u')));
  });
}
