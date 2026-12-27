// The "today" line of a Gantt chart. A device west or east of UTC shows the
// difference; CI runs this file in Taipei.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_render/src/mermaid/gantt_parser.dart';
import 'package:pirc_render/src/mermaid/gantt_rendering.dart';

void main() {
  testWidgets('the today line is at the time on the device clock', (
    tester,
  ) async {
    final seven = DateTime(2026, 12, 28, 7);
    final diagram = parseNativeMermaidGantt('''
gantt
dateFormat YYYY-MM-DD HH:mm
Work :2026-12-27 00:00, 2026-12-30 00:00
''', clock: seven);
    await tester.pumpWidget(
      MaterialApp(
        home: NativeMermaidGantt(diagram: diagram, dark: false, clock: seven),
      ),
    );
    final paint = tester.widget<CustomPaint>(
      find.byWidgetPredicate(
        (w) => w is CustomPaint && w.painter is NativeGanttPainter,
      ),
    );
    final layout = (paint.painter! as NativeGanttPainter).layout;
    final x = layout.x(DateTime.utc(2026, 12, 28, 7));
    expect(
      find.byWidget(paint),
      paints..something(
        (method, arguments) =>
            method == #drawLine && arguments[0] == Offset(x, 25),
      ),
    );
  });
}
