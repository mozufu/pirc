@Tags(['golden'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/preferences.dart';

import 'support/chat_fixtures.dart';
import 'support/fonts.dart';
import 'support/harness.dart';
import 'support/work_fixtures.dart';

FakeGateway _gateway() {
  final fixture = ChatFixture();
  for (final pot in fixture.pots) {
    if (pot['status'] == 'working' || pot['status'] == 'waiting_input') {
      pot['status'] = 'idle';
      pot['needsYou'] = 0;
    }
  }
  for (final session in fixture.workTab.sessions) {
    session['runStatus'] = null;
    session['unread'] = false;
  }
  final gateway = fixture.install();
  gateway.json['GET /api/activity'] = (_) => {'activity': <Object?>[]};
  gateway.json['GET /api/calendar'] = (_) => {
    'items': <Object?>[],
    'nextCursor': null,
  };
  return gateway;
}

void main() {
  for (final width in goldenWidths) {
    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      final name = 'tab_motion_zh_${width.toInt()}_${mode.name}';
      appTest(name, (tester) async {
        await tester.runAsync(() => loadGoldenFonts(textFont: cjkGoldenFont));
        final container = await pumpApp(
          tester,
          gateway: _gateway(),
          width: width,
          height: goldenHeight(width),
          location: '/chat',
          saved: Saved(
            prefs: {
              PrefKeys.gatewayUrl: 'https://gateway.test/',
              PrefKeys.motion: 'full',
            },
          ),
          overrides: [clockProvider.overrideWithValue(() => fixedNow)],
        );
        container.read(languageProvider.notifier).select('zh-TW');
        container.read(themeModeProvider.notifier).select(mode);
        await tester.pumpAndSettle();

        await tester.tap(find.text('工作').last);
        await tester.pumpAndSettle();
        await tester.tap(find.text('聊天').last);
        await tester.pumpAndSettle();
        await tester.tap(find.text('工作').last);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 125));
        expect(tester.takeException(), isNull);
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/$name.png'),
        );
      });
    }
  }
}
