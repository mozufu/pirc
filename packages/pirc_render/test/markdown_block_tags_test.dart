import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_render/pirc_render.dart';
// ignore: implementation_imports
import 'package:pirc_render/src/markdown_selection.dart';

import 'support/render_theme.dart';

void main() {
  testWidgets('a thousand messages register each block tag once', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: renderTestTheme(),
        home: Scaffold(
          body: SingleChildScrollView(
            child: Column(
              children: [
                for (var i = 0; i < 1000; i++)
                  NativeMarkdown(source: '> quoted $i'),
              ],
            ),
          ),
        ),
      ),
    );
    // Every message has the same few block builders.
    expect(debugBlockTagsRegistered, inInclusiveRange(1, 6));
    // Blocks of a registered tag still draw as blocks.
    expect(find.textContaining('quoted 999'), findsOneWidget);
  });
}
