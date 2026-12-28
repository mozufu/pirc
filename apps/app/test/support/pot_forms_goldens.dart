import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/chat/group_data.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_client/pirc_client.dart';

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
            String location, {
            bool web = false,
          }) async {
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
              web: web,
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

      golden('pot_lost_answer', (tester, pump, tap) async {
        final gateway = GroupFixture().install()
          ..capabilities = capabilitiesJson(potCreationId: true);
        gateway.json['POST /api/threads'] = (_) =>
            throw const TransportException('response lost');
        await pump(gateway, '/chat?open=new-group');
        await tester.enterText(
          find.byKey(const ValueKey('group-name')),
          'Release',
        );
        await tap('member-p-butler');
        await tap('member-p-tester');
        await tap('host-p-butler');
        await tap('group-create');
        await tester.drag(
          find.byKey(const ValueKey('group-scroll')),
          const Offset(0, 3000),
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();
      });

      golden('chat_node_release', (tester, pump, tap) async {
        final gateway = FakeGateway();
        gateway.json['GET /api/assistant/node'] = (_) => {
          'nodeId': 'home-server',
          'online': false,
        };
        gateway.json['GET /api/devices'] = (_) => {'devices': <Object>[]};
        // Only a browser offers the release.
        await pump(gateway, '/settings/devices', web: true);
        await tap('chat-node-release');
      });

      golden('memory_proposals', (tester, pump, tap) async {
        final gateway = FakeGateway();
        gateway.json['GET /api/memory'] = (_) => {
          'user': [
            {'id': 'e1', 'kind': 'user', 'content': 'Lives in Taipei'},
          ],
          'proposals': [
            {
              'id': 'p1',
              'action': 'replace',
              'content': 'Lives in Tainan',
              'quote': 'I moved south last week',
              'sessionId': 's-1',
              'target': {
                'id': 'e1',
                'content': 'Lives in Taipei',
                'revision': 1,
              },
            },
          ],
          'sessions': {'s-1': 'Moving house'},
        };
        await pump(gateway, '/settings/memory');
      });
    }
  }
}

typedef Pump =
    Future<ProviderContainer> Function(FakeGateway, String, {bool web});
typedef Tap = Future<void> Function(String);
