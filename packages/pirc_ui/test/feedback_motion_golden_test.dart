@Tags(['golden'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/feedback_motion_gallery.dart';
import 'support/fonts.dart';

void main() {
  setUpAll(loadGoldenFonts);

  for (final brightness in Brightness.values) {
    final mode = brightness.name;
    testWidgets('feedback motion at phone width, $mode', (tester) async {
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
                  child: FeedbackMotionGallery(key: gallery, zh: false),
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
        matchesGoldenFile('goldens/feedback_motion_375_$mode.png'),
      );
      await tester.pumpWidget(const SizedBox());
    });
  }
}
