import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_render/pirc_render.dart';

import 'support/render_theme.dart';

void main() {
  for (final end in ['1M', '1y', 'until b', 'soon', '100000y']) {
    testWidgets('a Gantt chart with "$end" is drawn or shown as source', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: renderTestTheme(),
          home: Scaffold(
            body: SingleChildScrollView(
              child: NativeMarkdown(
                source:
                    '```mermaid\ngantt\n  t1 :a, 2024-01-01, $end\n'
                    '  t2 :b, 2024-03-01, 1d\n```',
              ),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      expect(find.byType(ErrorWidget), findsNothing);
      expect(tester.getSize(find.byType(NativeMarkdown)).height, lessThan(600));
    });
  }
}
