import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/render_bridge.dart';
import 'package:pirc_render/pirc_render.dart';

const _groups = [
  'comment',
  'keyword',
  'string',
  'number',
  'title',
  'type',
  'attr',
  'tag',
  'del',
  'meta',
];

double _contrast(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  return (math.max(x, y) + .05) / (math.min(x, y) + .05);
}

Iterable<InlineSpan> _spans(InlineSpan span) sync* {
  yield span;
  for (final child in (span as TextSpan).children ?? const <InlineSpan>[]) {
    yield* _spans(child);
  }
}

void main() {
  for (final brightness in Brightness.values) {
    test('${brightness.name} code colours are readable', () {
      final colors = renderColors(brightness);
      for (final group in _groups) {
        expect(
          _contrast(colors['web.hl-$group'], colors['code.bg']),
          greaterThanOrEqualTo(4.5),
          reason: group,
        );
      }
    });

    testWidgets('${brightness.name} code is coloured', (tester) async {
      final colors = renderColors(brightness);
      await tester.pumpWidget(
        MaterialApp(
          theme: appTheme(brightness),
          home: const Scaffold(
            body: NativeMarkdown(source: '```python\ndef f(): return 1\n```'),
          ),
        ),
      );
      final code = tester
          .widgetList<RichText>(find.byType(RichText))
          .firstWhere((text) => text.text.toPlainText().startsWith('def'));
      final seen = {
        for (final span in _spans(code.text)) (span as TextSpan).style?.color,
      };
      expect(seen, contains(colors['web.hl-keyword']));
      expect(seen, contains(colors['web.hl-number']));
    });

    testWidgets('${brightness.name} highlight classes in HTML show', (
      tester,
    ) async {
      final colors = renderColors(brightness);
      await tester.pumpWidget(
        MaterialApp(
          theme: appTheme(brightness),
          home: const Scaffold(
            body: NativeMarkdown(
              source:
                  '<pre><code><span class="hljs-keyword">let</span> '
                  '<span class="hljs-unheard-of">x</span></code></pre>',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Content could not be rendered'), findsNothing);
      final seen = {
        for (final text in tester.widgetList<RichText>(
          find.byWidgetPredicate((widget) => widget is RichText),
        ))
          for (final span in _spans(text.text))
            if (span is TextSpan && (span.text?.contains('let') ?? false))
              span.style?.color,
      };
      expect(seen, contains(colors['web.hl-keyword']));
    });
  }
}
