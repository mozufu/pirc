@Tags(['golden'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/preferences.dart';

import 'support/fonts.dart';
import 'support/harness.dart';
import 'support/work_fixtures.dart';

/// Settings → General with the reply language menu open, beside the app's
/// own language. The CJK font covers both languages.
void main() {
  for (final language in ['en', 'zh-TW']) {
    for (final width in goldenWidths) {
      for (final mode in [ThemeMode.light, ThemeMode.dark]) {
        final name =
            'settings_reply_language_${language.split('-').first}_'
            '${width.toInt()}_${mode.name}';
        appTest(name, (tester) async {
          await tester.runAsync(() => loadGoldenFonts(textFont: cjkGoldenFont));
          final gateway = FakeGateway(
            capabilities: capabilitiesJson(replyLanguage: true),
          );
          gateway.json['GET /api/agent-preferences'] = (_) => {
            'replyLanguage': 'zh-Hant',
            'appLanguage': 'zh-Hant',
          };
          final container = await pumpApp(
            tester,
            gateway: gateway,
            saved: Saved(
              prefs: {
                PrefKeys.gatewayUrl: 'https://gateway.test/',
                PrefKeys.language: language,
              },
            ),
            width: width,
            height: goldenHeight(width),
            location: '/settings/general',
            overrides: [clockProvider.overrideWithValue(() => fixedNow)],
            reduceMotion: true,
          );
          container.read(themeModeProvider.notifier).select(mode);
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('reply-language')));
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
