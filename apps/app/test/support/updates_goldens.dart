import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/settings/settings_widgets.dart' show appVersion;

import 'chat_fixtures.dart';
import 'fonts.dart';
import 'harness.dart';
import 'updates_fixture.dart';

FakeGateway _withUpdates(FakeGateway gateway, {String? gatewayVersion}) {
  gateway.json['GET /api/updates'] = (_) => updatesJson(
    gatewayVersion: gatewayVersion ?? appVersion,
    advisories: [
      advisoryJson('PIRC-1', components: ['gateway', 'node']),
    ],
  );
  return gateway;
}

/// plans/updates.md step 2: the About page, the banner on the Chat tab and
/// the 426 page, at the four golden widths, in [language]. [textFont] is
/// the default family ([loadGoldenFonts]).
void updatesGoldens(String language, {String? textFont}) {
  final screens = <String, (String?, FakeGateway Function())>{
    'updates_about': ('/settings/about', () => _withUpdates(FakeGateway())),
    'updates_banner': ('/chat', () => _withUpdates(ChatFixture().install())),
    'updates_upgrade': (
      null,
      () =>
          // A newer Gateway on a listed stable release, so the page names it
          // and links its release whatever version the app itself is.
          _withUpdates(FakeGateway(), gatewayVersion: '0.12.2')
            ..capabilities = capabilitiesJson(apiVersion: 3),
    ),
  };
  for (final MapEntry(key: name, value: (location, gateway))
      in screens.entries) {
    for (final width in goldenWidths) {
      appTest('$name ${width.toInt()} $language', (tester) async {
        await tester.runAsync(
          () => textFont == null
              ? loadGoldenFonts()
              : loadGoldenFonts(textFont: textFont),
        );
        await pumpApp(
          tester,
          gateway: gateway(),
          saved: Saved(
            prefs: {
              PrefKeys.gatewayUrl: 'https://gateway.test/',
              PrefKeys.language: language,
            },
          ),
          width: width,
          height: goldenHeight(width),
          location: location,
          overrides: [clockProvider.overrideWithValue(() => updatesNow)],
          reduceMotion: true,
        );
        await tester.pumpAndSettle();
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/${name}_${width.toInt()}_$language.png'),
        );
      });
    }
  }
}
