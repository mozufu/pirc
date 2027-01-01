import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_render/src/mermaid/flowchart.dart';

void main() {
  test(
    'transparent paints and zero stroke width retain valid CSS semantics',
    () {
      final graph = parseNativeMermaidFlowchart(
        'flowchart LR\nA[Test]\nstyle A fill:none,stroke:none,stroke-width:0',
      );
      expect(graph.nodes.single.style.fill, const Color(0x00000000));
      expect(graph.nodes.single.style.stroke, const Color(0x00000000));
      expect(graph.nodes.single.style.strokeWidth, 0);
      // What is no colour leaves the theme's in place.
      expect(
        parseNativeMermaidFlowchart(
          'flowchart LR\nA[Test]\nstyle A color:none,font-size:18px',
        ).nodes.single.style.color,
        isNull,
      );
    },
  );

  test('inline classes preserve adjacent dotted and solid edges', () {
    for (final edge in ['-->', '-.->', '==>']) {
      final graph = parseNativeMermaidFlowchart(
        'flowchart LR\nclassDef hot fill:red\nA[Start]:::hot${edge}B[End]',
      );
      expect(graph.nodes.first.style.fill, const Color(0xffff0000));
      expect(graph.nodes.last.id, 'B');
      expect(graph.edges.single.to, 'B');
    }
  });

  test('parses the pinned TD flowchart syntax and legacy labels', () {
    final graph = parseNativeMermaidFlowchart('''
flowchart TD
A[Start] --> B{Ready?}
B -- yes --> C[Run]
B -- no --> D[Wait]
''');

    expect(graph.direction, 'TB');
    expect(graph.nodes.map((node) => node.id), ['A', 'B', 'C', 'D']);
    expect(graph.nodes[1].shape, MermaidFlowNodeShape.diamond);
    expect(graph.edges, hasLength(3));
    expect(graph.edges.map((edge) => edge.label), ['', 'yes', 'no']);
    expect(
      graph.edges.every((edge) => edge.endMarker == MermaidFlowMarker.arrow),
      isTrue,
    );
  });

  test('parses direction, shapes, chained edges, line styles and markers', () {
    final graph = parseNativeMermaidFlowchart('''
flowchart LR
A((Start)) -.->|dotted| B(Round) ==> C{Decision} --- D[End]
E o--o F
''');

    expect(graph.direction, 'LR');
    expect(graph.nodes.map((node) => node.shape), [
      MermaidFlowNodeShape.circle,
      MermaidFlowNodeShape.rounded,
      MermaidFlowNodeShape.diamond,
      MermaidFlowNodeShape.rectangle,
      MermaidFlowNodeShape.rectangle,
      MermaidFlowNodeShape.rectangle,
    ]);
    expect(graph.edges.map((edge) => edge.lineStyle), [
      MermaidFlowLineStyle.dotted,
      MermaidFlowLineStyle.thick,
      MermaidFlowLineStyle.solid,
      MermaidFlowLineStyle.solid,
    ]);
    expect(graph.edges.first.label, 'dotted');
    expect(graph.edges.last.startMarker, MermaidFlowMarker.circle);
    expect(graph.edges.last.endMarker, MermaidFlowMarker.circle);
  });

  test('layout ranks directed edges and bounds cycles safely', () {
    final dag = parseNativeMermaidFlowchart('''
flowchart LR
A[One] --> B[Two] --> C[Three]
''');
    final dagLayout = layoutNativeMermaidFlowchart(dag);
    final dagById = {
      for (final node in dagLayout.nodes) node.node.id: node.bounds,
    };
    expect(dagById['A']!.center.dx, lessThan(dagById['B']!.center.dx));
    expect(dagById['B']!.center.dx, lessThan(dagById['C']!.center.dx));

    final graph = parseNativeMermaidFlowchart('''
flowchart LR
A[One] --> B[Two] --> C[Three]
C --> A
''');
    final layout = layoutNativeMermaidFlowchart(graph);
    final byId = {for (final node in layout.nodes) node.node.id: node.bounds};

    expect(layout.size.width, greaterThan(0));
    expect(layout.size.height, greaterThan(0));
    expect(byId.keys, containsAll(['A', 'B', 'C']));
    expect(layout.edges, hasLength(3));
    expect(
      layout.edges.every((edge) => edge.path.computeMetrics().first.length > 0),
      isTrue,
    );
    expect(byId.values.toSet(), hasLength(3));
  });

  test('lays out every supported direction along its directed axis', () {
    for (final direction in ['TD', 'TB', 'LR', 'BT', 'RL']) {
      final graph = parseNativeMermaidFlowchart('''
flowchart $direction
A[Start] --> B[Finish]
''');
      final layout = layoutNativeMermaidFlowchart(graph);
      final bounds = {
        for (final node in layout.nodes) node.node.id: node.bounds,
      };
      final start = bounds['A']!.center;
      final finish = bounds['B']!.center;

      if (direction == 'LR') {
        expect(start.dx, lessThan(finish.dx), reason: direction);
      } else if (direction == 'RL') {
        expect(start.dx, greaterThan(finish.dx), reason: direction);
      } else if (direction == 'BT') {
        expect(start.dy, greaterThan(finish.dy), reason: direction);
      } else {
        expect(start.dy, lessThan(finish.dy), reason: direction);
      }
    }
  });

  test('reports unsupported directives and incomplete syntax', () {
    expect(
      () => parseNativeMermaidFlowchart(
        '%%{init: {"theme":"dark"}}%%\nflowchart TD\nA-->B',
      ),
      throwsFormatException,
    );
    expect(
      () => parseNativeMermaidFlowchart('flowchart TD\nA -->'),
      throwsFormatException,
    );
  });

  test('parses adjacent dotted operators without absorbing them into IDs', () {
    final graph = parseNativeMermaidFlowchart('''
flowchart LR
A-.->B-.->C
''');

    expect(graph.nodes.map((node) => node.id), ['A', 'B', 'C']);
    expect(graph.edges, hasLength(2));
    expect(
      graph.edges.every(
        (edge) => edge.lineStyle == MermaidFlowLineStyle.dotted,
      ),
      isTrue,
    );
  });

  testWidgets('builds a native painter with a semantic chart label', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: NativeMermaidFlowchart(
            source: 'flowchart TD\nA[Start] --> B[End]',
            dark: false,
          ),
        ),
      ),
    );
    expect(
      find.byKey(const ValueKey('native-mermaid-flowchart')),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel(RegExp(r'Flowchart, direction TB.*Start.*End')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    semantics.dispose();
  });

  test('every bracket of Mermaid has its shape', () {
    final graph = parseNativeMermaidFlowchart(r'''
flowchart LR
a[a] & b(b) & c{c} --> d((d)) & e([e])
f[[f]] --> g[(g)] --> h(((h))) --> i{{i}}
j[/j/] --> k[\k\] --> l[/l\] --> m[\m/]
n>n] --> o@{ shape: cyl, label: "Store, all" } --> p@{ shape: unheard-of }
q["a (b) [c]"] --> r(f(x))
''');
    expect(
      {for (final node in graph.nodes) node.id: node.shape.name},
      {
        'a': 'rectangle',
        'b': 'rounded',
        'c': 'diamond',
        'd': 'circle',
        'e': 'stadium',
        'f': 'subroutine',
        'g': 'cylinder',
        'h': 'doubleCircle',
        'i': 'hexagon',
        'j': 'leanRight',
        'k': 'leanLeft',
        'l': 'trapezoid',
        'm': 'inverseTrapezoid',
        'n': 'flag',
        'o': 'cylinder',
        'p': 'rectangle',
        'q': 'rectangle',
        'r': 'rounded',
      },
    );
    String label(String id) =>
        graph.nodes.singleWhere((node) => node.id == id).label;
    expect(label('o'), 'Store, all');
    expect(label('q'), 'a (b) [c]');
    expect(label('r'), 'f(x)');
    // Three by two.
    expect(graph.edges.take(6).map((edge) => '${edge.from}${edge.to}'), [
      'ad',
      'ae',
      'bd',
      'be',
      'cd',
      'ce',
    ]);
  });

  test('links of any length, hidden ones and words in other scripts', () {
    final graph = parseNativeMermaidFlowchart('''
graph
開始 ----> 結束
結束 -..-> A
A ~~~ B
B <-- both ways --> C
C == "`**thick** one`" ==> D
D -- <b>bold</b> --- E
click A "https://example.test"
linkStyle 0 stroke:#f00
''');
    expect(graph.direction, 'TB');
    expect(graph.nodes.first.id, '開始');
    expect(
      [
        for (final edge in graph.edges)
          (edge.lineStyle.name, edge.endMarker.name, edge.label, edge.hidden),
      ],
      [
        ('solid', 'arrow', '', false),
        ('dotted', 'arrow', '', false),
        ('solid', 'none', '', true),
        ('solid', 'arrow', 'both ways', false),
        ('thick', 'arrow', 'thick one', false),
        ('solid', 'none', 'bold', false),
      ],
    );
    expect(graph.edges[3].startMarker, MermaidFlowMarker.arrow);
  });

  test('a subgraph is a frame around its nodes, and frames nest', () {
    final graph = parseNativeMermaidFlowchart('''
flowchart LR
user --> gate
subgraph home [Home node]
  direction TB
  gate --> work
  subgraph agents
    one & two
  end
  work --> one
end
two --> far
home --> far
home --> work
style home fill:#fee
''');
    expect(graph.nodes.map((node) => node.id), isNot(contains('home')));
    expect(graph.groups.map((group) => (group.id, group.label, group.parent)), [
      ('home', 'Home node', null),
      ('agents', 'agents', 'home'),
    ]);
    expect(graph.groups.first.style.fill, const Color(0xffffeeee));

    final layout = layoutNativeMermaidFlowchart(graph);
    Rect at(String id) =>
        layout.nodes.singleWhere((item) => item.node.id == id).bounds;
    final [home, agents] = [for (final item in layout.groups) item.bounds];
    final page = Offset.zero & layout.size;
    bool holds(Rect outer, Rect inner) => outer.expandToInclude(inner) == outer;
    expect(holds(page, home), isTrue);
    expect(holds(home, agents), isTrue);
    for (final id in ['gate', 'work', 'one', 'two']) {
      expect(holds(home, at(id)), isTrue, reason: id);
      expect(holds(agents, at(id)), id.length == 3, reason: id);
    }
    for (final id in ['user', 'far']) {
      expect(home.overlaps(at(id)), isFalse, reason: id);
    }
    expect(at('gate').bottom, lessThan(at('work').top));
    // The frame has no line to what it holds itself.
    expect(layout.edges, hasLength(graph.edges.length - 1));
    for (final item in layout.edges.where((item) => item.edge.to == 'far')) {
      final metric = item.path.computeMetrics().single;
      final end = metric.getTangentForOffset(metric.length)!.position;
      expect(at('far').inflate(1).contains(end), isTrue);
    }
  });

  test('a long connection goes around the nodes between its ends', () {
    final layout = layoutNativeMermaidFlowchart(
      parseNativeMermaidFlowchart(
        'flowchart TD\nA --> B\nB --> C\nC --> D\nA --> D\nB --> D',
      ),
    );
    for (final item in layout.edges) {
      for (final metric in item.path.computeMetrics()) {
        for (var at = 0.0; at < metric.length; at += 2) {
          final point = metric.getTangentForOffset(at)!.position;
          for (final node in layout.nodes) {
            if ([item.edge.from, item.edge.to].contains(node.node.id)) continue;
            expect(node.bounds.contains(point), isFalse);
          }
        }
      }
    }
  });

  test('ranks are put in an order without needless crossings', () {
    final layout = layoutNativeMermaidFlowchart(
      parseNativeMermaidFlowchart(
        'flowchart TD\nA\nB\nC\nX\nY\nZ\nA --> Z\nB --> Y\nC --> X',
      ),
    );
    double x(String id) =>
        layout.nodes.singleWhere((item) => item.node.id == id).bounds.center.dx;
    expect((x('A') - x('B')).sign, (x('Z') - x('Y')).sign);
    expect((x('B') - x('C')).sign, (x('Y') - x('X')).sign);
  });

  test('a loop is ranked from where the author began it', () {
    final layout = layoutNativeMermaidFlowchart(
      parseNativeMermaidFlowchart(
        'flowchart TD\nS --> T\nT --> F\nF --> T\nT --> E',
      ),
    );
    double y(String id) =>
        layout.nodes.singleWhere((item) => item.node.id == id).bounds.top;
    expect(y('T'), lessThan(y('F')));
    expect(y('S'), lessThan(y('T')));
  });

  test('the arrow of a connection that leads back is not under a node', () {
    for (final direction in ['TD', 'LR']) {
      final layout = layoutNativeMermaidFlowchart(
        parseNativeMermaidFlowchart(
          'flowchart $direction\nA --> B{Wide enough?}\nB --> C\nB --> D\n'
          'C --> B\nD --> B\nB --> B',
        ),
      );
      final page = Offset.zero & layout.size;
      for (final item in layout.edges.where((item) => item.edge.to == 'B')) {
        final metric = item.path.computeMetrics().single;
        final before = metric.getTangentForOffset(metric.length - 6)!.position;
        expect(metric.length, greaterThan(12));
        expect(page.contains(before), isTrue);
        final corners = layout.nodes
            .singleWhere((node) => node.node.id == 'B')
            .node
            .shape
            .outline(
              layout.nodes.singleWhere((node) => node.node.id == 'B').bounds,
            );
        expect(corners.contains(before), isFalse, reason: direction);
      }
    }
  });
}
