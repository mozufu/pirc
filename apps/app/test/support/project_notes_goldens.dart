import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/preferences.dart';

import 'fonts.dart';
import 'harness.dart';
import 'project_notes_fixtures.dart';

/// A ledger shared with others, after a restore: one image a language.
void projectNotesSharedGolden(
  String language,
  double width,
  ThemeMode mode, {
  String? textFont,
}) {
  final chinese = language.startsWith('zh');
  final name = 'project_notes_shared${chinese ? '_zh' : ''}';
  appTest('$name ${width.toInt()} ${mode.name}', (tester) async {
    await tester.runAsync(
      () => textFont == null
          ? loadGoldenFonts()
          : loadGoldenFonts(textFont: textFont),
    );
    final container = await pumpApp(
      tester,
      gateway: ProjectNotesFixture(
        state: 'rolled_back',
        shared: true,
      ).install(),
      saved: Saved(
        prefs: {
          PrefKeys.gatewayUrl: 'https://gateway.test/',
          if (chinese) PrefKeys.language: language,
        },
      ),
      width: width,
      height: 900,
      location: projectLocation,
      reduceMotion: true,
    );
    container.read(themeModeProvider.notifier).select(mode);
    await tester.pumpAndSettle();
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/${name}_${width.toInt()}_${mode.name}.png'),
    );
  }, tags: ['golden']);
}

/// A phone and a wide window.
const _sizes = [(375.0, 900.0), (1300.0, 900.0)];

/// The notes of a repository in [language] and light/dark: their row on the
/// memory page, the page, after a restore from backup, and the confirmation.
void projectNotesGoldens(String language, {String? textFont}) {
  final chinese = language.startsWith('zh');
  for (final state in ['entry', 'notes', 'restored', 'confirm']) {
    final name = 'project_notes_$state${chinese ? '_zh' : ''}';
    for (final (width, height) in _sizes) {
      for (final mode in [ThemeMode.light, ThemeMode.dark]) {
        appTest('$name ${width.toInt()} ${mode.name}', (tester) async {
          await tester.runAsync(
            () => textFont == null
                ? loadGoldenFonts()
                : loadGoldenFonts(textFont: textFont),
          );
          final restored = state == 'restored' || state == 'confirm';
          final container = await pumpApp(
            tester,
            gateway: ProjectNotesFixture(
              state: restored ? 'rolled_back' : 'active',
            ).install(),
            saved: Saved(
              prefs: {
                PrefKeys.gatewayUrl: 'https://gateway.test/',
                if (chinese) PrefKeys.language: language,
              },
            ),
            width: width,
            height: height,
            location: state == 'entry' ? '/settings/memory' : projectLocation,
            reduceMotion: true,
          );
          container.read(themeModeProvider.notifier).select(mode);
          await tester.pumpAndSettle();
          if (state == 'confirm') {
            await tester.tap(
              find.byKey(const ValueKey('project-notes-from-gateway')),
            );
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
