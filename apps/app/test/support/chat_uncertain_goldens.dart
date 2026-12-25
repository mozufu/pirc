import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_client/pirc_client.dart';

import 'chat_fixtures.dart';
import 'fonts.dart';
import 'harness.dart';
import 'work_fixtures.dart';

/// Golden images of a chat whose send answer was lost: the draft is kept under
/// "Not sure it arrived". A test file loads one default font, so a file holds
/// one language.
void chatUncertainGolden(
  String name, {
  required double width,
  bool dark = false,
  String language = 'en',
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
    final gateway = ConversationFixture().install();
    gateway.json['POST /api/threads/t-butler/messages'] = (_) =>
        throw const TransportException('connection reset by peer');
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
      location: '/chat?open=pot:p-butler',
      overrides: [clockProvider.overrideWithValue(() => fixedNow)],
      reduceMotion: true,
    );
    await tester.enterText(
      find.byKey(const ValueKey('thread-composer-field')),
      'Order the parts',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('thread-send')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('send-uncertain')), findsOneWidget);
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/$name.png'),
    );
    await disposeApp(tester);
  });
}
