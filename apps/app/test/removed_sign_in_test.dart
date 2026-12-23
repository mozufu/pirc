// Settings, pots and sessions saved before the Claude subscription sign-in was
// removed still name its models. Each place says so; none picks another model.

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

const _removed = 'oauth:anthropic';
const _gone = 'Unavailable: claude-opus-5';
const _sentence = 'Claude subscription sign-in was removed from pirc';
String _notice(String models) =>
    '$_sentence, so you can no longer use $models. Choose another model.';

const _models = [
  {
    'provider': 'local',
    'id': 'small',
    'name': 'Small',
    'reasoning': false,
    'thinkingLevels': <String>[],
  },
];

const _catalog = {
  'models': _models,
  'defaultModel': {'provider': _removed, 'id': 'claude-opus-5'},
};

class _Granted extends ManagementAccess {
  @override
  AccessState build() => const AccessState(
    phase: AccessPhase.granted,
    capabilities: ['providers'],
  );
}

void main() {
  test('only the sign-in that no file provider serves counts as removed', () {
    final local = ModelCatalog.fromJson(_catalog).models;
    const own = [ModelInfo(provider: _removed, id: 'mine', name: 'Mine')];
    expect(
      modelGone(_removed, 'claude-opus-5', local),
      ModelGone.signInRemoved,
    );
    expect(modelGone(_removed, 'mine', own), isNull);
    expect(modelGone(_removed, 'claude-opus-5', own), ModelGone.dropped);
  });

  test('a new pot takes no other model in place of a removed default', () {
    final catalog = ModelCatalog.fromJson(_catalog);
    expect(const PotDraft().withDefaultModel(catalog).main, isNull);
  });

  appTest('a conversation on a removed model says so and offers the rest', (
    tester,
  ) async {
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
      'model': {
        'provider': _removed,
        'id': 'claude-opus-5',
        'name': 'claude-opus-5',
      },
      'thinkingLevel': 'medium',
    };
    final gateway = session.install();
    gateway.json['GET /api/models'] = (_) => _catalog;
    await pumpApp(
      tester,
      gateway: gateway,
      width: 1300,
      location: '/work?open=s2',
    );
    await tester.tap(find.byKey(const Key('composer-field')));
    await tester.pump();
    expect(find.textContaining(_gone), findsOneWidget);
    await tester.tap(find.byKey(const Key('model-button')));
    await tester.pumpAndSettle();
    expect(find.text(_gone), findsOneWidget);
    expect(find.text(_notice('claude-opus-5')), findsOneWidget);
    await tester.tap(find.text('Model'));
    await tester.pumpAndSettle();
    expect(find.text('Small'), findsOneWidget);
  });

  appTest('a new conversation names a removed default', (tester) async {
    final gateway = WorkFixture().install();
    gateway.json['GET /api/models'] = (_) => _catalog;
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
    await tester.tap(find.text(_gone));
    await tester.pumpAndSettle();
    expect(find.text(_notice('claude-opus-5')), findsOneWidget);
  });

  appTest('the providers page says the default model is gone', (tester) async {
    final gateway = FakeGateway();
    gateway.json['GET /api/providers'] = (_) => {
      'providers': [
        {
          'id': 'local',
          'source': 'ui',
          'readOnly': false,
          'api': 'openai-chat',
          'models': [
            {'id': 'small', 'name': 'Small'},
          ],
        },
      ],
      'oauthProviders': <Object?>[],
      'defaultModel': {'provider': _removed, 'id': 'claude-opus-5'},
    };
    await pumpApp(
      tester,
      gateway: gateway,
      width: 375,
      height: 812,
      location: '/settings/providers',
      overrides: [managementAccessProvider.overrideWith(_Granted.new)],
    );
    expect(find.text(_notice('claude-opus-5')), findsOneWidget);
    await tester.tap(find.byKey(const Key('default-model')));
    await tester.pumpAndSettle();
    expect(find.text('Small'), findsOneWidget);
  });

  appTest('the pots page says the reader model is gone', (tester) async {
    final fixture = PotsSettingsFixture()
      ..readerModel = {'provider': _removed, 'model': 'claude-opus-5'};
    await pumpApp(
      tester,
      gateway: fixture.install(),
      width: 375,
      height: 1200,
      location: '/settings/pots',
      reduceMotion: true,
    );
    expect(find.text(_gone), findsOneWidget);
    expect(find.text(_notice('claude-opus-5')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('pots-reader-model')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('reader-default')));
    await tester.pumpAndSettle();
    expect(find.textContaining(_sentence), findsNothing);
  });

  testWidgets('a pot shows its removed models and lets them be taken out', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(375, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var draft = const PotDraft(
      name: 'Butler',
      reach: 'work',
      main: PotModelChoice(provider: _removed, model: 'claude-opus-5'),
      fallbacks: [PotModelChoice(provider: 'local', model: 'small')],
      workModels: [PotWorkModel(provider: _removed, model: 'claude-fable-5')],
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          modelCatalogProvider.overrideWith(
            (ref) async => ModelCatalog.fromJson(_catalog),
          ),
        ],
        child: MaterialApp(
          theme: PircTheme.of(Brightness.light),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: SingleChildScrollView(
              child: StatefulBuilder(
                builder: (context, setState) => PotModelsForm(
                  draft: draft,
                  onChanged: (next) => setState(() => draft = next),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text(_gone), findsOneWidget);
    expect(find.text(_notice('claude-opus-5, claude-fable-5')), findsOneWidget);
    final row = find.text('Unavailable: claude-fable-5');
    await tester.ensureVisible(row);
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(draft.workModels, isEmpty);
    expect(row, findsNothing);
    expect(find.text(_notice('claude-opus-5')), findsOneWidget);
    // Picking another main model ends the notice.
    await tester.ensureVisible(find.byKey(const ValueKey('main-model')));
    await tester.tap(find.byKey(const ValueKey('main-model')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('pick-local-small')));
    await tester.pumpAndSettle();
    expect(draft.main?.provider, 'local');
    expect(find.textContaining(_sentence), findsNothing);
  });
}
