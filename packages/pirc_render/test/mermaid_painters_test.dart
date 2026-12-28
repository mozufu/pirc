import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_render/pirc_render.dart';

import 'support/render_theme.dart';

const _diagrams = {
  'flowchart': 'graph LR\n  A -->|yes| B',
  'sequence': 'sequenceDiagram\n  A->>B: hello',
  'class': 'classDiagram\n  A <|-- B',
  'ER': 'erDiagram\n  A ||--o{ B : has',
  'state': 'stateDiagram-v2\n  [*] --> A',
  'gantt': 'gantt\n  A :2024-01-01, 1d',
  'pie': 'pie title T\n  "a" : 1\n  "b" : 2',
  'packet': 'packet-beta\n  0-15: "Source"',
  'radar':
      'radar-beta\naxis a["A"]\naxis b["B"]\naxis c["C"]\ncurve x{1, 2, 3}',
  'architecture':
      'architecture-beta\n  service a(server)[A]\n  service b(database)[B]\n'
      '  a:R --> L:b',
  'C4':
      'C4Context\n  Person(a, "A", "d")\n  System(b, "B")\n  Rel(a, b, "uses")',
  'requirement':
      'requirementDiagram\n  requirement r {\n    id: 1\n    text: t\n  }',
  'xy': 'xychart-beta\n  title "T"\n  x-axis [a, b]\n  bar [1, 2]',
  'quadrant': 'quadrantChart\n  title T\n  P: [0.3, 0.6]',
  'gitGraph': 'gitGraph\n  commit\n  branch b\n  commit',
  'mindmap': 'mindmap\n  root\n    a\n    b',
  'timeline': 'timeline\n  title T\n  2024 : a',
  'kanban': 'kanban\n  todo[To do]\n    t1[Task]',
  'sankey': 'sankey-beta\n\na,b,1',
  'journey': 'journey\n  title T\n  section S\n    task: 5: Me',
  'block': 'block-beta\n  a b c',
};

void main() {
  final alive = <Object>{};
  void track(ObjectEvent event) {
    if (event.object is! TextPainter) return;
    if (event is ObjectCreated) alive.add(event.object);
    if (event is ObjectDisposed) alive.remove(event.object);
  }

  for (final MapEntry(key: name, value: source) in _diagrams.entries) {
    testWidgets('a $name diagram releases its text painters', (tester) async {
      alive.clear();
      FlutterMemoryAllocations.instance.addListener(track);
      addTearDown(
        () => FlutterMemoryAllocations.instance.removeListener(track),
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: renderTestTheme(),
          home: Scaffold(
            body: SingleChildScrollView(
              child: NativeMarkdown(source: '```mermaid\n$source\n```'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Mermaid:'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      expect(alive.length, 0);
    });
  }
}
