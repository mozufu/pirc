@Tags(['golden'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/preferences.dart';

import 'support/fonts.dart';
import 'support/harness.dart';
import 'support/work_fixtures.dart';

void main() {
  for (final width in goldenWidths) {
    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      testWidgets('Work list zh $width ${mode.name}', (tester) async {
        await tester.runAsync(() => loadGoldenFonts(textFont: cjkGoldenFont));
        final gateway = WorkFixture().install();
        final container = await pumpApp(
          tester,
          gateway: gateway,
          width: width,
          height: 900,
          location: '/work',
          saved: Saved(
            prefs: {
              PrefKeys.gatewayUrl: 'https://gateway.test/',
              PrefKeys.language: 'zh-TW',
            },
          ),
          overrides: [clockProvider.overrideWithValue(() => fixedNow)],
        );
        container.read(themeModeProvider.notifier).select(mode);
        await tester.pumpAndSettle();
        expect(find.byTooltip('待你'), findsNWidgets(2));
        expect(find.byIcon(LucideIcons.circleAlert), findsNWidgets(2));
        expect(find.text('待你'), findsNothing);
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile(
            'goldens/work_list_zh_${width.toInt()}_${mode.name}.png',
          ),
        );
      }, tags: ['golden']);
    }
  }
}
