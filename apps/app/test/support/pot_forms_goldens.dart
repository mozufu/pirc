import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/chat/group_data.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/preferences.dart';

import 'chat_fixtures.dart';
import 'fonts.dart';
import 'harness.dart';
import 'work_fixtures.dart';

/// What the pot and group forms show about a save: at 375 and 1300 in both
/// themes, in [language].
void potFormsGoldens(String language, {String? textFont}) {
  final suffix = language == 'en' ? '' : '_zh';

  for (final width in const [375.0, 1300.0]) {
    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      final tag = '${width.toInt()}_${mode.name}';

      void golden(
        String name,
        Future<void> Function(WidgetTester, Pump, Tap) arrange,
      ) {
        testWidgets('$name $tag $language', (tester) async {
          Future<ProviderContainer> pump(
            FakeGateway gateway,
            String location,
          ) async {
            await tester.runAsync(
              () => textFont == null
                  ? loadGoldenFonts()
                  : loadGoldenFonts(textFont: textFont),
            );
            final container = await pumpApp(
              tester,
              gateway: gateway,
              width: width,
              height: goldenHeight(width),
              location: location,
              reduceMotion: true,
              saved: Saved(
                prefs: {
                  PrefKeys.gatewayUrl: 'https://gateway.test/',
                  PrefKeys.language: language,
                },
              ),
              overrides: [clockProvider.overrideWithValue(() => fixedNow)],
            );
            container.read(themeModeProvider.notifier).select(mode);
            await tester.pumpAndSettle();
            return container;
          }

          Future<void> tap(String key) async {
            final finder = find.byKey(ValueKey(key));
            await tester.ensureVisible(finder);
            await tester.pumpAndSettle();
            await tester.tap(finder);
            await tester.pumpAndSettle();
          }

          await arrange(tester, pump, tap);
          await expectLater(
            find.byType(MaterialApp),
            matchesGoldenFile('goldens/${name}_$tag$suffix.png'),
          );
          await disposeApp(tester);
        }, tags: ['golden']);
      }

      golden('group_conflict', (tester, pump, tap) async {
        final fixture = GroupFixture();
        final container = await pump(
          fixture.install(),
          '/chat?open=t-mobile&side=group-info',
        );
        await tap('group-edit-members');
        await tap('member-p-travel');
        fixture.group['name'] = 'Mobile crew';
        fixture.group['pots'] = ['p-butler', 'p-research'];
        fixture.group['revision'] = 2;
        container.invalidate(groupThreadProvider('t-mobile'));
        await tester.pumpAndSettle();
        await tap('group-edit-save');
      });
    }
  }
}

typedef Pump = Future<ProviderContainer> Function(FakeGateway, String);
typedef Tap = Future<void> Function(String);
