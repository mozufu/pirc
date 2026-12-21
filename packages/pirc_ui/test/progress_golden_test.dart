@Tags(['golden'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/fonts.dart';

void main() {
  setUpAll(loadGoldenFonts);

  for (final brightness in Brightness.values) {
    final mode = brightness.name;
    testWidgets(
      'shared progress draws the motion arc and static circle, $mode',
      (tester) async {
        tester.view.devicePixelRatio = 2;
        tester.view.physicalSize = const Size(200 * 2, 96 * 2);
        addTearDown(tester.view.reset);
        final colors = PircTheme.colors(brightness);

        Widget row(PircMotionPreference preference) => PircMotionScope(
          preference: preference,
          child: Row(
            spacing: 16,
            children: [
              for (final size in PircProgressSize.values)
                PircProgress(
                  key: ValueKey('${preference.name}-${size.name}'),
                  size: size,
                ),
            ],
          ),
        );

        await tester.pumpWidget(
          MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: PircTheme.of(brightness),
            home: Scaffold(
              body: RepaintBoundary(
                key: const ValueKey('progress-golden'),
                child: ColoredBox(
                  color: colors['surface.page']!,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 16,
                      children: [
                        row(PircMotionPreference.full),
                        row(PircMotionPreference.reduced),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump(PircMotion.ringLap ~/ 4);
        PircProgressPainter painter(String key) =>
            tester
                    .widget<CustomPaint>(
                      find.descendant(
                        of: find.byKey(ValueKey(key)),
                        matching: find.byType(CustomPaint),
                      ),
                    )
                    .painter!
                as PircProgressPainter;
        expect(painter('full-inline').turn, closeTo(0.25, 0.01));
        expect(painter('full-inline').fullCircle, isFalse);
        expect(painter('reduced-inline').turn, 0);
        expect(painter('reduced-inline').fullCircle, isTrue);

        await expectLater(
          find.byKey(const ValueKey('progress-golden')),
          matchesGoldenFile('goldens/progress_motion_$mode.png'),
        );
        await tester.pumpWidget(const SizedBox());
      },
    );
  }
}
