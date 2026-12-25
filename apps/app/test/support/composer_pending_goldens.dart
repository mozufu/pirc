import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/composer/composer_drafts.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/router.dart';
import 'package:pirc_app/src/work/composer/attachments.dart';
import 'package:pirc_app/src/work/composer/composer_controller.dart';

import 'fonts.dart';
import 'harness.dart';
import 'session_fixture.dart';
import 'work_fixtures.dart';

/// Golden images of a Work composer with messages that may not have arrived:
/// one still unknown, and one proven not sent while a new draft is typed. A
/// test file loads one default font, so a file holds one language.
void composerPendingGolden(
  String name, {
  required double width,
  bool dark = false,
  String language = 'en',
  bool draft = true,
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
    final session = FixtureSession('joined-mid-stream.json')..lease = null;
    session.snapshot['queue'] = {
      'steering': <String>[],
      'followUp': <String>[],
    };
    final gateway = WorkFixture().install(session.install());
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
      location: '/work',
      overrides: [clockProvider.overrideWithValue(() => fixedNow)],
      reduceMotion: true,
    );
    container.read(composerDraftsProvider).setExtra('s2', 'uncertainSends', [
      UncertainSend(
        'c1',
        'Run the release checks again and send me the list of what failed.',
        attachments: [
          PendingAttachment(
            id: 'a1',
            name: 'release-notes.png',
            mimeType: 'image/png',
            bytes: Uint8List.fromList([1, 2, 3]),
          ),
        ],
      ),
      const UncertainSend('c2', 'Then update the changelog.', notSent: true),
    ]);
    container.read(routerProvider).go('/work?open=s2');
    await tester.pumpAndSettle();
    if (draft) {
      await tester.enterText(
        find.byKey(const ValueKey('composer-field')),
        'A new draft',
      );
      await tester.pumpAndSettle();
    }
    expect(find.byKey(const ValueKey('composer-pending')), findsOneWidget);
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/$name.png'),
    );
    await disposeApp(tester);
  });
}
