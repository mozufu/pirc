@Tags(['golden'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/platform/web_page.dart';
import 'package:pirc_render/pirc_render.dart';

import 'support/fonts.dart';
import 'support/harness.dart';
import 'support/web_content.dart';

// Keep the CJK face in a separate test isolate from the Latin goldens.
void main() {
  late RenderHost previous;
  setUp(() {
    previous = RenderHost.fallback;
    installWebRenderHost(FakeWebPage());
  });
  tearDown(() => RenderHost.fallback = previous);

  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    final name = 'web_content_zh_375_${mode.name}';
    appTest(name, (tester) async {
      await tester.runAsync(() => loadGoldenFonts(textFont: cjkGoldenFont));
      await pumpApp(
        tester,
        gateway: webContentGateway(),
        width: 375,
        height: goldenHeight(375),
        location: '/work?open=s2',
        web: true,
        saved: Saved(
          prefs: {
            PrefKeys.gatewayUrl: 'https://gateway.test/',
            PrefKeys.appearance: mode.name,
            PrefKeys.language: 'zh-TW',
            PrefKeys.idleMotion: false,
          },
        ),
      );
      await showWholeReply(tester);
      expect(find.text('點一下以在新分頁開啟'), findsWidgets);
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/$name.png'),
      );
    });
  }
}
