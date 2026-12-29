import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_render/pirc_render.dart';
import 'package:pirc_render/src/mermaid/journey_parser.dart';
import 'package:pirc_render/src/mermaid/journey_rendering.dart';
import 'package:pirc_render/src/mermaid/kanban_parser.dart';
import 'package:pirc_render/src/mermaid/kanban_rendering.dart';
import 'package:pirc_render/src/mermaid/sequence.dart';

List<Map<String, dynamic>> _cases(String name) {
  final file = File('../../fixtures/mobile-parity/$name');
  final data = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
  return (data['cases'] as List).cast<Map<String, dynamic>>();
}

String _fenced(String id) {
  final source =
      _cases('mermaid.json').firstWhere((item) => item['id'] == id)['source']
          as String;
  return source.replaceFirst('```mermaid\n', '').replaceFirst('\n```', '');
}

void main() {
  test('reads a sequence: participants, messages in order and a note', () {
    final greeting = parseNativeMermaidSequence(_fenced('sequence-greeting'));
    expect(greeting.participants.map((p) => (p.id, p.label)), [
      ('A', 'Alice'),
      ('B', 'Bob'),
    ]);
    expect(
      greeting.events.cast<NativeSequenceMessage>().map(
        (m) => (m.from, m.to, m.text, m.arrow),
      ),
      [
        ('A', 'B', 'Hello', NativeSequenceArrow.solid),
        ('B', 'A', 'Hi', NativeSequenceArrow.dashed),
      ],
    );

    final self = parseNativeMermaidSequence(_fenced('sequence-self-note'));
    final note = self.events.last as NativeSequenceNote;
    expect(note.placement, NativeSequenceNotePlacement.right);
    expect(note.participants, ['A']);
    expect(note.text, 'Decision made');

    final layout = layoutNativeMermaidSequence(greeting);
    expect(
      layout.participantCenters['A']!,
      lessThan(layout.participantCenters['B']!),
    );
    expect(layout.events[0].lineY!, lessThan(layout.events[1].lineY!));
  });

  test('reads journeys as the pinned Mermaid parser records them', () {
    final references = _cases('mermaid-journey.json');
    for (final reference in references) {
      final parsed = parseNativeMermaidJourney(reference['source'] as String);
      expect(
        {
          'title': parsed.title,
          'accessibleTitle': parsed.accessibleTitle,
          'accessibleDescription': parsed.accessibleDescription,
          'sections': [for (final section in parsed.sections) section.name],
          'tasks': [
            for (final task in parsed.tasks)
              {
                'label': task.label,
                'section': task.sectionName,
                'score': task.score,
                'actors': task.actors,
              },
          ],
          'actors': parsed.actors,
        },
        reference['expected'],
        reason: reference['id'] as String,
      );
      final layout = layoutNativeMermaidJourney(
        parsed,
        width: 390,
        dark: false,
      );
      expect(layout.tasks, hasLength(parsed.tasks.length));
      expect(layout.size.width, lessThanOrEqualTo(390));
    }
  });

  test('reads boards as the pinned Mermaid parser records them', () {
    for (final reference in _cases('mermaid-kanban.json')) {
      final board = parseNativeMermaidKanban(reference['source'] as String);
      final nodes = (reference['expectedNodes'] as List)
          .cast<Map<String, dynamic>>();
      Map<String, Object?> node(Map<String, dynamic> item) => {
        'id': item['id'],
        'label': item['label'],
        'level': item['level'],
        'ticket': item['ticket'],
        'assigned': item['assigned'],
        'priority': item['priority'],
      };
      final columns = nodes.where((item) => item['isGroup'] == true);
      expect(
        [
          for (final column in board.columns) ...[
            {
              'id': column.id,
              'label': column.label,
              'level': column.sourceLevel,
              'ticket': column.ticket,
              'assigned': null,
              'priority': null,
            },
            for (final card in column.cards)
              {
                'id': card.id,
                'label': card.label,
                'level': card.sourceLevel,
                'ticket': card.ticket,
                'assigned': card.assigned,
                'priority': card.priority,
              },
          ],
        ],
        [
          for (final column in columns) ...[
            node(column),
            for (final card in nodes.where(
              (item) => item['parentId'] == column['id'],
            ))
              node(card),
          ],
        ],
        reason: reference['id'] as String,
      );
      final layout = layoutNativeMermaidKanban(board, width: 390, dark: false);
      expect(layout.columns, hasLength(board.columns.length));
    }
  });

  testWidgets('draws a sequence, a journey and a board, not their source', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final diagrams = <(String, Type, Pattern)>[
      (
        _fenced('sequence-greeting'),
        NativeMermaidSequence,
        'Alice to Bob: Hello',
      ),
      (
        _cases('mermaid-journey.json').first['source'] as String,
        NativeMermaidJourney,
        'Checkout journey',
      ),
      (
        _cases('mermaid-kanban.json').first['source'] as String,
        NativeMermaidKanban,
        'Kanban board',
      ),
    ];
    for (final (source, type, label) in diagrams) {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(
            extensions: const [
              RenderColors({
                'web.bg': Colors.white,
                'web.line-dark': Colors.grey,
              }),
            ],
          ),
          home: Scaffold(
            body: SingleChildScrollView(child: NativeMermaid(source: source)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(type), findsOneWidget);
      expect(find.textContaining('Mermaid:'), findsNothing);
      expect(
        find.bySemanticsLabel(RegExp(label.toString())),
        findsOneWidget,
        reason: '$type',
      );
    }
    semantics.dispose();
  });
}
