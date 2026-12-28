import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_render/pirc_render.dart';
// ignore: implementation_imports
import 'package:pirc_render/src/mermaid/parse_debug.dart';

import 'support/render_theme.dart';

const _diagrams = {
  'flowchart': 'graph LR\n  A --> B',
  'sequence': 'sequenceDiagram\n  A->>B: hello',
  'class': 'classDiagram\n  A <|-- B',
  'ER': 'erDiagram\n  A ||--o{ B : has',
  'state': 'stateDiagram-v2\n  [*] --> A',
  'gantt': 'gantt\n  A :2024-01-01, 1d',
};

void main() {
  for (final MapEntry(key: name, value: source) in _diagrams.entries) {
    testWidgets('a $name diagram is parsed once and then left alone', (
      tester,
    ) async {
      var parses = 0;
      debugOnMermaidParse = () => parses++;
      addTearDown(() {
        debugOnMermaidParse = null;
        tester.view.resetViewInsets();
      });
      final theme = renderTestTheme();
      late StateSetter rebuild;
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                rebuild = setState;
                return SingleChildScrollView(
                  child: NativeMarkdown(source: '```mermaid\n$source\n```'),
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(parses, 1);

      var paints = 0;
      debugProfilePaintsEnabled = true;
      debugOnProfilePaint = (object) {
        if (object is RenderCustomPaint) paints++;
      };
      for (var step = 1; step <= 5; step++) {
        rebuild(() {});
        tester.view.viewInsets = FakeViewPadding(bottom: 20.0 * step);
        await tester.pump();
      }
      debugProfilePaintsEnabled = false;
      debugOnProfilePaint = null;
      expect(parses, 1);
      expect(paints, 0, reason: 'painted again without a change');
    });
  }
}
