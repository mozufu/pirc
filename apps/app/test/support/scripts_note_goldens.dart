import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/storage.dart';

import 'fonts.dart';
import 'harness.dart';
import 'scripts_note_fixture.dart';

/// The note above a reply whose HTML holds a script, at every golden width
/// in both themes. [language] is the app's; [font] its golden face.
void scriptsNoteGoldens({required String language, String? font}) {
  final suffix = language == 'en' ? '' : '_zh';
  for (final width in goldenWidths) {
    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      final name = 'scripts_note${suffix}_${width.toInt()}_${mode.name}';
      appTest(name, (tester) async {
        await tester.runAsync(
          () => font == null
              ? loadGoldenFonts()
              : loadGoldenFonts(textFont: font),
        );
        await pumpApp(
          tester,
          gateway: replyGateway(scriptReply),
          width: width,
          height: goldenHeight(width),
          location: '/work?open=s2',
          saved: Saved(
            prefs: {
              PrefKeys.gatewayUrl: 'https://gateway.test/',
              PrefKeys.appearance: mode.name,
              PrefKeys.language: language,
              PrefKeys.idleMotion: false,
            },
          ),
        );
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/$name.png'),
        );
      });
    }
  }
}
