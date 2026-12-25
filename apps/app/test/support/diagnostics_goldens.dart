import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/platform/files.dart';

import 'fonts.dart';
import 'harness.dart';
import 'updates_fixture.dart';

/// Golden images of Settings → About and updates, scrolled to Diagnostics. A
/// test file loads one default font, so a file holds one language.
enum DiagnosticsPageState { ready, empty, failed, confirm }

void diagnosticsGolden(
  String name, {
  required double width,
  bool dark = false,
  String language = 'en',
  double textScale = 1,
  DiagnosticsPageState state = DiagnosticsPageState.ready,
}) {
  appTest(name.replaceAll('_', ' '), (tester) async {
    await tester.runAsync(
      () => language == 'en'
          ? loadGoldenFonts()
          : loadGoldenFonts(textFont: cjkGoldenFont),
    );
    tester.platformDispatcher.platformBrightnessTestValue = dark
        ? Brightness.dark
        : Brightness.light;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final gateway = FakeGateway();
    gateway.json['GET /api/updates'] = (_) => updatesJson();
    await pumpApp(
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
      location: '/settings/about',
      files: FakeFilesPlatform()
        ..saves.add(const FilesFailure(FilesError.files)),
      overrides: [clockProvider.overrideWithValue(() => updatesNow)],
      reduceMotion: true,
    );
    // The licences row ends the page, right under this group.
    await tester.scrollUntilVisible(
      find.text(language == 'en' ? 'Licences' : '授權'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pumpAndSettle();
    Future<void> tap(String key) async {
      await tester.ensureVisible(find.byKey(Key(key)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(Key(key)));
      await tester.pumpAndSettle();
    }

    switch (state) {
      case DiagnosticsPageState.ready:
        break;
      case DiagnosticsPageState.empty:
        await tap('diagnostics-clear');
        await tap('diagnostics-clear-confirm');
      case DiagnosticsPageState.failed:
        await tap('diagnostics-export');
      case DiagnosticsPageState.confirm:
        await tap('diagnostics-clear');
    }
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/$name.png'),
    );
    await disposeApp(tester);
  });
}
