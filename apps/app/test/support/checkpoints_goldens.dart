import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/storage.dart';

import 'checkpoints_fixtures.dart';
import 'fonts.dart';
import 'harness.dart';

/// Golden images of the Checkpoints panel: a run with steps which can and
/// cannot be undone, its preview, and a prepared copy with an unresolved file.
/// A test file loads one default font, so a file holds one language.
void runCheckpointsGoldens({required bool chinese}) {
  final language = chinese ? 'zh' : 'en';
  final locale = chinese ? 'zh-TW' : 'en';
  // English and Chinese between them hold both themes at both widths.
  final sizes = chinese
      ? [(375.0, ThemeMode.dark), (1300.0, ThemeMode.light)]
      : [(375.0, ThemeMode.light), (1300.0, ThemeMode.dark)];
  for (final (width, mode) in sizes) {
    for (final scene in ['run', 'preview', 'copy']) {
      final name =
          'checkpoints_${scene}_${language}_${width.toInt()}_${mode.name}';
      appTest(name.replaceAll('_', ' '), (tester) async {
        await tester.runAsync(
          () => chinese
              ? loadGoldenFonts(textFont: cjkGoldenFont)
              : loadGoldenFonts(),
        );
        tester.platformDispatcher.platformBrightnessTestValue =
            mode == ThemeMode.dark ? Brightness.dark : Brightness.light;
        addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
        await openCheckpoints(
          tester,
          width: width,
          height: goldenHeight(width),
          saved: Saved(
            prefs: {
              PrefKeys.gatewayUrl: 'https://gateway.test/',
              PrefKeys.language: locale,
            },
          ),
          operations: shellAndTwoEdits,
          jobs: scene == 'copy' ? [preparedCopy('job1')] : const [],
          answer: (request) => reply(200, {
            'version': 1,
            'revision': 'r1',
            'copiedBytes': 1234,
            'exclusions': {'run.log': 'git_ignored_or_unlisted'},
          }),
        );
        if (scene == 'preview') {
          await tester.tap(find.byType(OutlinedButton).last);
          await tester.pumpAndSettle();
          await tester.drag(
            find.byType(CheckboxListTile).first,
            const Offset(0, -600),
          );
          await tester.pumpAndSettle();
        }
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/$name.png'),
        );
        await disposeApp(tester);
      });
    }
  }
}
