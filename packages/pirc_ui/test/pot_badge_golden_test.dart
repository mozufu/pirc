@Tags(['golden'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/fonts.dart';

void main() {
  setUpAll(loadGoldenFonts);

  // Every badge at the sizes of a list row, a header and a profile. Only a
  // reply has dots.
  for (final brightness in Brightness.values) {
    testWidgets('pot badges, ${brightness.name}', (tester) async {
      tester.view.devicePixelRatio = 3;
      tester.view.physicalSize = const Size(375 * 3, 480 * 3);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: PircTheme.of(brightness),
          home: Builder(
            builder: (context) => Scaffold(
              body: Column(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  for (final badge in PotBadge.values)
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: [
                        SizedBox(width: 72, child: Text(badge.name)),
                        for (final diameter in [28.0, 36.0, 48.0])
                          PircPotAvatar(
                            name: 'Tester',
                            statusLabel: badge.name,
                            color: PircPot.paletteDefault.first,
                            diameter: diameter,
                            surface: badge == PotBadge.lead
                                ? PotSurface.group
                                : PotSurface.list,
                            mode: PotMode.solid,
                            presentation: PotPresentation(
                              badge: badge,
                              animate: false,
                            ),
                            background: Theme.of(
                              context,
                            ).scaffoldBackgroundColor,
                          ),
                      ],
                    ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/pot_badges_${brightness.name}.png'),
      );
    });
  }
}
