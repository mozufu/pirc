@Tags(['golden'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_app/src/router.dart';

import 'support/activity_fixtures.dart';
import 'support/fonts.dart';
import 'support/harness.dart';
import 'support/trash.dart';
import 'support/work_fixtures.dart';

/// The trash (P86): its list, the confirmation with the choice for a folder,
/// an empty one, and what Activity says.
void main() {
  for (final language in ['en', 'zh-TW']) {
    for (final width in goldenWidths) {
      for (final theme in [ThemeMode.light, ThemeMode.dark]) {
        final name =
            '${language == 'en' ? 'en' : 'zh'}_${width.toInt()}_${theme.name}';
        appTest('the trash $name', (tester) async {
          final fixture = ActivityFixture()..withDeletions();
          fixture.notifications = [];
          fixture.activity = [
            for (final row in fixture.activity)
              if ('${row['id']}'.startsWith('d') || row['id'] == 'e1') row,
          ];
          final gateway = fixture.install();
          final trash = FakeTrash(gateway);
          await tester.runAsync(() => loadGoldenFonts(textFont: cjkGoldenFont));
          final container = await pumpApp(
            tester,
            gateway: gateway,
            location: '/settings/trash',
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
            matchesGoldenFile('goldens/trash_${step}_$name.png'),
          );
          await image('list');
          await tester.tap(find.byKey(const ValueKey('trash-delete-s-photos')));
          await tester.pumpAndSettle();
          await image('confirm');
          await tester.tap(find.text(language == 'en' ? 'Cancel' : '取消'));
          await tester.pumpAndSettle();
          trash.items = [];
          gateway.socket('/api/hints')!.push({'type': 'activity_changed'});
          await tester.pumpAndSettle();
          await image('empty');
          container.read(routerProvider).go('/activity');
          await tester.pumpAndSettle();
          await image('activity');
          container.read(routerProvider).go('/settings');
          await tester.pumpAndSettle();
          await image('settings');
        }, tags: 'golden');
      }
    }
  }
}
