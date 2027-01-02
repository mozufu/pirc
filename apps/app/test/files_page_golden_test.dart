@Tags(['golden'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_app/src/router.dart';

import 'support/chat_fixtures.dart';
import 'support/files_page.dart';
import 'support/fonts.dart';
import 'support/harness.dart';
import 'support/work_fixtures.dart';

/// Every file (P91): the list, its open menus, the space nearly used up, and
/// the banner in Chat.
void main() {
  for (final language in ['en', 'zh-TW']) {
    for (final width in goldenWidths) {
      for (final theme in [ThemeMode.light, ThemeMode.dark]) {
        final name =
            '${language == 'en' ? 'en' : 'zh'}_${width.toInt()}_${theme.name}';
        appTest('the files $name', (tester) async {
          final gateway = ConversationFixture().install(
            FakeGateway(
              capabilities: capabilitiesJson(
                chatFiles: true,
                filesPage: true,
                trash: true,
                largeFiles: 100 * 1024 * 1024,
              ),
            ),
          );
          final files = FakeFilesPage(gateway);
          files.later = [files.files.last];
          await tester.runAsync(() => loadGoldenFonts(textFont: cjkGoldenFont));
          final container = await pumpApp(
            tester,
            gateway: gateway,
            location: '/settings/files',
            width: width,
            height: goldenHeight(width),
            reduceMotion: true,
            overrides: [clockProvider.overrideWithValue(() => fixedNow)],
          );
          container.read(themeModeProvider.notifier).select(theme);
          container.read(languageProvider.notifier).select(language);
          await tester.pumpAndSettle();

          Future<void> image(String step) => expectLater(
            find.byType(MaterialApp),
            matchesGoldenFile('goldens/files_page_${step}_$name.png'),
          );
          Future<void> tap(String key) async {
            await tester.tap(find.byKey(ValueKey(key)));
            await tester.pumpAndSettle();
          }

          Future<void> dismiss() async {
            await tester.tapAt(const Offset(4, 4));
            await tester.pumpAndSettle();
          }

          await image('list');
          await tap('files-place');
          await image('place');
          await dismiss();
          await tap('files-kind');
          await image('kind');
          await dismiss();
          await tap('file-menu-f-photo');
          await image('menu');
          await tester.tap(find.text(language == 'en' ? 'Delete' : '刪除'));
          await tester.pumpAndSettle();
          await image('confirm');
          await tester.tap(find.text(language == 'en' ? 'Cancel' : '取消'));
          await tester.pumpAndSettle();
          files
            ..usedBytes = 4 * gib + gib ~/ 2
            ..trashBytes = gib;
          gateway.socket('/api/hints')!.push({'type': 'threads_changed'});
          await tester.pumpAndSettle();
          await image('nearly');
          await tap('files-space-max');
          await image('max');
          await dismiss();
          await tap('file-menu-f-photo');
          await tester.tap(
            find.text(language == 'en' ? 'Go to message' : '前往訊息'),
          );
          for (var at = 0; at < 10; at++) {
            await tester.pump(const Duration(milliseconds: 100));
          }
          await image('message');
          await tester.pump(const Duration(seconds: 3));
          container.read(routerProvider).go('/settings');
          await tester.pumpAndSettle();
          await image('settings');
          container.read(routerProvider).go('/chat');
          for (var at = 0; at < 10; at++) {
            await tester.pump(const Duration(milliseconds: 100));
          }
          await image('banner');
        }, tags: 'golden');
      }
    }
  }
}
