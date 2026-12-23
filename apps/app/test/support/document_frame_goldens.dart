import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/document_frame.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'document_frame_fake.dart';
import 'fonts.dart';

/// What the app itself draws of a document frame: loading, not run here, and
/// not available, from top to bottom. There is no design mock: the notices are
/// the shared inline notice and spinner. Nothing in the app opens the frame yet.
void runDocumentFrameGoldens({required bool chinese}) {
  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    final name =
        'document_frame_states_375_${mode.name}${chinese ? '_zh' : ''}';
    testWidgets(name.replaceAll('_', ' '), (tester) async {
      await tester.runAsync(
        () => chinese
            ? loadGoldenFonts(textFont: cjkGoldenFont)
            : loadGoldenFonts(),
      );
      final frames = FakeDocumentFrames();
      await pumpDocumentPage(
        tester,
        frames: frames,
        size: const Size(375, 480),
        mode: mode,
        locale: Locale(chinese ? 'zh' : 'en'),
        body: const Padding(
          padding: EdgeInsets.all(PircSpacing.stackLg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: PircSpacing.stackLg,
            children: [
              SizedBox(height: 160, child: DocumentFrameView(html: 'one')),
              SizedBox(height: 100, child: DocumentFrameView(html: 'two')),
              SizedBox(height: 100, child: DocumentFrameView(html: 'three')),
            ],
          ),
        ),
      );
      frames.frames[1].page.refused();
      frames.frames[2].page.loaded();
      await tester.pump(DocumentFrameView.answerLimit);
      await tester.pump(const Duration(seconds: 1));
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/$name.png'),
      );
    });
  }
}
