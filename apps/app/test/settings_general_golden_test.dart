@Tags(['golden'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/platform/refresh_rate.dart';
import 'package:pirc_app/src/preferences.dart';

import 'support/fonts.dart';
import 'support/harness.dart';
import 'support/work_fixtures.dart';

/// Settings → General in English contains the native language name 繁體中文,
/// so this file uses the CJK golden font. Fonts are per test file; keeping
/// this screen separate leaves the other screen goldens on San Francisco.
void main() {
  for (final width in goldenWidths) {
    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      appTest('settings_general ${width.toInt()} ${mode.name}', (tester) async {
        await tester.runAsync(() => loadGoldenFonts(textFont: cjkGoldenFont));
        final gateway = FakeGateway(
          capabilities: capabilitiesJson(replyLanguage: true),
        );
        gateway.json['GET /api/agent-preferences'] = (_) => {
          'replyLanguage': 'app',
          'appLanguage': 'en',
        };
        final container = await pumpApp(
          tester,
          gateway: gateway,
          saved: Saved(),
          width: width,
          height: goldenHeight(width),
          location: '/settings/general',
          overrides: [clockProvider.overrideWithValue(() => fixedNow)],
          reduceMotion: true,
        );
        container.read(themeModeProvider.notifier).select(mode);
        await tester.pumpAndSettle();
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile(
            'goldens/settings_general_${width.toInt()}_${mode.name}.png',
          ),
        );
        // The interaction group is below the fold on both layouts.
        if (width == 375 || width == 1300) {
          await tester.scrollUntilVisible(
            find.byKey(const Key('haptics')),
            300,
          );
          await tester.pumpAndSettle();
          await expectLater(
            find.byType(MaterialApp),
            matchesGoldenFile(
              'goldens/settings_general_end_${width.toInt()}_${mode.name}.png',
            ),
          );
        }
      });
    }
  }

  // Every group of the page, with what only Android has.
  for (final (language, mode) in [
    ('en', ThemeMode.light),
    ('en', ThemeMode.dark),
    ('zh-TW', ThemeMode.light),
  ]) {
    appTest('settings_general_whole $language ${mode.name}', (tester) async {
      await tester.runAsync(() => loadGoldenFonts(textFont: cjkGoldenFont));
      final container = await pumpApp(
        tester,
        gateway: FakeGateway(),
        width: 375,
        height: 2760,
        location: '/settings/general',
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
        refreshRate: FakeRefreshRatePlatform(),
        reduceMotion: true,
      );
      container.read(themeModeProvider.notifier).select(mode);
      container.read(languageProvider.notifier).select(language);
      await tester.pumpAndSettle();
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile(
          'goldens/settings_general_whole_${language}_${mode.name}.png',
        ),
      );
    });
  }
}
