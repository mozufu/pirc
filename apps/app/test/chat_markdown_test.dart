import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/chat/thread_reading.dart';
import 'package:pirc_app/src/linked_text.dart';
import 'package:pirc_app/src/message_fold.dart';
import 'package:pirc_render/pirc_render.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/chat_fixtures.dart';
import 'support/harness.dart';
import 'support/markdown_text.dart';

final _potBubble = find.byWidgetPredicate((w) => w is Bubble && !w.mine);

Future<void> _pump(
  WidgetTester tester,
  String body, {
  double width = 375,
  bool reduceMotion = true,
  bool settle = true,
}) async {
  final fixture = ConversationFixture()
    ..messages = [messageJson(1, body, authorId: 'p-butler')];
  await pumpApp(
    tester,
    gateway: fixture.install(),
    location: '/chat?open=pot:p-butler',
    width: width,
    height: 1600,
    reduceMotion: reduceMotion,
    settle: settle,
  );
}

void main() {
  for (final (name, source, visible) in [
    ('a heading', '## Plan for today', 'Plan for today'),
    ('bold text', 'the **new release** is out', 'the new release is out'),
    ('a list', '- first thing\n- second thing', 'second thing'),
    (
      'a wide table',
      '| Name | Owner | Status | Notes |\n| - | - | - | - |\n'
          '| ${'gateway ' * 4}| butler | done | ${'nothing left ' * 4}|',
      'butler',
    ),
    (
      'a wide code block',
      '```sh\nmake ${'--very-long-option ' * 12}\n```',
      'make --very-long-option',
    ),
    ('a wide formula', '\$\$${List.filled(40, 'x_1').join('+')}\$\$', ''),
    ('a link', 'see [the report](https://a.example/r)', 'see the report'),
    ('single line breaks', 'one\ntwo\nthree', 'one\ntwo\nthree'),
  ]) {
    for (final width in [320.0, 1300.0]) {
      appTest('$name stays inside the bubble at $width', (tester) async {
        await _pump(tester, source, width: width);
        expect(tester.takeException(), isNull);
        final bubble = tester.getRect(_potBubble);
        // The outermost: the cells of a table are Markdown too.
        final markdown = find
            .descendant(of: _potBubble, matching: find.byType(NativeMarkdown))
            .first;
        final drawn = tester.getRect(markdown);
        expect(drawn.left, greaterThanOrEqualTo(bubble.left));
        expect(drawn.right, lessThanOrEqualTo(bubble.right));
        expect(drawnTextIn(tester, _potBubble), contains(visible));
      });
    }
  }

  appTest('a code block has Copy, and it copies the code alone', (
    tester,
  ) async {
    final copied = _recordClipboard(tester);
    await _pump(tester, 'Run this:\n\n```sh\nmake all\n```');
    await tester.tap(find.text('Copy'));
    await tester.pumpAndSettle();
    expect(copied.single.trim(), 'make all');
  });

  appTest('copying the message gives its source', (tester) async {
    const body = '## Plan\n\nthe **new release** is `out`';
    final copied = _recordClipboard(tester);
    await _pump(tester, body);
    await tester.longPress(find.textContaining('Plan', findRichText: true));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Copy whole message'));
    await tester.pumpAndSettle();
    expect(copied, [body]);
  });

  appTest('Select text works on the drawn message', (tester) async {
    await _pump(tester, 'the **new release** is out');
    await tester.longPress(find.byType(PotMessageBody));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Select text'));
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: _potBubble, matching: find.byType(SelectionArea)),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  appTest('a diagram and an SVG are pictures that open on the whole screen', (
    tester,
  ) async {
    await _pump(
      tester,
      '```mermaid\nflowchart LR\nA[Phone]-->B[Gateway]-->C[Node]\n```\n\n'
      '```svg\n<svg viewBox="0 0 40 20"><title>A flag</title>'
      '<rect width="40" height="20" fill="#36c"/></svg>\n```',
    );
    if (find.text('Show full message').evaluate().isNotEmpty) {
      await tester.tap(find.text('Show full message'));
      await tester.pumpAndSettle();
    }
    final bubble = tester.getRect(_potBubble);
    for (final (key, name) in [
      ('native-mermaid-block', 'Diagram'),
      ('native-svg-picture', 'A flag'),
    ]) {
      final block = find.byKey(ValueKey(key));
      expect(tester.getRect(block).right, lessThan(bubble.right));
      await tester.tapAt(
        tester.getRect(block).bottomCenter - const Offset(0, 24),
      );
      await tester.pumpAndSettle();
      final viewer = find.byKey(const ValueKey('image-viewer'));
      expect(viewer, findsOneWidget, reason: key);
      expect(find.descendant(of: viewer, matching: find.text(name)), findsOne);
      expect(tester.takeException(), isNull);
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(viewer, findsNothing);
    }
  });

  appTest('search finds a phrase across bold text and code', (tester) async {
    await _pump(tester, 'the **new** release\n\nrun `make all` today');
    await tester.tap(find.byTooltip('Search messages'));
    await tester.pumpAndSettle();
    final field = find.byKey(const ValueKey('message-search-field'));
    for (final (query, count) in [
      ('the new release', '1 of 1'),
      ('run make all today', '1 of 1'),
      ('**new**', 'No matches'),
    ]) {
      await tester.enterText(field, query);
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
      expect(find.text(count), findsOneWidget, reason: query);
    }
  });

  appTest('a new message appears bit by bit, already drawn as Markdown', (
    tester,
  ) async {
    final body = 'the **new release** is out ${'with more to read ' * 6}end';
    final fixture = ConversationFixture()
      ..messages = [messageJson(1, 'Hello', authorId: 'p-butler')];
    final gateway = fixture.install();
    await pumpApp(
      tester,
      gateway: gateway,
      location: '/chat?open=pot:p-butler',
      width: 375,
      height: 1600,
      overrides: [characterRevealEnabledProvider.overrideWithValue(true)],
    );
    fixture.messages.add(messageJson(2, body, authorId: 'p-butler'));
    gateway.socket('/api/hints')!.push({'type': 'threads_changed'});
    final row = find.byWidgetPredicate(
      (w) => w is PotMessageBody && w.body == body,
    );
    for (var i = 0; i < 40 && row.evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    await tester.pump(const Duration(milliseconds: 300));
    final part = drawnTextIn(tester, row);
    expect(part, isNot(contains('end')));
    expect(part, isNot(contains('**')));
    await tester.pumpAndSettle();
    expect(drawnTextIn(tester, row), contains('end'));
  });

  testWidgets('addresses in the user\'s own text look like links', (
    tester,
  ) async {
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        theme: PircTheme.of(Brightness.light),
        home: Builder(
          builder: (c) {
            context = c;
            return const SizedBox();
          },
        ),
      ),
    );
    List<String> links(String text) {
      final value = linkedText(context, text);
      if (value is String) return const [];
      expect((value as TextSpan).toPlainText(), text);
      return [
        for (final span in value.children!.cast<TextSpan>())
          if (span.style?.decoration == TextDecoration.underline) span.text!,
      ];
    }

    expect(links('no **address** here'), isEmpty);
    expect(links('see https://a.example/x, then (http://b.example/y).'), [
      'https://a.example/x',
      'http://b.example/y',
    ]);
    expect(links('https://a.example/w_(x)'), ['https://a.example/w_(x)']);
    expect(links('看https://a.example/中文。好'), ['https://a.example/中文']);
    expect(links('https://'), isEmpty);
  });
}

List<String> _recordClipboard(WidgetTester tester) {
  final copied = <String>[];
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (call) async {
      if (call.method == 'Clipboard.setData') {
        copied.add((call.arguments as Map)['text'] as String);
      }
      return null;
    },
  );
  addTearDown(
    () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      null,
    ),
  );
  return copied;
}
