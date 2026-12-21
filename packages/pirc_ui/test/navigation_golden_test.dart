@Tags(['golden'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/fonts.dart';
import 'support/navigation_gallery.dart';

const _widths = [375.0, 700.0, 1000.0, 1300.0];

void main() {
  setUpAll(loadGoldenFonts);

  for (final width in _widths) {
    for (final brightness in Brightness.values) {
      final mode = brightness.name;
      testWidgets('navigation tabs and badges at ${width.toInt()} px, $mode', (
        tester,
      ) async {
        final height = width < 600 ? 812.0 : 700.0;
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
              child: PircMotionScope(
                preference: PircMotionPreference.full,
                child: NavigationGallery(width: width),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(find.byType(AdaptiveScaffold), findsOneWidget);
        expect(tester.takeException(), isNull);
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile(
            'goldens/navigation_controls_${width.toInt()}_$mode.png',
          ),
        );
        await tester.pumpWidget(const SizedBox());
      });
    }
  }
}
