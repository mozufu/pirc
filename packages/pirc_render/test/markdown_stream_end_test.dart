import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_render/pirc_render.dart';

import 'support/render_theme.dart';

const _documents = {
  'a numbered list with blank lines':
      'Intro\n\n1. one\n\n2. two\n\n3. three\n\nAfter',
  'numbered items with paragraphs':
      '1. **one**\n\n   body one\n\n2. two\n\n   body two\n\n3. three',
  'a fence between numbered items': '1. one\n\n```\ncode\n```\n\n2. two',
  'display formulas': 'Intro\n\n\$\$\nx^2\n\$\$\n\nmiddle\n\n\$\$y\$\$',
  'a formula with a blank line': 'Intro\n\n\$\$\na = 1\n\nb = 2\n\$\$\n\nafter',
  'a bracket formula with a blank line':
      'Intro\n\n\\[\na = 1\n\nb = 2\n\\]\n\nafter',
  'lines that begin with #': 'Intro\n#tag\nmore\n\n#1 item\n\nafter',
  'headings': 'para\n# Heading\ntext\n## Two\n\n\nmore',
};

void main() {
  for (final MapEntry(key: name, value: source) in _documents.entries) {
    testWidgets('$name keeps its height when the answer ends', (tester) async {
      Future<double> show(String text, {required bool streaming}) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: renderTestTheme(),
            home: Scaffold(
              body: SingleChildScrollView(
                child: NativeMarkdown(source: text, streaming: streaming),
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 100));
        return tester.getSize(find.byType(NativeMarkdown).first).height;
      }

      for (final size in [1, 3, 7]) {
        await tester.pumpWidget(const SizedBox());
        for (var at = size; at < source.length; at += size) {
          await show(source.substring(0, at), streaming: true);
        }
        await show(source, streaming: true);
        final before = await show(source, streaming: true);
        expect(
          await show(source, streaming: false),
          before,
          reason: 'in pieces of $size',
        );
      }
    });
  }
}
