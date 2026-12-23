import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_app/src/settings/management_access.dart';

import 'chat_fixtures.dart';
import 'fonts.dart';
import 'harness.dart';
import 'pot_domains_fixtures.dart';
import 'session_fixture.dart';
import 'work_fixtures.dart';

const _removed = 'oauth:anthropic';

/// A real model ID long enough to be cut off at 375.
const _long = 'claude-sonnet-4-5-20250929';

const _served = [
  {
    'provider': 'openai',
    'id': 'gpt-5',
    'name': 'GPT-5',
    'reasoning': true,
    'thinkingLevels': ['low', 'medium', 'high'],
  },
  {'provider': 'local', 'id': 'qwen', 'name': 'Qwen3 Coder 30B'},
];

const _catalog = {
  'models': _served,
  'defaultModel': {'provider': _removed, 'id': _long},
};

class _Granted extends ManagementAccess {
  @override
  AccessState build() => const AccessState(
    phase: AccessPhase.granted,
    capabilities: ['providers'],
  );
}

/// Every screen that names a model of the removed Claude subscription sign-in,
/// with what opens from it. At 375 and 1300 in both themes, in [language].
void removedSignInGoldens(String language, {String? textFont}) {
  final suffix = language == 'en' ? '' : '_zh';

  for (final width in const [375.0, 1300.0]) {
    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      final tag = '${width.toInt()}_${mode.name}';

      Future<void> pump(
        WidgetTester tester,
        FakeGateway gateway,
        String location, {
        double? height,
        List overrides = const [],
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
          height: height ?? goldenHeight(width),
          location: location,
          reduceMotion: true,
          saved: Saved(
            prefs: {
              PrefKeys.gatewayUrl: 'https://gateway.test/',
              PrefKeys.language: language,
            },
          ),
          overrides: [
            clockProvider.overrideWithValue(() => fixedNow),
            ...overrides,
          ],
        );
        container.read(themeModeProvider.notifier).select(mode);
        await tester.pumpAndSettle();
      }

      Future<void> tap(WidgetTester tester, Finder finder) async {
        await tester.ensureVisible(finder);
        await tester.pumpAndSettle();
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      void golden(String name, Future<void> Function(WidgetTester) arrange) {
        testWidgets('$name $tag $language', (tester) async {
          EditableText.debugDeterministicCursor = true;
          addTearDown(() => EditableText.debugDeterministicCursor = false);
          await arrange(tester);
          expect(tester.takeException(), isNull);
          await expectLater(
            find.byType(MaterialApp),
            matchesGoldenFile('goldens/removed_${name}_$tag$suffix.png'),
          );
          await disposeApp(tester);
        }, tags: ['golden']);
      }

      Future<void> conversation(WidgetTester tester) async {
        final session = FixtureSession('joined-mid-stream.json');
        (session.snapshot['session']! as Map)['binding'] = {
          'version': 1,
          'membership': {'revision': 3, 'legacyWorkspaceId': 'm3air:notes'},
          'execution': {
            'generation': 7,
            'workspaceId': 'm3air:notes',
            'nodeId': null,
            'modeId': 'default',
          },
        };
        session.snapshot['agent'] = {
          'model': {'provider': _removed, 'id': _long, 'name': _long},
          'thinkingLevel': 'medium',
        };
        final gateway = WorkFixture().install(session.install());
        session.gateway = gateway;
        gateway.json['GET /api/models'] = (_) => _catalog;
        await pump(tester, gateway, '/work?open=s2');
        await tap(tester, find.byKey(const Key('composer-field')));
      }

      golden('composer', conversation);

      golden('composer_sheet', (tester) async {
        await conversation(tester);
        await tap(tester, find.byKey(const Key('model-button')));
        await tap(tester, find.text(language == 'en' ? 'Model' : '模型').last);
      });

      Future<void> newConversation(WidgetTester tester) async {
        final gateway = WorkFixture().install();
        gateway.json['GET /api/models'] = (_) => _catalog;
        await pump(tester, gateway, '/work?open=new');
        await tap(tester, find.byKey(const Key('new-conversation-field')));
      }

      golden('new', newConversation);

      golden('new_sheet', (tester) async {
        await newConversation(tester);
        await tap(tester, find.textContaining(_long));
      });

      Future<void> potModels(WidgetTester tester) async {
        final fixture = PotProfileFixture();
        fixture.pot = {
          ...fixture.pot,
          'permissions': {
            ...fixture.pot['permissions']! as Map<String, Object?>,
            'reach': 'work',
          },
          'models': {
            'main': {'provider': _removed, 'model': 'claude-opus-5'},
            'fallbacks': [
              {'provider': _removed, 'model': _long},
              {'provider': 'openai', 'model': 'gpt-5'},
            ],
            'thinking': 'medium',
            'thinkingAuto': true,
            'workModels': [
              {'provider': _removed, 'model': _long, 'mode': 'direct'},
              {'provider': 'openai', 'model': 'gpt-5', 'mode': 'ask'},
            ],
          },
        };
        final gateway = fixture.install();
        gateway.json['GET /api/models'] = (_) => _catalog;
        // Tall enough for the whole section, work models included.
        await pump(
          tester,
          gateway,
          '/chat?open=settings:p-butler&section=models',
          height: 1200,
        );
        await Scrollable.ensureVisible(
          tester.element(find.byKey(const ValueKey('section-models'))),
        );
        await tester.pumpAndSettle();
      }

      golden('pot_models', potModels);

      golden('pot_picker', (tester) async {
        await potModels(tester);
        await tap(tester, find.byKey(const ValueKey('main-model')));
      });

      Future<void> providers(WidgetTester tester) async {
        final gateway = FakeGateway();
        gateway.json['GET /api/providers'] = (_) => {
          'providers': [
            {
              'id': 'openrouter',
              'name': 'OpenRouter',
              'source': 'ui',
              'api': 'openai-chat',
              'models': [
                {'id': 'm1', 'name': 'Model one'},
                {'id': 'm2', 'name': 'Model two'},
              ],
            },
          ],
          'oauthProviders': [
            {
              'id': 'openai-codex',
              'name': 'ChatGPT Plus/Pro (Codex Subscription)',
              'providerId': 'oauth:openai-codex',
              'connected': false,
            },
            {
              'id': 'github-copilot',
              'name': 'GitHub Copilot',
              'providerId': 'oauth:github-copilot',
              'connected': false,
            },
          ],
          'defaultModel': {'provider': _removed, 'id': _long},
        };
        await pump(
          tester,
          gateway,
          '/settings/providers',
          overrides: [managementAccessProvider.overrideWith(_Granted.new)],
        );
      }

      golden('providers', providers);

      golden('providers_menu', (tester) async {
        await providers(tester);
        await tap(tester, find.byKey(const Key('default-model')));
      });

      Future<void> pots(WidgetTester tester) async {
        // With the command domains row that follows the reader model.
        final fixture = PotDomainsFixture()
          ..readerModel = {'provider': _removed, 'model': _long};
        for (final (index, id) in const [(0, 'claude-opus-5'), (1, _long)]) {
          fixture.pots[index]['models'] = {
            ...fixture.pots[index]['models']! as Map<String, Object?>,
            'main': {'provider': _removed, 'model': id},
          };
        }
        await pump(tester, fixture.install(), '/settings/pots');
      }

      golden('pots', pots);

      golden('reader_picker', (tester) async {
        await pots(tester);
        await tap(tester, find.byKey(const ValueKey('pots-reader-model')));
      });
    }
  }
}
