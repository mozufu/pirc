// A session, a pot or a setting can name a model the Gateway does not serve.
// Each place says what the app can know about it: the model left its
// provider's list, or nothing of the provider is served (signed out or no
// longer set up). Nothing is said until the list has been read, and no other
// model is picked.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/l10n/app_localizations.dart';
import 'package:pirc_app/src/chat/pot_draft.dart';
import 'package:pirc_app/src/chat/pot_form.dart';
import 'package:pirc_app/src/settings/management_access.dart';
import 'package:pirc_app/src/work/composer/model_sheet.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'settings_pots_test.dart' show PotsSettingsFixture;
import 'support/harness.dart';
import 'support/session_fixture.dart';
import 'support/work_fixtures.dart';

const _codex = 'oauth:openai-codex';

String _dropped(String models) =>
    'The Gateway no longer serves $models. Choose another model.';
String _off(String models) =>
    'OpenAI (ChatGPT subscription) is signed out or no longer set up, so you cannot use '
    '$models. Sign in or set it up again in Settings, or choose another model.';

const _models = [
  {
    'provider': 'openai',
    'id': 'gpt-6.1-sol',
    'name': 'GPT-6.1 Sol',
    'reasoning': false,
    'thinkingLevels': <String>[],
  },
];

Map<String, Object?> _catalog(String provider, String id) => {
  'models': _models,
  'defaultModel': {'provider': provider, 'id': id},
};

class _Granted extends ManagementAccess {
  @override
  AccessState build() => const AccessState(
    phase: AccessPhase.granted,
    capabilities: ['providers'],
  );
}

/// No label or note about a gone model is on screen.
void _expectSaysNothing() {
  expect(find.textContaining('Unavailable'), findsNothing);
  expect(find.textContaining('Not connected'), findsNothing);
  expect(find.textContaining('no longer serves'), findsNothing);
  expect(find.textContaining('signed out'), findsNothing);
}

/// A conversation on [provider]'s [id], with the composer open.
Future<void> _conversation(
  WidgetTester tester,
  String provider,
  String id, {
  required FakeGateway Function(FakeGateway) models,
}) async {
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
    'model': {'provider': provider, 'id': id, 'name': id},
    'thinkingLevel': 'medium',
  };
  await pumpApp(
    tester,
    gateway: models(session.install()),
    width: 1300,
    location: '/work?open=s2',
  );
  await tester.tap(find.byKey(const Key('composer-field')));
  await tester.pump();
}

FakeGateway Function(FakeGateway) _serving(Map<String, Object?> catalog) =>
    (gateway) => gateway..json['GET /api/models'] = (_) => catalog;

Future<void> _openModelSheet(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('model-button')));
  await tester.pumpAndSettle();
}

Future<void> _pumpForm(
  WidgetTester tester,
  PotDraft draft,
  Future<ModelCatalog> Function() catalog,
) async {
  tester.view.physicalSize = const Size(375, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      retry: (_, _) => null,
      overrides: [modelCatalogProvider.overrideWith((ref) => catalog())],
      child: MaterialApp(
        theme: PircTheme.of(Brightness.light),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: SingleChildScrollView(
            child: PotModelsForm(draft: draft, onChanged: (_) {}),
          ),
        ),
      ),
    ),
  );
}

