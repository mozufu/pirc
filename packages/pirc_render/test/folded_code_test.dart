// A folded message that has finished must look and copy like the same message
// loaded at once: no part of a code block as code, no cut markup.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_render/pirc_render.dart';

import 'support/render_theme.dart';

final _code = [
  for (var i = 1; i <= 30; i++) 'line_$i = compute($i)',
].join('\n');
final _replies = {
  'code first': '```python\n$_code\n```\n\nRun it.',
  'code after a sentence':
      'Here is the script:\n\n```python\n$_code\n```\n\nRun it.',
};
final _steps = [
  for (var i = 1; i <= 12; i++)
    'Step $i: **important part $i** and [the guide $i](https://example.test/$i).',
].join('\n\n');

Widget _host(String source, {bool streaming = false, double? budget = 300}) =>
    MaterialApp(
      theme: renderTestTheme(),
      home: Scaffold(
        body: SingleChildScrollView(
          child: SizedBox(
            width: 390,
            child: NativeMarkdown(
              source: source,
              streaming: streaming,
              previewMaxHeight: budget,
              onPreviewOverflowChanged: (_) {},
            ),
          ),
        ),
      ),
    );

/// Shows [reply] as it streams in, then as the finished message.
Future<void> _receive(WidgetTester tester, String reply) async {
  for (var at = 7; at < reply.length; at += 7) {
    await tester.pumpWidget(_host(reply.substring(0, at), streaming: true));
    await tester.pump(const Duration(milliseconds: 80));
  }
  await tester.pumpWidget(_host(reply));
  await tester.pumpAndSettle();
}

/// Presses "Copy" of each code block on screen.
Future<List<String>> _copyAll(WidgetTester tester) async {
  final clipboard = <String>[];
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'Clipboard.setData') {
      clipboard.add((call.arguments as Map)['text'] as String);
    }
    return null;
  });
  addTearDown(
    () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
  );
  final buttons = find.descendant(
    of: find.byType(NativeCodeBlock),
    matching: find.text('Copy'),
  );
  for (var i = buttons.evaluate().length - 1; i >= 0; i--) {
    await tester.tap(buttons.at(i));
    await tester.pump();
  }
  await tester.pump(const Duration(seconds: 3));
  return clipboard;
}

/// The painted text of the message.
String _shown(WidgetTester tester) => [
  for (final rich in tester.widgetList<RichText>(
    find.descendant(
      of: find.byType(NativeMarkdown),
      matching: find.byType(RichText),
    ),
  ))
    rich.text.toPlainText(),
].join('\n');

void main() {
  testWidgets('a refused copy is not called copied', (tester) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        throw PlatformException(code: 'REFUSED');
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await tester.pumpWidget(_host('```dart\nfinal a = 1;\n```'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Copy'));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.text('Copied'), findsNothing);
    expect(find.text('Could not copy'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('Copy'), findsOneWidget);
  });

  for (final MapEntry(key: name, value: reply) in _replies.entries) {
    testWidgets('$name: Copy gives the whole block after streaming', (
      tester,
    ) async {
      await _receive(tester, reply);
      for (final text in await _copyAll(tester)) {
        expect(text, _code, reason: 'a part of the code was copied');
      }
    });

    testWidgets('control: $name, loaded at once', (tester) async {
      await tester.pumpWidget(_host(reply));
      await tester.pumpAndSettle();
      final copied = await _copyAll(tester);
      // Only a first block is shown bounded; a later one waits for the fold.
      expect(copied, name == 'code first' ? [_code] : isEmpty);
    });

    testWidgets('control: $name, streamed, then unfolded', (tester) async {
      await _receive(tester, reply);
      await tester.pumpWidget(_host(reply, budget: null));
      await tester.pumpAndSettle();
      expect(await _copyAll(tester), [_code]);
    });
  }

  testWidgets('a code block that opens a message copies what has arrived', (
    tester,
  ) async {
    final reply = _replies['code first']!;
    final half = reply.substring(0, reply.indexOf('line_25'));
    for (var at = 7; at < half.length; at += 7) {
      await tester.pumpWidget(_host(half.substring(0, at), streaming: true));
      await tester.pump(const Duration(milliseconds: 80));
    }
    await tester.pumpWidget(_host(half, streaming: true));
    await tester.pumpAndSettle();
    final copied = await _copyAll(tester);
    expect(copied.single, contains('line_24 = compute(24)'));
  });

  testWidgets('steps: the finished message shows no cut markup', (
    tester,
  ) async {
    await _receive(tester, _steps);
    final shown = _shown(tester);
    expect(shown, isNot(contains('**')), reason: 'cut markup');
    expect(shown.trimRight(), endsWith('.'), reason: 'a cut step');
  });

  testWidgets('control: steps, loaded at once', (tester) async {
    await tester.pumpWidget(_host(_steps));
    await tester.pumpAndSettle();
    final shown = _shown(tester);
    expect(shown, isNot(contains('**')));
    expect(shown.trimRight(), endsWith('.'));
  });
}
