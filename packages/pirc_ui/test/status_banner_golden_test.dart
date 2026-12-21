@Tags(['golden'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/status_banner_gallery.dart';
import 'support/fonts.dart';

const _widths = [375.0, 700.0, 1000.0, 1300.0];

void main() {
  setUpAll(loadGoldenFonts);

  for (final width in _widths) {
    for (final brightness in Brightness.values) {
      final mode = brightness.name;
      testWidgets('status banner at ${width.toInt()} px, $mode', (
        tester,
      ) async {
        final height = width < 600 ? 900.0 : 700.0;
        tester.view.devicePixelRatio = 2;
        tester.view.physicalSize = Size(width, height) * 2;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          MediaQuery(
            data: MediaQueryData(
              size: Size(width, height),
              devicePixelRatio: 2,
            ),
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: PircTheme.of(brightness),
              home: const PircMotionScope(
                preference: PircMotionPreference.reduced,
                child: Scaffold(body: StatusBannerGallery(zh: false)),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        expect(find.byType(PircStatusBanner), findsNWidgets(4));
        expect(tester.takeException(), isNull);
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/status_banner_${width.toInt()}_$mode.png'),
        );
        await tester.pumpWidget(const SizedBox());
      });
    }
  }
}