void main() {
  test('a model is gone by its provider list, or by its provider', () {
    final served = ModelCatalog.fromJson(_catalog('openai', 'x')).models;
    expect(modelGone('openai', 'gpt-6.1-sol', served), isNull);
    expect(modelGone('openai', 'gpt-5', served), ModelGone.dropped);
    expect(modelGone(_codex, 'gpt-5.5', served), ModelGone.providerOff);
    // Nothing can be said before the list is read, or about no model.
    expect(modelGone(_codex, 'gpt-5.5', null), isNull);
    expect(modelGone(null, 'gpt-5.5', served), isNull);
    expect(modelGone('openai', '', served), isNull);
  });

  test(
    'a new pot takes no other model in place of a default it cannot use',
    () {
      for (final (provider, id) in const [('openai', 'gpt-5'), (_codex, 'x')]) {
        final catalog = ModelCatalog.fromJson(_catalog(provider, id));
        expect(const PotDraft().withDefaultModel(catalog).main, isNull);
      }
      // With no default at all, the first model the Gateway lists is offered:
      // it puts each provider's default model there.
      final none = ModelCatalog.fromJson(const {
        'models': [
          ..._models,
          {'provider': 'openai', 'id': 'chat-latest', 'name': 'Chat'},
        ],
      });
      expect(
        const PotDraft().withDefaultModel(none).main?.model,
        'gpt-6.1-sol',
      );
    },
  );

  appTest('a conversation on a model that left the list says so', (
    tester,
  ) async {
    await _conversation(
      tester,
      'openai',
      'gpt-5',
      models: _serving(_catalog('openai', 'gpt-6.1-sol')),
    );
    expect(find.textContaining('Unavailable: gpt-5'), findsOneWidget);
    await _openModelSheet(tester);
    expect(find.text('Unavailable: gpt-5'), findsOneWidget);
    expect(find.text(_dropped('gpt-5')), findsOneWidget);
    await tester.tap(find.text('Model'));
    await tester.pumpAndSettle();
    expect(find.text('GPT-6.1 Sol'), findsOneWidget);
  });

  appTest('a conversation on a signed-out account is not called unavailable', (
    tester,
  ) async {
    await _conversation(
      tester,
      _codex,
      'gpt-5.5',
      models: _serving(_catalog('openai', 'gpt-6.1-sol')),
    );
    expect(find.textContaining('Not connected: gpt-5.5'), findsOneWidget);
    expect(find.textContaining('Unavailable'), findsNothing);
    await _openModelSheet(tester);
    expect(find.text(_off('gpt-5.5')), findsOneWidget);
  });

  appTest('nothing is said while the models are being read', (tester) async {
    final reading = Completer<ApiResponse>();
    await _conversation(
      tester,
      'openai',
      'gpt-5',
      models: (gateway) => gateway
        ..json.remove('GET /api/models')
        ..routes.add(
          (request) async =>
              request.path == '/api/models' ? await reading.future : null,
        ),
    );
    _expectSaysNothing();
    expect(find.textContaining('gpt-5'), findsOneWidget);
    reading.complete(reply(200, _catalog('openai', 'gpt-6.1-sol')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Unavailable: gpt-5'), findsOneWidget);
  });

  appTest('nothing is said when the models cannot be read', (tester) async {
    await _conversation(
      tester,
      'openai',
      'gpt-5',
      models: (gateway) =>
          gateway..json['GET /api/models'] = (_) => apiError(500, 'internal'),
    );
    await tester.pump(const Duration(milliseconds: 100));
    _expectSaysNothing();
    expect(find.textContaining('gpt-5'), findsOneWidget);
  });

  appTest('a new conversation names a default that cannot be used', (
    tester,
  ) async {
    final gateway = WorkFixture().install();
    gateway.json['GET /api/models'] = (_) => _catalog(_codex, 'gpt-5.5');
    await pumpApp(
      tester,
      gateway: gateway,
      width: 375,
      height: 812,
      location: '/work?open=new',
      reduceMotion: true,
    );
    await tester.tap(find.byKey(const Key('new-conversation-field')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Not connected: gpt-5.5'));
    await tester.pumpAndSettle();
    expect(find.text(_off('gpt-5.5')), findsOneWidget);
  });

  appTest('the providers page tells models apart and names a gone default', (
    tester,
  ) async {
    Map<String, Object?> provider(String id) => {
      'id': id,
      'source': 'ui',
      'readOnly': false,
      'api': 'openai-chat',
      'models': [
        {'id': 'same', 'name': 'Same name'},
      ],
    };
    final gateway = FakeGateway();
    gateway.json['GET /api/providers'] = (_) => {
      'providers': [provider('openai'), provider('openrouter')],
      'oauthProviders': <Object?>[],
      'defaultModel': {'provider': 'openai', 'id': 'gpt-5'},
    };
    await pumpApp(
      tester,
      gateway: gateway,
      width: 375,
      height: 812,
      location: '/settings/providers',
      overrides: [managementAccessProvider.overrideWith(_Granted.new)],
    );
    expect(find.text('Unavailable: gpt-5'), findsOneWidget);
    expect(find.text(_dropped('gpt-5')), findsOneWidget);
    await tester.tap(find.byKey(const Key('default-model')));
    await tester.pumpAndSettle();
    expect(find.text('Same name'), findsNWidgets(2));
    // The provider's row on the page, and its option in the sheet.
    expect(find.text('OpenAI'), findsNWidgets(2));
    expect(find.text('OpenRouter'), findsNWidgets(2));
    expect(find.text('openai'), findsNothing);
  });

  appTest('a change of providers is followed by a new read of the models', (
    tester,
  ) async {
    final gateway = FakeGateway();
    gateway.json['GET /api/models'] = (_) => _catalog('openai', 'gpt-6.1-sol');
    gateway.json['GET /api/providers'] = (_) => {
      'providers': [
        {
          'id': 'openai',
          'source': 'ui',
          'api': 'openai-chat',
          'models': [
            {'id': 'gpt-6.1-sol', 'name': 'GPT-6.1 Sol'},
          ],
        },
      ],
      'oauthProviders': <Object?>[],
    };
    gateway.json['PUT /api/providers/default-model'] = (_) =>
        <String, Object?>{};
    final container = await pumpApp(
      tester,
      gateway: gateway,
      width: 1300,
      location: '/settings/providers',
      overrides: [managementAccessProvider.overrideWith(_Granted.new)],
    );
    final watched = container.listen(modelsProvider, (_, _) {});
    addTearDown(watched.close);
    await tester.pumpAndSettle();
    final before = gateway.sent('GET', '/api/models').length;
    await tester.tap(find.byKey(const Key('default-model')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('GPT-6.1 Sol').last);
    await tester.pumpAndSettle();
    expect(gateway.sent('GET', '/api/models').length, before + 1);
  });

  appTest('the pots page names a gone reader model and main model', (
    tester,
  ) async {
    final fixture = PotsSettingsFixture()
      ..readerModel = {'provider': _codex, 'model': 'gpt-5.5'};
    // The fixture's pots run on a model of a provider that is served.
    fixture.pots.first['models'] = {
      'main': {'provider': 'anthropic', 'model': 'claude-sonnet-4-5'},
      'thinking': 'medium',
      'thinkingAuto': false,
    };
    await pumpApp(
      tester,
      gateway: fixture.install(),
      width: 375,
      height: 1600,
      location: '/settings/pots',
      reduceMotion: true,
    );
    expect(find.text('Not connected: gpt-5.5'), findsOneWidget);
    expect(find.text(_off('gpt-5.5')), findsOneWidget);
    expect(
      find.textContaining('Unavailable: claude-sonnet-4-5'),
      findsOneWidget,
    );
  });

  testWidgets('a pot gives one reason for each way its models are gone', (
    tester,
  ) async {
    await _pumpForm(
      tester,
      const PotDraft(
        name: 'Butler',
        reach: 'work',
        main: PotModelChoice(provider: 'openai', model: 'gpt-5'),
        fallbacks: [PotModelChoice(provider: _codex, model: 'gpt-5.5')],
        workModels: [PotWorkModel(provider: 'openai', model: 'o3')],
      ),
      () async => ModelCatalog.fromJson(_catalog('openai', 'gpt-6.1-sol')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Unavailable: gpt-5'), findsOneWidget);
    expect(find.text('Not connected: gpt-5.5'), findsOneWidget);
    expect(find.text('Unavailable: o3'), findsOneWidget);
    expect(find.text(_dropped('gpt-5, o3')), findsOneWidget);
    expect(find.text(_off('gpt-5.5')), findsOneWidget);
  });

  testWidgets('a note names every model that is gone for its reason', (
    tester,
  ) async {
    await _pumpForm(
      tester,
      const PotDraft(
        name: 'Butler',
        reach: 'work',
        main: PotModelChoice(provider: _codex, model: 'gpt-5.5'),
        fallbacks: [
          PotModelChoice(provider: _codex, model: 'gpt-5.4'),
          PotModelChoice(provider: 'openrouter', model: 'gpt-5.5'),
        ],
        workModels: [PotWorkModel(provider: _codex, model: 'gpt-5.5')],
      ),
      () async => ModelCatalog.fromJson(_catalog('openai', 'gpt-6.1-sol')),
    );
    await tester.pumpAndSettle();
    // A model chosen twice is named once, and each provider has its note.
    expect(find.text(_off('gpt-5.5, gpt-5.4')), findsOneWidget);
    expect(
      find.text(
        _off(
          'gpt-5.5',
        ).replaceFirst('OpenAI (ChatGPT subscription)', 'OpenRouter'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('a new pot names the default it did not take', (tester) async {
    await _pumpForm(
      tester,
      const PotDraft(name: 'Butler'),
      () async => ModelCatalog.fromJson(_catalog('openai', 'gpt-5')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Unavailable: gpt-5'), findsOneWidget);
    expect(find.text(_dropped('gpt-5')), findsOneWidget);
  });

  testWidgets('a pot says nothing when the models cannot be read', (
    tester,
  ) async {
    await _pumpForm(
      tester,
      const PotDraft(
        name: 'Butler',
        main: PotModelChoice(provider: 'openai', model: 'gpt-5'),
      ),
      () async => throw const TransportException('offline'),
    );
    await tester.pumpAndSettle();
    _expectSaysNothing();
    expect(find.textContaining('gpt-5'), findsOneWidget);
  });
}
