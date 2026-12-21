@Tags(['golden'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/feedback_motion_gallery.dart';
import 'support/fonts.dart';

// Keep the CJK face in a separate test isolate from the Latin goldens.
void main() {
  for (final brightness in Brightness.values) {
    final mode = brightness.name;
    testWidgets('feedback motion zh-TW at phone width, $mode', (tester) async {
      await tester.runAsync(() => loadGoldenFonts(textFont: cjkGoldenFont));
      tester.view.devicePixelRatio = 2;
      tester.view.physicalSize = const Size(375 * 2, 820 * 2);
      addTearDown(tester.view.reset);
      final gallery = GlobalKey<FeedbackMotionGalleryState>();
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(size: Size(375, 820), devicePixelRatio: 2),
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: PircTheme.of(brightness),
            home: PircMotionScope(
              preference: PircMotionPreference.full,
              child: Scaffold(
                body: SingleChildScrollView(
                  child: FeedbackMotionGallery(key: gallery, zh: true),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      gallery.currentState!.startAttention();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 130));
      gallery.currentState!.startInvalid();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
      expect(find.byType(PircInvalidShake), findsNWidgets(3));
      expect(find.byType(PircAttentionFlash), findsNWidgets(3));
      expect(tester.takeException(), isNull);
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/feedback_motion_zh_375_$mode.png'),
      );
      await tester.pumpWidget(const SizedBox());
    });
  }
}
