@Tags(['golden'])
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/platform/web_page.dart';
import 'package:pirc_render/pirc_render.dart';

import 'support/fonts.dart';
import 'support/harness.dart';
import 'support/web_content.dart';

// The placeholders of the Web build in a reply: a picture that opens in a
// tab, a long host name, a refused address and a clip.
void main() {
  late RenderHost previous;
  setUp(() {
    previous = RenderHost.fallback;
    installWebRenderHost(FakeWebPage());
  });
  tearDown(() => RenderHost.fallback = previous);

  Future<void> shot(
    WidgetTester tester, {
    required String name,
    required double width,
    required ThemeMode mode,
    bool focus = false,
  }) async {
    await tester.runAsync(loadGoldenFonts);
    await pumpApp(
      tester,
      gateway: webContentGateway(),
      width: width,
      height: goldenHeight(width),
      location: '/work?open=s2',
      web: true,
      saved: Saved(
        prefs: {
          PrefKeys.gatewayUrl: 'https://gateway.test/',
          PrefKeys.appearance: mode.name,
          PrefKeys.idleMotion: false,
        },
      ),
    );
    await showWholeReply(tester);
    if (focus) {
      // Keyboard focus on the first placeholder: a key puts the app in its
      // keyboard highlight mode, then the placeholder takes the focus.
      await tester.sendKeyEvent(LogicalKeyboardKey.shiftLeft);
      Focus.of(tester.element(find.text('Coverage chart'))).requestFocus();
      await tester.pumpAndSettle();
    }
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/$name.png'),
    );
  }

  for (final width in goldenWidths) {
    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      final name = 'web_content_${width.toInt()}_${mode.name}';
      appTest(name, (tester) async {
        await shot(tester, name: name, width: width, mode: mode);
      });
    }
  }
  appTest('web_content_focus_1000_light', (tester) async {
    await shot(
      tester,
      name: 'web_content_focus_1000_light',
      width: 1000,
      mode: ThemeMode.light,
      focus: true,
    );
  });
}
