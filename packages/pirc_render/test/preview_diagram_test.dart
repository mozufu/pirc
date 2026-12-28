import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_render/pirc_render.dart';
// ignore: implementation_imports
import 'package:pirc_render/src/mermaid/flowchart.dart';

import 'support/render_theme.dart';

const _source = 'Here it is.\n\n```mermaid\ngraph LR\n  A --> B\n```';

void main() {
  testWidgets('a diagram after a sentence is drawn in a short message', (
    tester,
  ) async {
    final overflow = <bool>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: renderTestTheme(),
        home: Scaffold(
          body: NativeMarkdown(
            source: _source,
            previewMaxHeight: 400,
            onPreviewOverflowChanged: overflow.add,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(NativeMermaidFlowchart), findsOneWidget);
    expect(find.textContaining('graph LR', findRichText: true), findsNothing);
    expect(overflow.last, isFalse);
  });
}
