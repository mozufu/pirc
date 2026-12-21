import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_client/pirc_client.dart';

import 'chat_fixtures.dart';
import 'fonts.dart';
import 'harness.dart';
import 'saved_visits.dart';
import 'work_fixtures.dart';

// The two new states of the saved-data work: a start with no connection that
// shows what the last visit saved (with the time, and the approval waiting
// for the Gateway's own answer), and a message that was not sent with Retry.
enum _Scene { savedWork, savedThread, notSent }

void runSavedGoldens({bool chinese = false}) {
  for (final scene in _Scene.values) {
    for (final width in chinese ? const [375.0] : goldenWidths) {
      for (final mode in [ThemeMode.light, ThemeMode.dark]) {
        final name =
            'saved_${scene.name}${chinese ? '_zh' : ''}_${width.toInt()}_${mode.name}';
        appTest(name, (tester) async {
          await tester.runAsync(
            () => chinese
                ? loadGoldenFonts(textFont: cjkGoldenFont)
                : loadGoldenFonts(),
          );
          Completer<void>? held;
          switch (scene) {
            case _Scene.savedWork:
              final last = await firstVisit(
                tester,
                WorkFixture().install(),
                '/work',
              );
              final container = await nextVisit(
                tester,
                last,
                unreachableGateway(),
                '/work',
                width: width,
                height: goldenHeight(width),
              );
              container.read(themeModeProvider.notifier).select(mode);
              if (chinese) {
                container.read(languageProvider.notifier).select('zh-TW');
              }
            case _Scene.savedThread:
              final fixture = ConversationFixture();
              final last = await firstVisit(
                tester,
                fixture.install(),
                '/chat?open=pot:p-butler',
              );
              // Connected, with the conversation's messages still on their way.
              final gateway = HeldRead(
                '/api/threads/t-butler/messages',
                held = Completer<void>(),
              );
              fixture.install(gateway);
              final container = await nextVisit(
                tester,
                last,
                gateway,
                '/chat?open=pot:p-butler',
                width: width,
                height: goldenHeight(width),
              );
              container.read(themeModeProvider.notifier).select(mode);
              if (chinese) {
                container.read(languageProvider.notifier).select('zh-TW');
              }
            case _Scene.notSent:
              final gateway = ConversationFixture().install();
              final network = FakeNetworkHint();
              final container = await pumpApp(
                tester,
                gateway: gateway,
                width: width,
                height: goldenHeight(width),
                location: '/chat?open=pot:p-butler',
                network: network,
                overrides: [clockProvider.overrideWithValue(() => fixedNow)],
                reduceMotion: true,
              );
              container.read(themeModeProvider.notifier).select(mode);
              if (chinese) {
                container.read(languageProvider.notifier).select('zh-TW');
              }
              await tester.pumpAndSettle();
              await tester.enterText(
                find.byKey(const ValueKey('thread-composer-field')),
                chinese ? '可以幫我看一下夜間測試嗎？' : 'Can you look at the nightly test?',
              );
              await tester.pump();
              network.set(false);
              gateway.sendError = const TransportException('down');
              await tester.pump();
              await tester.tap(find.byKey(const ValueKey('thread-send')));
          }
          await tester.pump(const Duration(milliseconds: 300));
          await tester.pumpAndSettle();
          await expectLater(
            find.byType(MaterialApp),
            matchesGoldenFile('goldens/$name.png'),
          );
          if (held != null) {
            held.complete();
            await tester.pumpAndSettle();
          }
        });
      }
    }
  }
}
