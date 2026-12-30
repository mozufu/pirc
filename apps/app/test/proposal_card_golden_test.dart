@Tags(['golden'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/preferences.dart';

import 'support/fonts.dart';
import 'support/harness.dart';
import 'support/proposal_cards.dart';
import 'support/work_fixtures.dart';

/// The cards of a memory, calendar and schedule proposal, in both languages.
void main() {
  for (final kind in proposalCards.keys) {
    for (final language in ['en', 'zh-TW']) {
      for (final width in [375.0, 1300.0]) {
        for (final mode in [ThemeMode.light, ThemeMode.dark]) {
          final name =
              'proposal_${kind}_${language.split('-').first}_'
              '${width.toInt()}_${mode.name}';
          appTest(name, (tester) async {
            // The CJK font covers both languages.
            await tester.runAsync(
              () => loadGoldenFonts(textFont: cjkGoldenFont),
            );
            final served = proposalSession(kind);
            final container = await pumpApp(
              tester,
              gateway: served.gateway,
              saved: Saved(
                prefs: {
                  PrefKeys.gatewayUrl: 'https://gateway.test/',
                  PrefKeys.language: language,
                },
              ),
              width: width,
              height: goldenHeight(width),
              location: '/work?open=${served.id}',
              overrides: [clockProvider.overrideWithValue(() => fixedNow)],
              reduceMotion: true,
            );
            container.read(themeModeProvider.notifier).select(mode);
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
}
