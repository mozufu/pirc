import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_render/src/html_controls.dart';
import 'package:pirc_render/src/html_document_controls.dart';
import 'package:pirc_render/src/html_syntax.dart';
import 'package:pirc_render/src/native_html.dart';

import 'support/render_theme.dart';

/// A plain HTML document (no script) keeps what the user entered when its
/// renderer takes the controls a previous one retained.
void main() {
  const markup =
      '<p><input type="text" value="start"></p>'
      '<p><input type="checkbox"></p>';

  Widget app(NativeHtmlDocumentControls? owner, {Key? key}) => MaterialApp(
    theme: renderTestTheme(),
    home: Scaffold(
      body: NativeHtmlDocument(
        key: key,
        nodes: [NativeHtmlRaw(markup)],
        style: const TextStyle(fontSize: 15),
        styles: MarkdownStyleSheet(),
        builders: const {},
        markdownStyles: false,
        retainedControls: owner,
      ),
    ),
  );

  Future<void> fill(WidgetTester tester) async {
    await tester.enterText(find.byType(EditableText), 'typed');
    await tester.tap(find.byType(NativeHtmlControlWidget));
    await tester.pumpAndSettle();
  }

  void expectFilled(WidgetTester tester) {
    final text = tester.widget<EditableText>(find.byType(EditableText));
    expect(text.controller.text, 'typed');
    final control = tester.widget<NativeHtmlControlWidget>(
      find.byType(NativeHtmlControlWidget),
    );
    expect(control.state.isChecked(control.control.key), isTrue);
  }

  testWidgets('a new renderer takes over the retained controls', (
    tester,
  ) async {
    final owner = NativeHtmlDocumentControls();
    addTearDown(owner.dispose);
    await tester.pumpWidget(app(owner, key: const ValueKey(1)));
    await fill(tester);

    await tester.pumpWidget(app(owner, key: const ValueKey(2)));
    await tester.pumpAndSettle();

    expectFilled(tester);
  });

  testWidgets('a renderer that changes its owner takes what that one holds', (
    tester,
  ) async {
    final first = NativeHtmlDocumentControls();
    final second = NativeHtmlDocumentControls();
    addTearDown(first.dispose);
    addTearDown(second.dispose);
    await tester.pumpWidget(app(first));
    await fill(tester);

    // Parks the controls in [first] and starts afresh for [second], then
    // returns to [first].
    await tester.pumpWidget(app(second));
    await tester.pumpAndSettle();
    await tester.pumpWidget(app(first));
    await tester.pumpAndSettle();

    expectFilled(tester);
  });
}
