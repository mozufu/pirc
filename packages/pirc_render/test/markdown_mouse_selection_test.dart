import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_render/pirc_render.dart';

import 'support/render_theme.dart';

/// Each source and what a drag from its start to its end copies.
const _documents = {
  'inner list items': (
    'Start\n\n- outer one\n  - inner alpha\n  - inner beta\n- outer two\n\nEnd',
    'Start\n\nouter one\ninner alpha\ninner beta\nouter two\nEnd',
  ),
  'table cells': (
    'Start\n\n| a | b |\n|---|---|\n| one | two |\n| `x` | four |\n\nEnd',
    'Start\n\na\tb\none\ttwo\nx\tfour\nEnd',
  ),
  'inline code': (
    'Start `code one` middle `code two` tail\n\nEnd',
    'Start code one middle code two tail\n\nEnd',
  ),
  'the first lines of code': (
    'Start\n\n```python\nfirst = 1\nsecond = 2\nthird = 3\n```\n\nEnd',
    'Start\n\npython\nfirst = 1\nsecond = 2\nthird = 3\nEnd',
  ),
  'a quote with inline code': (
    'Start\n\n> quoted `c`\n> - q item\n>   - q inner\n\nEnd',
    'Start\n\nquoted c\n\nq item\nq inner\nEnd',
  ),
};

List<String> _clipboard(WidgetTester tester) {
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

Future<void> _show(WidgetTester tester, String source) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: renderTestTheme(),
      home: Scaffold(
        body: Padding(
          padding: const EdgeInsets.all(20),
          child: NativeMarkdown(source: source),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// Drags with the mouse in steps, as a hand does, and copies.
Future<String> _drag(
  WidgetTester tester,
  List<String> clipboard,
  Offset from,
  Offset to,
) async {
  await tester.tapAt(const Offset(780, 590));
  await tester.pump(const Duration(seconds: 1));
  clipboard.clear();
  final gesture = await tester.startGesture(
    from,
    kind: PointerDeviceKind.mouse,
  );
  await tester.pump();
  for (var step = 1; step <= 24; step++) {
    await gesture.moveTo(Offset.lerp(from, to, step / 24)!);
    await tester.pump(const Duration(milliseconds: 16));
  }
  await gesture.up();
  await tester.pump(const Duration(seconds: 1));
  await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  await tester.pump();
  return clipboard.lastOrNull ?? '';
}

void main() {
  for (final MapEntry(key: name, value: (source, text)) in _documents.entries) {
    testWidgets('a drag either way copies $name', (tester) async {
      final clipboard = _clipboard(tester);
      await _show(tester, source);
      final first = tester.getRect(
        find.textContaining('Start', findRichText: true).first,
      );
      final last = tester.getRect(
        find.textContaining('End', findRichText: true).last,
      );
      final start = first.topLeft + const Offset(.5, 5);
      final end = Offset(420, last.center.dy);
      expect(await _drag(tester, clipboard, start, end), text);
      expect(await _drag(tester, clipboard, end, start), text);
    });
  }

  testWidgets('a drag within a line with formulas leaves no gap', (
    tester,
  ) async {
    const text = 'aa alpha x+y omega z zz';
    final clipboard = _clipboard(tester);
    await _show(tester, r'aa alpha $x+y$ omega $z$ zz');
    final y = tester.getTopLeft(find.byType(NativeMarkdown)).dy + 12;
    final stops = [for (var x = 21.0; x < 460; x += 46) x];
    for (final from in stops) {
      for (final to in stops.where((x) => x != from)) {
        final copied = await _drag(
          tester,
          clipboard,
          Offset(from, y),
          Offset(to, y),
        );
        expect(text, contains(copied.trimRight()), reason: '$from to $to');
      }
    }
  });
}
