import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: implementation_imports
import 'package:pirc_render/src/code_block.dart';

import 'support/render_theme.dart';

/// Text measured while [body] runs: every extra layout needs its own painter.
Future<int> _measured(Future<void> Function() body) async {
  var painters = 0;
  void count(ObjectEvent event) {
    if (event is ObjectCreated && event.object is TextPainter) painters++;
  }

  FlutterMemoryAllocations.instance.addListener(count);
  await body();
  FlutterMemoryAllocations.instance.removeListener(count);
  return painters;
}

void main() {
  late StateSetter rebuild;
  Future<void> open(WidgetTester tester, String source) => tester.pumpWidget(
    MaterialApp(
      theme: renderTestTheme(),
      home: Scaffold(
        body: StatefulBuilder(
          builder: (context, setState) {
            rebuild = setState;
            // A new widget each time, as a rebuilt message hands down.
            return NativeCodeBlock(source: source, language: 'go');
          },
        ),
      ),
    ),
  );

  Future<int> rebuilt(WidgetTester tester) => _measured(() async {
    rebuild(() {});
    await tester.pump();
  });

  for (final (name, source) in [
    ('a final line break', 'a := 1\nb := 2\n'),
    ('tabs', 'if a {\n\treturn\n}'),
  ]) {
    testWidgets('code with $name is not measured again', (tester) async {
      await open(tester, source);
      expect(await rebuilt(tester), 0);
    });
  }

  testWidgets('a final line break takes no layout of its own', (tester) async {
    final plain = await _measured(() => open(tester, 'a := 1\nb := 2'));
    await tester.pumpWidget(const SizedBox());
    final ended = await _measured(() => open(tester, 'a := 1\nb := 2\n'));
    expect(ended, plain);
    final shown = tester.widget<RichText>(
      find.descendant(
        of: find.byType(SingleChildScrollView),
        matching: find.byType(RichText),
      ),
    );
    expect(shown.maxLines, 2);
  });

  testWidgets('the tab width is measured once, however many tabs', (
    tester,
  ) async {
    final few = await _measured(() => open(tester, '\ta'));
    await tester.pumpWidget(const SizedBox());
    final many = await _measured(
      () => open(tester, '${'\t' * 20}a'),
    );
    expect(many, few);
  });
}
