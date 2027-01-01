import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_render/src/mermaid/pie.dart';

void main() {
  for (final dark in [false, true]) {
    final data =
        jsonDecode(
              File(
                '../../fixtures/mobile-parity/mermaid-${dark ? 'dark' : 'light'}-expected.json',
              ).readAsStringSync(),
            )
            as Map;
    final cases = ((data['widths'] as List).first as Map)['cases'] as List;
    for (final row in cases.where(
      (dynamic c) => (c['id'] as String).startsWith('pie-'),
    )) {
      test('pie actual pinned web semantics ${row['id']} dark=$dark', () {
        if (row['status'] == 'error') {
          expect(
            () => parseNativeMermaidPie(row['source'] as String),
            throwsFormatException,
          );
          return;
        }
        final diagram = parseNativeMermaidPie(row['source'] as String);
        final painter = MermaidPiePainter(diagram, dark, 'Arial');
        final svg = row['svg'] as Map;
        final texts = svg['texts'] as List;
        final actual = [
          ...diagram.slices.map(
            (e) => '${(e.value / diagram.total * 100).round()}%',
          ),
          diagram.title,
          ...diagram.sections.entries.map(diagram.legend),
        ];
        expect(actual, texts.map((dynamic t) => t['text']).toList());
        // The colours are the app's own: every slice differs from the next and
        // its words can be read.
        for (var i = 0; i < diagram.sections.length; i++) {
          final ground = painter.colorOf(i);
          expect(ground, isNot(painter.colorOf(i + 1)));
          final a = ground.computeLuminance() + .05;
          final b = painter.sliceTextColor.computeLuminance() + .05;
          expect(a > b ? a / b : b / a, greaterThan(4.5));
        }
        // Non-text geometry is independent of host SF/Arial font availability.
        expect(painter.size.height, 450);
        expect((svg['viewBox'] as String).split(' ').last, '450');
      });
    }
  }
}
