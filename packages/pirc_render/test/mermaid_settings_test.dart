import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_render/pirc_render.dart';

import 'support/render_theme.dart';

void main() {
  for (final MapEntry(key: name, value: source) in {
    'a theme': '%%{init: {"theme": "forest"}}%%\nflowchart TD\nA --> B',
    'a theme over several lines':
        '%%{\n  init: {\n    "theme": "dark"\n  }\n}%%\npie\n"a": 1\n"b": 2',
    'front matter':
        '---\ntitle: "Release plan"\nconfig:\n  theme: dark\n---\n'
        'flowchart LR\nA --> B',
  }.entries) {
    testWidgets('$name does not keep a diagram from being drawn', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: renderTestTheme(),
          home: Scaffold(
            body: SingleChildScrollView(child: NativeMermaid(source: source)),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      expect(find.textContaining('Mermaid:'), findsNothing);
      expect(
        find.text('Release plan'),
        name == 'front matter' ? findsOneWidget : findsNothing,
      );
    });
  }
}
