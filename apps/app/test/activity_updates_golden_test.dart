import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_app/src/format.dart';

import 'support/activity_fixtures.dart';
import 'support/fonts.dart';
import 'support/harness.dart';
import 'support/work_fixtures.dart';

/// The Activity list with the entries about updates of pirc, among two rows
/// of pots and no notices, in both languages.
void main() {
  for (final language in ['en', 'zh']) {
    for (final width in goldenWidths) {
      for (final mode in [ThemeMode.light, ThemeMode.dark]) {
        final name = 'activity_updates_$language';
        testWidgets('$name ${width.toInt()} ${mode.name}', (tester) async {
          await tester.runAsync(() => loadGoldenFonts(textFont: cjkGoldenFont));
          if (language == 'zh') {
            const zh = Locale('zh', 'TW');
            tester.platformDispatcher.localesTestValue = const [zh];
            tester.platformDispatcher.localeTestValue = zh;
            addTearDown(tester.platformDispatcher.clearLocalesTestValue);
            addTearDown(tester.platformDispatcher.clearLocaleTestValue);
          }
          final fixture = ActivityFixture()..withUpdates();
          fixture.notifications = [];
          fixture.activity = [
            for (final row in fixture.activity)
              if (const {'u2', 'u1', 'e1', 'e10'}.contains(row['id'])) row,
          ];
          final container = await pumpApp(
            tester,
            gateway: fixture.install(),
            width: width,
            height: goldenHeight(width),
            location: '/activity',
            reduceMotion: true,
            overrides: [clockProvider.overrideWithValue(() => fixedNow)],
          );
          container.read(themeModeProvider.notifier).select(mode);
          await tester.pumpAndSettle();
          await expectLater(
            find.byType(MaterialApp),
            matchesGoldenFile(
              'goldens/${name}_${width.toInt()}_${mode.name}.png',
            ),
          );
          await disposeApp(tester);
        }, tags: ['golden']);
      }
    }
  }
}
