@Tags(['golden'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/fonts.dart';
import 'support/result_indicator_gallery.dart';

const _widths = [375.0, 700.0, 1000.0, 1300.0];

// Keep the CJK face in a separate test isolate from the Latin goldens.
void main() {
  for (final width in _widths) {
    for (final brightness in Brightness.values) {
      final mode = brightness.name;
      testWidgets('result indicator zh-TW at ${width.toInt()} px, $mode', (
        tester,
      ) async {
        await tester.runAsync(() => loadGoldenFonts(textFont: cjkGoldenFont));
        final height = width < 600 ? 960.0 : 700.0;
        tester.view.devicePixelRatio = 2;
        tester.view.physicalSize = Size(width, height) * 2;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: PircTheme.of(brightness),
            home: MediaQuery(
              data: MediaQueryData(
                size: Size(width, height),
                devicePixelRatio: 2,
              ),
              child: const PircMotionScope(
                preference: PircMotionPreference.full,
                child: Scaffold(body: ResultIndicatorGallery(zh: true)),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        expect(find.byType(ResultIndicator), findsNWidgets(16));
        expect(tester.takeException(), isNull);
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile(
            'goldens/result_indicator_zh_${width.toInt()}_$mode.png',
          ),
        );
        await tester.pumpWidget(const SizedBox());
      });
    }
  }
}
