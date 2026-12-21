import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_app/src/work/work_data.dart';
import 'package:pirc_app/src/work/work_list_screen.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'fonts.dart';
import 'harness.dart';
import 'work_fixtures.dart';

Finder _rowFor(String title) => find.byWidgetPredicate(
  (widget) => widget is WorkRow && widget.item.title == title,
);

Color _rowBackground(WidgetTester tester, String title) {
  final flash = find.descendant(
    of: _rowFor(title),
    matching: find.byType(PircAttentionFlash),
  );
  final background = find.descendant(
    of: flash,
    matching: find.byKey(PircAttentionFlash.defaultBackgroundKey),
  );
  return tester.widget<ColoredBox>(background).color;
}

void runWorkAttentionGoldens({required bool chinese}) {
  for (final width in goldenWidths) {
    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      final name =
          'work_attention${chinese ? '_zh' : ''}_${width.toInt()}_${mode.name}';
      appTest(name, (tester) async {
        await tester.runAsync(
          () => loadGoldenFonts(
            textFont: chinese
                ? cjkGoldenFont
                : '/System/Library/Fonts/SFNS.ttf',
          ),
        );
        final fixture = WorkFixture();
        final gateway = fixture.install();
        final container = await pumpApp(
          tester,
          gateway: gateway,
          width: width,
          height: goldenHeight(width),
          location: '/work',
          saved: Saved(
            prefs: {
              PrefKeys.gatewayUrl: 'https://gateway.test/',
              if (chinese) PrefKeys.language: 'zh-TW',
            },
          ),
          overrides: [clockProvider.overrideWithValue(() => fixedNow)],
        );
        container.read(themeModeProvider.notifier).select(mode);
        await tester.pumpAndSettle();

        final session = fixture.sessions.firstWhere(
          (item) => item['id'] == 's-fix',
        );
        session['runStatus'] = 'waiting_input';
        gateway.socket('/api/hints')!.push({'type': 'sessions_changed'});
        final updatedRow = find.byWidgetPredicate(
          (widget) =>
              widget is WorkRow &&
              widget.item is SessionItem &&
              (widget.item as SessionItem).session.id == 's-fix' &&
              widget.item.needsYou,
        );
        for (var i = 0; i < 50; i++) {
          await tester.pump();
          if (updatedRow.evaluate().isNotEmpty) break;
        }
        // Start the ticker at elapsed zero, then capture the 250 ms peak.
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));

        const title = 'Fix the login keyboard';
        expect(_rowFor(title), findsOneWidget);
        expect(
          _rowBackground(tester, title).toARGB32(),
          PircTheme.colors(
            mode == ThemeMode.dark ? Brightness.dark : Brightness.light,
          )['accent.soft']!.toARGB32(),
        );
        expect(
          _rowBackground(tester, 'Check the nightly test').a,
          0,
          reason: 'history row stays at rest',
        );
        expect(tester.takeException(), isNull);
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/$name.png'),
        );
      }, tags: ['golden']);
    }
  }
}
