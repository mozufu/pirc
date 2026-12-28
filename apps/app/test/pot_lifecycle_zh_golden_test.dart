import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/format.dart';

import 'support/chat_fixtures.dart';
import 'support/fonts.dart';
import 'support/harness.dart';
import 'support/work_fixtures.dart';

void main() {
  testWidgets('retire ends zh 375 light', (tester) async {
    await tester.runAsync(() => loadGoldenFonts(textFont: cjkGoldenFont));
    const locale = Locale('zh', 'TW');
    tester.platformDispatcher.localesTestValue = const [locale];
    tester.platformDispatcher.localeTestValue = locale;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    final fixture = HandoverFixture()
      ..groupNeedsHost = true
      ..consents = [
        {
          'potId': 'p-butler',
          'effectClass': 'reversible_effect',
          'target': 'example.org',
        },
        {'potId': 'p-butler', 'target': 'Nightly tidy'},
      ];
    await pumpApp(
      tester,
      gateway: fixture.install(),
      width: 375,
      height: goldenHeight(375),
      location: '/chat?open=retire:p-butler',
      overrides: [clockProvider.overrideWithValue(() => fixedNow)],
      reduceMotion: true,
    );
    await tester.drag(
      find.byKey(const ValueKey('retire-scroll')),
      const Offset(0, -3000),
    );
    await tester.pumpAndSettle();
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/retire_ends_zh_375_light.png'),
    );
    await disposeApp(tester);
  }, tags: ['golden']);

  testWidgets('pot deleted source zh 375 light', (tester) async {
    await tester.runAsync(() => loadGoldenFonts(textFont: cjkGoldenFont));
    const locale = Locale('zh', 'TW');
    tester.platformDispatcher.localesTestValue = const [locale];
    tester.platformDispatcher.localeTestValue = locale;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    final fixture = PotProfileFixture();
    fixture.pot = {
      ...fixture.pot,
      'permissions': {
        ...fixture.pot['permissions']! as Map<String, Object?>,
        'observe': [
          {'kind': 'session', 'ref': 's-gone', 'lead': false},
        ],
      },
    };
    await pumpApp(
      tester,
      gateway: fixture.install(),
      width: 375,
      height: goldenHeight(375),
      location: '/chat?open=settings:p-butler&section=reach',
      overrides: [clockProvider.overrideWithValue(() => fixedNow)],
      reduceMotion: true,
    );
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/pot_deleted_source_zh_375_light.png'),
    );
    await disposeApp(tester);
  }, tags: ['golden']);

  testWidgets('chat cleanup zh 375 light', (tester) async {
    await tester.runAsync(() => loadGoldenFonts(textFont: cjkGoldenFont));
    const locale = Locale('zh', 'TW');
    tester.platformDispatcher.localesTestValue = const [locale];
    tester.platformDispatcher.localeTestValue = locale;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await pumpApp(
      tester,
      gateway: (HandoverFixture()..addCleanupThread()).install(),
      width: 375,
      height: goldenHeight(375),
      location: '/chat',
      overrides: [clockProvider.overrideWithValue(() => fixedNow)],
      reduceMotion: true,
    );
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/chat_cleanup_zh_375_light.png'),
    );
    await disposeApp(tester);
  }, tags: ['golden']);
}
