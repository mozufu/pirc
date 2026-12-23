import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/platform/web_push.dart';
import 'package:pirc_app/src/preferences.dart';

import 'fonts.dart';
import 'harness.dart';
import 'web_push_fixture.dart';

/// What the Web Push group of Settings → Notifications shows.
enum WebPushImage { on, shared, blocked }

/// The Notifications page of the Web build in the state [image], in
/// [language]. There is no design mock: the group is the page's "Push
/// notifications" pattern (a shared switch row under a group label) with the
/// page's inline notices.
void webPushGolden(
  WebPushImage image, {
  required double width,
  required ThemeMode mode,
  required String language,
}) {
  final name =
      'web_push_${image.name}_${width.toInt()}_${mode.name}'
      '${language == 'en' ? '' : '_zh'}';
  appTest(name.replaceAll('_', ' '), (tester) async {
    await tester.runAsync(
      () => language == 'en'
          ? loadGoldenFonts()
          : loadGoldenFonts(textFont: cjkGoldenFont),
    );
    final server = PushGateway();
    final browser = FakeWebPush();
    var prefs = <String, Object>{};
    switch (image) {
      case WebPushImage.on:
        server.targets.addAll([
          webTarget(
            'push-this',
            name: 'Chrome · macOS',
            timeZone: 'Asia/Taipei',
          ),
          webTarget('push-other', name: 'Safari · iPhone'),
        ]);
        server.endpoints['push-this'] = 'https://push.example.test/first';
        browser
          ..permission = WebPushPermission.granted
          ..current = held();
        prefs = subscribed().prefs;
      case WebPushImage.shared:
        prefs = {PrefKeys.sharedComputer: true};
      case WebPushImage.blocked:
        browser.permission = WebPushPermission.denied;
    }
    final container = await pumpApp(
      tester,
      gateway: server.gateway,
      web: true,
      width: width,
      height: goldenHeight(width),
      location: '/settings/notifications',
      saved: Saved(
        prefs: {
          PrefKeys.gatewayUrl: 'https://gateway.test/',
          PrefKeys.language: language,
          ...prefs,
        },
      ),
      overrides: [webPushPlatformProvider.overrideWithValue(browser)],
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
