import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_render/pirc_render.dart';

import 'support/render_theme.dart';

void main() {
  for (final preview in [null, 400.0]) {
    final mode = preview == null ? 'a message' : 'a folded message';
    testWidgets('$mode rebuilt without a change is not drawn again', (
      tester,
    ) async {
      var draws = 0;
      Widget image(Uri uri, String? title, String? alt) {
        draws++;
        return const SizedBox(width: 10, height: 10);
      }

      late StateSetter rebuild;
      var source = 'Text with **bold** and ![a](a.png).';
      await tester.pumpWidget(
        MaterialApp(
          theme: renderTestTheme(),
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                rebuild = setState;
                return SingleChildScrollView(
                  child: NativeMarkdown(
                    source: source,
                    previewMaxHeight: preview,
                    imageBuilder: image,
                  ),
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final first = draws;
      for (var step = 0; step < 5; step++) {
        rebuild(() {});
        await tester.pump();
      }
      expect(draws, first);
      rebuild(() => source = '$source More.');
      await tester.pumpAndSettle();
      expect(draws, greaterThan(first));
    });
  }
}
