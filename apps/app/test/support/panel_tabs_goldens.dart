import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'fonts.dart';
import 'harness.dart';
import 'session_fixture.dart';
import 'work_fixtures.dart';

/// The work panel's tab row with Checkpoints open, at the widths that give it
/// the least room, and on a phone with its More menu open; light and dark.
void panelTabsGoldens({required bool chinese}) {
  final language = chinese ? 'zh' : 'en';
  for (final width in const [375.0, 768.0, 1000.0]) {
    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      final at = '${language}_${width.toInt()}_${mode.name}';
      appTest('panel tabs $at', (tester) async {
        await tester.runAsync(
          () => chinese
              ? loadGoldenFonts(textFont: cjkGoldenFont)
              : loadGoldenFonts(),
        );
        final gateway = FixtureSession('joined-mid-stream.json').install();
        gateway.json['GET /api/sessions/s2/checkpoints'] = (_) => {
          'enabled': true,
          'captures': <Object>[],
          'jobs': <Object>[],
        };
        final container = await pumpApp(
          tester,
          gateway: gateway,
          location: '/work?open=s2&side=panel:checkpoints',
          width: width,
          height: goldenHeight(width),
          reduceMotion: true,
          overrides: [clockProvider.overrideWithValue(() => fixedNow)],
        );
        if (chinese) container.read(languageProvider.notifier).select('zh-TW');
        container.read(themeModeProvider.notifier).select(mode);
        await tester.pumpAndSettle();
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/panel_tabs_$at.png'),
        );
        if (width != 375) return;
        final tabs = find.byWidgetPredicate((w) => w is PanelTabs);
        await tester.tap(
          find.descendant(
            of: tabs,
            matching: find.text(chinese ? '檢查點' : 'Checkpoints'),
          ),
        );
        await tester.pumpAndSettle();
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/panel_tabs_more_$at.png'),
        );
      });
    }
  }
}
