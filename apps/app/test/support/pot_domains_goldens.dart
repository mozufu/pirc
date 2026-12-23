import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/connection.dart';
import 'package:pirc_app/src/connection/hints.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/preferences.dart';

import 'fonts.dart';
import 'harness.dart';
import 'pot_domains_fixtures.dart';
import 'work_fixtures.dart';

/// A phone and a wide window, each tall enough for the whole page.
const _sizes = [(375.0, 1400.0), (1300.0, 1100.0)];

/// The domains commands may reach and their entry on the pots page, in
/// [language] and light/dark: the built-in list folded and open, a refused
/// entry beside the machines that are behind, and offline.
void potDomainsGoldens(String language, {String? textFont}) {
  final chinese = language.startsWith('zh');
  for (final state in ['entry', 'folded', 'open', 'refused', 'offline']) {
    final name = 'pot_domains_$state${chinese ? '_zh' : ''}';
    for (final (width, height) in _sizes) {
      for (final mode in [ThemeMode.light, ThemeMode.dark]) {
        appTest('$name ${width.toInt()} ${mode.name}', (tester) async {
          await tester.runAsync(
            () => textFont == null
                ? loadGoldenFonts()
                : loadGoldenFonts(textFont: textFont),
          );
          final fixture = PotDomainsFixture();
          if (state == 'refused') {
            fixture.nodes = [
              {'id': 'laptop', 'reason': 'offline'},
              {'id': 'build-box', 'reason': 'outdated'},
            ];
          }
          final container = await pumpApp(
            tester,
            gateway: fixture.install(),
            saved: Saved(
              prefs: {
                PrefKeys.gatewayUrl: 'https://gateway.test/',
                if (chinese) PrefKeys.language: language,
              },
            ),
            width: width,
            height: height,
            location: state == 'entry'
                ? '/settings/pots'
                : '/settings/pots/domains',
            overrides: [
              clockProvider.overrideWithValue(() => fixedNow),
              if (state == 'offline')
                appConnectionStateProvider.overrideWith(
                  (ref) => AppConnectionState.offline,
                ),
            ],
            reduceMotion: true,
          );
          container.read(themeModeProvider.notifier).select(mode);
          await tester.pumpAndSettle();
          if (state == 'open') {
            await tester.tap(
              find.byKey(const ValueKey('pot-domains-built-in')),
            );
            await tester.pumpAndSettle();
          } else if (state == 'refused') {
            await tester.enterText(
              find.byKey(const ValueKey('pot-domains-field')),
              'https://files.example.com/downloads',
            );
            await tester.tap(find.byKey(const ValueKey('pot-domains-add')));
            await tester.pumpAndSettle();
          }
          await expectLater(
            find.byType(MaterialApp),
            matchesGoldenFile(
              'goldens/${name}_${width.toInt()}_${mode.name}.png',
            ),
          );
        }, tags: ['golden']);
      }
    }
  }
}
