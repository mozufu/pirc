@Tags(['golden'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/platform/app_icon.dart';
import 'package:pirc_app/src/preferences.dart';

import 'support/fonts.dart';
import 'support/harness.dart';

/// The "App icon" group of Settings → General, which Android and macOS show:
/// following light and dark (the choice is hidden), and the manual choice with
/// the icon previews. There is no design mock: the group is the Appearance
/// group's pattern (a shared switch row and check-mark rows) with 32 px icon
/// previews, so each image is compared with the Appearance and Interaction
/// groups beside it.
void main() {
  for (final width in [375.0, 1000.0]) {
    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      for (final follow in [true, false]) {
        final name =
            'settings_app_icon_${follow ? 'follow' : 'manual'}_${width.toInt()}_${mode.name}';
        appTest(name.replaceAll('_', ' '), (tester) async {
          await tester.runAsync(() => loadGoldenFonts());
          final container = await pumpApp(
            tester,
            gateway: FakeGateway(),
            width: width,
            height: goldenHeight(width),
            location: '/settings/general',
            appIcon: FakeAppIconPlatform(),
            reduceMotion: true,
          );
          container.read(themeModeProvider.notifier).select(mode);
          container.read(appIconFollowProvider.notifier).select(follow);
          container
              .read(appIconChoiceProvider.notifier)
              .select(AppIconVariant.light);
          await tester.pumpAndSettle();
          await tester.runAsync(() async {
            for (final variant in AppIconVariant.values) {
              await precacheImage(
                AssetImage('assets/app_icon/${variant.name}.png'),
                tester.element(find.byType(Scaffold).first),
              );
            }
          });
          // The group near the top of the page, with the Appearance group above it.
          Scrollable.ensureVisible(
            tester.element(find.text('App icon')),
            alignment: 0.12,
          );
          await tester.pumpAndSettle();
          await expectLater(
            find.byType(MaterialApp),
            matchesGoldenFile('goldens/$name.png'),
          );
        });
      }
    }
  }
}
