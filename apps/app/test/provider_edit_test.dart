import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/add_provider.dart' show numberedId, numberedModels;
import 'support/edit_provider.dart';
import 'support/harness.dart';

const _keyField = Key('replace-key-field');
const _note = ValueKey('provider-models-note');
const _readerPath = '/api/pots/settings/reader-model';

ProvidersState _state({
  List<Map<String, Object?>>? models,
  List<Map<String, Object?>>? listed,
  Map<String, Object?>? defaultModel,
}) => ProvidersState(
  row: routerRow(
    models ?? [savedModel('maker/one', name: 'One'), savedModel('maker/two')],
  ),
  listed:
      listed ??
      [
        {'id': 'maker/new', 'contextWindow': 8192, 'maxTokens': 8192},
        {'id': 'maker/two', 'contextWindow': 5},
        {'id': 'maker/one', 'name': 'One renamed there'},
      ],
  defaultModel: defaultModel,
);

FilledButton _button(WidgetTester tester, String label) =>
    tester.widget(find.widgetWithText(FilledButton, label));

PircOptionRow _row(WidgetTester tester, String id) =>
    tester.widget(find.byKey(ValueKey('provider-model-$id')));

List<String> _shown(WidgetTester tester) => [
  for (final row in tester.widgetList<PircOptionRow>(
    find.byType(PircOptionRow),
  ))
    (row.key! as ValueKey<String>).value.substring('provider-model-'.length),
];

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _toggle(WidgetTester tester, String id) =>
    _tap(tester, find.byKey(ValueKey('provider-model-$id')));

Future<void> _save(WidgetTester tester) =>
    _tap(tester, find.widgetWithText(FilledButton, 'Save'));

Map _sent(FakeGateway g) => g.sent('PUT', providerPath).single.json! as Map;

List<String> _sentIds(FakeGateway g) => [
  for (final m in _sent(g)['models'] as List) '${(m as Map)['id']}',
];

/// What Copy puts on the clipboard.
List<String> _clipboard(WidgetTester tester) {
  final copied = <String>[];
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (call) async {
      if (call.method == 'Clipboard.setData') {
        copied.add('${(call.arguments as Map)['text']}');
      }
      return null;
    },
  );
  addTearDown(
    () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      null,
    ),
  );
  return copied;
}

void main() {
  group('replacing a key', () {
    Future<FakeGateway> open(
      WidgetTester tester, {
      ProvidersState? state,
      void Function(FakeGateway g)? routes,
    }) async {
      final g = await openProviders(tester, state ?? _state(), routes: routes);
      await pickProviderAction(tester, 'Replace the API key');
      return g;
    }

    Future<void> type(WidgetTester tester, String key) async {
      await tester.enterText(find.byKey(_keyField), key);
      await tester.pumpAndSettle();
    }

    appTest('an empty key is not saved, which would remove the saved one', (
      tester,
    ) async {
      final g = await open(tester);
      expect(_button(tester, 'Save').onPressed, isNull);
      await type(tester, '   ');
      expect(_button(tester, 'Save').onPressed, isNull);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(g.sent('PUT', providerPath), isEmpty);
    });

    appTest('a refusal stays beside the typed key', (tester) async {
      await open(
        tester,
        routes: (g) =>
            g.json['PUT $providerPath'] = (_) =>
                apiError(400, 'invalid_input', 'That is not a key.'),
      );
      await type(tester, 'made-up-key');
      await _save(tester);
      expect(find.text('Not saved: That is not a key.'), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byKey(_keyField)).controller!.text,
        'made-up-key',
      );
      expect(_button(tester, 'Save').onPressed, isNotNull);
    });

    appTest('a lost answer keeps the key to send again, and the page knows', (
      tester,
    ) async {
      final g = await open(
        tester,
        routes: (g) =>
            g.json['PUT $providerPath'] = (_) =>
                throw const TransportException('response lost'),
      );
      await type(tester, 'made-up-key');
      await _save(tester);
      expect(
        find.text('Not sure the Gateway saved the key. You can save it again.'),
        findsOneWidget,
      );
      expect(g.sent('PUT', providerPath), hasLength(1));
      expect(_button(tester, 'Save').onPressed, isNotNull);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byKey(_keyField), findsNothing);
      expect(
        find.byKey(const ValueKey('providers-action-check')),
        findsOneWidget,
      );
    });

    appTest('the rest of the edit is the provider as it is now', (
      tester,
    ) async {
      final state = _state();
      final g = await open(tester, state: state);
      // Another device removed a model while the dialog was open.
      state.row = routerRow([savedModel('maker/two')]);
      await type(tester, 'made-up-key');
      await _save(tester);
      expect(_sent(g), {
        'api': 'openai-completions',
        'baseUrl': 'https://openrouter.test/api/v1',
        'preset': 'openrouter',
        'models': [keptModel('maker/two')],
        'apiKey': 'made-up-key',
      });
      expect(find.byKey(_keyField), findsNothing);
    });

    appTest('a provider removed meanwhile is not saved again', (tester) async {
      final state = _state();
      final g = await open(tester, state: state);
      state.row = null;
      await type(tester, 'made-up-key');
      await _save(tester);
      expect(g.sent('PUT', providerPath), isEmpty);
      expect(find.textContaining('Nothing was saved.'), findsOneWidget);
    });

    appTest('a save on its way cannot be dismissed', (tester) async {
      final pending = Completer<ApiResponse?>();
      final g = await open(
        tester,
        routes: (g) {
          g.json.remove('PUT $providerPath');
          g.routes.add(
            (request) => request.method == 'PUT' ? pending.future : null,
          );
        },
      );
      await type(tester, 'made-up-key');
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pump();
      await tester.binding.handlePopRoute();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(find.byKey(_keyField), findsOneWidget);
      expect(_button(tester, 'Save').onPressed, isNull);
      pending.complete(reply(200, _state().snapshot));
      await tester.pumpAndSettle();
      expect(find.byKey(_keyField), findsNothing);
      expect(g.sent('PUT', providerPath), hasLength(1));
    });
  });

  group('signing in', () {
    const sessions = '/api/provider-auth/sessions';
    const url = 'https://auth.example/device';

    Map<String, Object?> session({
      String status = 'pending',
      Map<String, Object?>? auth,
      List<Map<String, Object?>> prompts = const [],
      String? error,
    }) => {
      'id': 's1',
      'status': status,
      'auth': ?auth,
      'prompts': prompts,
      'error': ?error,
    };

    ProvidersState account({bool consent = false}) => ProvidersState(
      accounts: [
        {
          'id': 'openai-codex',
          'name': 'ChatGPT',
          'providerId': 'oauth:openai-codex',
          'connected': false,
          'requiresPolicyConsent': consent,
        },
      ],
    );

    /// Opens the dialog of a sign-in that is at [state.value].
    Future<FakeGateway> open(
      WidgetTester tester,
      Map<String, Object?> Function() state, {
      bool consent = false,
      bool web = false,
    }) async {
      final g = await openProviders(
        tester,
        account(consent: consent),
        web: web,
        reduceMotion: true,
        routes: (g) {
          g.json['POST $sessions'] = (_) => state();
          g.json['GET $sessions/s1'] = (_) => state();
          g.json['DELETE $sessions/s1'] = (_) => state();
        },
      );
      await _tap(tester, find.widgetWithText(TextButton, 'Sign in'));
      return g;
    }

    Future<void> start(WidgetTester tester) =>
        _tap(tester, find.widgetWithText(FilledButton, 'Sign in'));

    Future<void> tick(WidgetTester tester) async {
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
    }

    appTest('the address and code are read out and copied', (tester) async {
      final semantics = tester.ensureSemantics();
      final copied = _clipboard(tester);
      await open(
        tester,
        () => session(auth: {'url': url, 'userCode': 'AB-12'}),
        web: true,
      );
      await start(tester);
      expect(find.bySemanticsLabel(url), findsOneWidget);
      expect(find.bySemanticsLabel('Code: A B - 1 2'), findsOneWidget);
      expect(find.byType(SelectableText), findsNWidgets(2));
      await _tap(tester, find.widgetWithText(OutlinedButton, 'Copy address'));
      await _tap(tester, find.widgetWithText(OutlinedButton, 'Copy code'));
      expect(copied, [url, 'AB-12']);
      await tester.pump(const Duration(seconds: 10));
      semantics.dispose();
    });

    appTest('waits, then says it succeeded and offers Done', (tester) async {
      var state = session(auth: {'url': url});
      final g = await open(tester, () => state);
      await start(tester);
      expect(find.byType(PircProgress), findsOneWidget);
      expect(find.widgetWithText(TextButton, 'Cancel'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Sign in'), findsNothing);
      state = session(status: 'succeeded');
      await tick(tester);
      expect(find.text('Signed in.'), findsOneWidget);
      expect(find.byType(PircProgress), findsNothing);
      await _tap(tester, find.widgetWithText(TextButton, 'Done'));
      expect(find.byType(PircFormDialog), findsNothing);
      // A sign-in that ended has nothing to cancel.
      expect(g.sent('DELETE', '$sessions/s1'), isEmpty);
    });

    for (final (name, status, error, words) in [
      ('an expiry', 'expired', null, 'The sign-in expired. Start it again.'),
      (
        'a failure',
        'failed',
        'Authorization failed. Please retry.',
        'Authorization failed. Please retry.',
      ),
      (
        'an end without a reason',
        'cancelled',
        null,
        'This sign-in was cancelled. A newer one may have replaced it. Start '
            'it again to go on.',
      ),
    ]) {
      appTest('says why after $name', (tester) async {
        var state = session();
        await open(tester, () => state);
        await start(tester);
        state = session(status: status, error: error);
        await tick(tester);
        expect(find.text(words), findsOneWidget);
        expect(find.widgetWithText(TextButton, 'Close'), findsOneWidget);
      });
    }

    appTest('closing while it waits cancels it', (tester) async {
      final g = await open(tester, () => session(auth: {'url': url}));
      await start(tester);
      await _tap(tester, find.widgetWithText(TextButton, 'Cancel'));
      expect(g.sent('DELETE', '$sessions/s1'), hasLength(1));
    });

    appTest('closing before the Gateway answers leaves nothing waiting', (
      tester,
    ) async {
      final pending = Completer<ApiResponse?>();
      final g = await open(tester, () => session());
      g.json.remove('POST $sessions');
      g.routes.add(
        (request) => request.method == 'POST' && request.path == sessions
            ? pending.future
            : null,
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
      await tester.pump();
      expect(_button(tester, 'Sign in').onPressed, isNull);
      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pumpAndSettle();
      pending.complete(reply(200, session()));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(g.sent('DELETE', '$sessions/s1'), hasLength(1));
      await tester.pump(const Duration(seconds: 3));
      expect(g.sent('GET', '$sessions/s1'), isEmpty);
    });

    appTest('a refused start stays, to try again', (tester) async {
      final g = await open(tester, () => session());
      g.json['POST $sessions'] = (_) =>
          apiError(409, 'conflict', 'A login is already in progress');
      await start(tester);
      expect(find.text('A login is already in progress'), findsOneWidget);
      expect(_button(tester, 'Sign in').onPressed, isNotNull);
    });

    appTest('consent is needed first where the provider asks for it', (
      tester,
    ) async {
      final g = await open(tester, () => session(), consent: true);
      expect(_button(tester, 'Sign in').onPressed, isNull);
      await _tap(tester, find.byKey(const ValueKey('sign-in-consent')));
      await start(tester);
      expect(g.sent('POST', sessions).single.json, {
        'providerId': 'openai-codex',
        'policyConsent': true,
      });
    });

    appTest('a question is answered from the keyboard', (tester) async {
      var state = session(
        prompts: [
          {
            'id': 'p1',
            'message': 'Paste the address',
            'placeholder': 'http://',
          },
        ],
      );
      final g = await open(tester, () => state);
      g.json['POST $sessions/s1/input'] = (_) => state = session();
      await start(tester);
      expect(find.text('Paste the address'), findsOneWidget);
      // Waiting on the user, not on the provider.
      expect(find.byType(PircProgress), findsNothing);
      await tester.enterText(
        find.byKey(const ValueKey('sign-in-answer-p1')),
        'http://localhost/callback',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(g.sent('POST', '$sessions/s1/input').single.json, {
        'promptId': 'p1',
        'value': 'http://localhost/callback',
      });
      expect(find.text('Paste the address'), findsNothing);
    });
  });

  group('on a narrow phone with large text', () {
    for (final dialog in ['key', 'sign-in']) {
      appTest('the $dialog dialog fits', (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = 2.0;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        const sessions = '/api/provider-auth/sessions';
        final session = {
          'id': 's1',
          'status': 'pending',
          'auth': {
            'url': 'https://auth.example/a/long/path/to/open/and/sign/in',
            'userCode': 'ABCD-12345',
          },
          'prompts': <Object?>[],
        };
        final state = _state()
          ..accounts = [
            {
              'id': 'openai-codex',
              'name': 'ChatGPT',
              'providerId': 'oauth:openai-codex',
              'connected': false,
              'requiresPolicyConsent': false,
            },
          ];
        await openProviders(
          tester,
          state,
          width: 360,
          height: 640,
          reduceMotion: true,
          routes: (g) {
            g.json['POST $sessions'] = (_) => session;
            g.json['GET $sessions/s1'] = (_) => session;
            g.json['DELETE $sessions/s1'] = (_) => session;
          },
        );
        if (dialog == 'key') {
          await pickProviderAction(tester, 'Replace the API key');
        } else {
          await tester.scrollUntilVisible(
            find.widgetWithText(TextButton, 'Sign in'),
            100,
          );
          await _tap(tester, find.widgetWithText(TextButton, 'Sign in'));
          await _tap(tester, find.widgetWithText(FilledButton, 'Sign in'));
          await _tap(tester, find.widgetWithText(OutlinedButton, 'Copy code'));
          await tester.pump(const Duration(seconds: 10));
          await tester.pumpAndSettle();
        }
        expect(tester.takeException(), isNull);
        tester.view.viewInsets = const FakeViewPadding(bottom: 300);
        addTearDown(tester.view.resetViewInsets);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.widgetWithText(TextButton, 'Cancel'), findsOneWidget);
      });
    }
  });

  group('editing models', () {
    Future<FakeGateway> open(
      WidgetTester tester, {
      ProvidersState? state,
      void Function(FakeGateway g)? routes,
      double width = 1300,
      double height = 900,
    }) async {
      final g = await openProviders(
        tester,
        state ?? _state(),
        routes: routes,
        width: width,
        height: height,
      );
      await pickProviderAction(tester, 'Edit models');
      return g;
    }

    appTest('is offered for a provider the app manages alone', (tester) async {
      final state = _state();
      state.row = {...state.row!, 'readOnly': true, 'source': 'file'};
      await openProviders(tester, state);
      expect(
        find.byKey(const ValueKey('provider-actions-router')),
        findsNothing,
      );
    });

    appTest('lists the address with the saved models chosen and first', (
      tester,
    ) async {
      final g = await open(tester);
      expect(g.sent('POST', '/api/providers/discover').single.json, {
        'api': 'openai-completions',
        'baseUrl': 'https://openrouter.test/api/v1',
        'preset': 'openrouter',
        'backendId': 'router',
      });
      expect(_shown(tester), ['maker/one', 'maker/two', 'maker/new']);
      // The saved name, not the one the address gives now.
      expect(_row(tester, 'maker/one').label, 'One');
      expect(_row(tester, 'maker/one').checked, isTrue);
      expect(_row(tester, 'maker/two').checked, isTrue);
      expect(_row(tester, 'maker/new').checked, isFalse);
      expect(find.text('2 of 3 models chosen'), findsOneWidget);
      // Saving what is saved would only stop requests in flight.
      expect(_button(tester, 'Save').onPressed, isNull);
    });

    appTest('saves the whole provider, keeping saved models as they are', (
      tester,
    ) async {
      final g = await open(tester);
      await _toggle(tester, 'maker/new');
      await _save(tester);
      expect(_sent(g), {
        'api': 'openai-completions',
        'baseUrl': 'https://openrouter.test/api/v1',
        'preset': 'openrouter',
        'models': [
          keptModel('maker/one', name: 'One'),
          keptModel('maker/two'),
          // A new one is saved as adding saves it.
          {'id': 'maker/new', 'contextWindow': 8192, 'maxTokens': 2048},
        ],
      });
      expect(find.byType(PircFormDialog), findsNothing);
      expect(g.sent('GET', _readerPath), isEmpty);
    });

    appTest('a saved model the address no longer lists stays, and says so', (
      tester,
    ) async {
      final g = await open(
        tester,
        state: _state(
          listed: [
            {'id': 'maker/two'},
            {'id': 'maker/new'},
          ],
        ),
      );
      expect(_shown(tester), ['maker/one', 'maker/two', 'maker/new']);
      expect(_row(tester, 'maker/one').checked, isTrue);
      expect(
        _row(tester, 'maker/one').subtitle,
        'maker/one · Not listed by the address now',
      );
      expect(_row(tester, 'maker/two').subtitle, isNull);
      await _toggle(tester, 'maker/new');
      await _save(tester);
      expect(_sentIds(g), ['maker/one', 'maker/two', 'maker/new']);
    });

    appTest('removing a model no setting names asks nothing', (tester) async {
      final g = await open(
        tester,
        state: _state(defaultModel: {'provider': 'router', 'id': 'maker/two'}),
      );
      await _toggle(tester, 'maker/one');
      await _save(tester);
      expect(
        find.byKey(const ValueKey('provider-models-in-use')),
        findsNothing,
      );
      expect(_sentIds(g), ['maker/two']);
    });

    appTest('removing the default and the reader model says so first', (
      tester,
    ) async {
      final state = _state(
        models: [
          savedModel('maker/one'),
          savedModel('maker/two'),
          savedModel('maker/three'),
        ],
        defaultModel: {'provider': 'router', 'id': 'maker/one'},
      );
      final g = await open(
        tester,
        state: state,
        routes: (g) => g.json['GET $_readerPath'] = (_) => {
          'readerModel': {'provider': 'router', 'model': 'maker/two'},
          'revision': 3,
        },
      );
      await _toggle(tester, 'maker/one');
      await _toggle(tester, 'maker/two');
      await _save(tester);
      expect(
        find.text(
          'After you save:\n\n'
          'Default model\n'
          'The Gateway no longer serves maker/one. Choose another model.\n\n'
          'Reader model\n'
          'The Gateway no longer serves maker/two. Choose another model.',
        ),
        findsOneWidget,
      );
      expect(g.sent('PUT', providerPath), isEmpty);
      await _tap(tester, find.widgetWithText(FilledButton, 'Cancel').last);
      expect(g.sent('PUT', providerPath), isEmpty);
      expect(find.byType(PircFormDialog), findsOneWidget);

      await _save(tester);
      await _tap(
        tester,
        find.byKey(const ValueKey('provider-models-in-use-yes')),
      );
      expect(_sentIds(g), ['maker/three']);
      expect(find.byType(PircFormDialog), findsNothing);
    });

    appTest('a Gateway without a reader model is no reason to stop', (
      tester,
    ) async {
      final g = await open(
        tester,
        routes: (g) => g.json.remove('GET $_readerPath'),
      );
      await _toggle(tester, 'maker/one');
      await _save(tester);
      expect(_sentIds(g), ['maker/two']);
    });

    appTest('a reader model that cannot be read is not guessed at', (
      tester,
    ) async {
      final g = await open(
        tester,
        routes: (g) =>
            g.json['GET $_readerPath'] = (_) =>
                apiError(500, 'internal_error', 'Internal server error'),
      );
      await _toggle(tester, 'maker/one');
      await _save(tester);
      expect(g.sent('PUT', providerPath), isEmpty);
      expect(find.text('Not saved: Internal server error'), findsOneWidget);
    });

    appTest('a failed listing gives the reason and still lets models go', (
      tester,
    ) async {
      var fails = true;
      final g = await open(
        tester,
        routes: (g) => g.json['POST /api/providers/discover'] = (_) => fails
            ? apiError(502, 'node_error', 'The endpoint rejected the API key.')
            : {
                'models': [
                  {'id': 'maker/new'},
                ],
              },
      );
      expect(
        find.text(
          'Could not list the models. The endpoint rejected the API key.\n'
          'You can still remove saved models.',
        ),
        findsOneWidget,
      );
      expect(_shown(tester), ['maker/one', 'maker/two']);
      // Nothing is known about what the address lists.
      expect(_row(tester, 'maker/one').subtitle, 'maker/one');
      await _toggle(tester, 'maker/one');
      expect(_button(tester, 'Save').onPressed, isNotNull);

      fails = false;
      await _tap(tester, find.byKey(const ValueKey('edit-models-retry')));
      expect(_shown(tester), ['maker/one', 'maker/two', 'maker/new']);
      expect(_row(tester, 'maker/one').checked, isFalse);
      await _save(tester);
      expect(_sentIds(g), ['maker/two']);
    });

    appTest('with the address down, saved models can be removed', (
      tester,
    ) async {
      final g = await open(
        tester,
        routes: (g) =>
            g.json['POST /api/providers/discover'] = (_) =>
                apiError(502, 'node_error', 'Cannot reach the endpoint.'),
      );
      await _toggle(tester, 'maker/one');
      await _save(tester);
      expect(_sentIds(g), ['maker/two']);
    });

    appTest('at least one model stays chosen', (tester) async {
      await open(tester);
      await _toggle(tester, 'maker/one');
      await _toggle(tester, 'maker/two');
      expect(
        tester.widget<Text>(find.byKey(_note)).data,
        'Choose at least one model.',
      );
      expect(_button(tester, 'Save').onPressed, isNull);
    });

    appTest('no more than 200 can be chosen', (tester) async {
      final g = await open(
        tester,
        state: _state(
          models: [savedModel('maker/one')],
          listed: numberedModels(250),
        ),
      );
      expect(find.text('1 of 251 models chosen'), findsOneWidget);
      await _tap(tester, find.byKey(const ValueKey('provider-models-select')));
      expect(find.text('200 of 251 models chosen'), findsOneWidget);
      await _save(tester);
      expect(_sentIds(g), [
        'maker/one',
        for (var i = 1; i <= 199; i++) numberedId(i),
      ]);
    });

    appTest('a lost answer is checked, never sent again', (tester) async {
      final state = _state();
      var applies = false;
      final g = await open(
        tester,
        state: state,
        routes: (g) => g.json['PUT $providerPath'] = (_) {
          if (applies) state.row = routerRow([savedModel('maker/two')]);
          throw const TransportException('response lost');
        },
      );
      await _toggle(tester, 'maker/one');
      await _save(tester);
      expect(
        find.text('Not sure the Gateway saved the change.'),
        findsOneWidget,
      );
      expect(_button(tester, 'Save').onPressed, isNull);
      await _tap(tester, find.byKey(const ValueKey('edit-models-check')));
      expect(
        find.text('The change was not saved. You can try again.'),
        findsOneWidget,
      );
      expect(g.sent('PUT', providerPath), hasLength(1));

      applies = true;
      await _save(tester);
      await _tap(tester, find.byKey(const ValueKey('edit-models-check')));
      expect(g.sent('PUT', providerPath), hasLength(2));
      expect(find.byType(PircFormDialog), findsNothing);
      expect(
        find.byKey(const ValueKey('providers-action-error')),
        findsNothing,
      );
    });

    appTest('a check can find a change made elsewhere', (tester) async {
      final state = _state();
      await open(
        tester,
        state: state,
        routes: (g) =>
            g.json['PUT $providerPath'] = (_) =>
                throw const TransportException('response lost'),
      );
      await _toggle(tester, 'maker/one');
      await _save(tester);
      state.row = routerRow([
        savedModel('maker/one', name: 'One'),
        savedModel('maker/two'),
        savedModel('maker/other'),
      ]);
      await _tap(tester, find.byKey(const ValueKey('edit-models-check')));
      expect(find.textContaining('changed somewhere else'), findsOneWidget);
      expect(_row(tester, 'maker/one').checked, isFalse);
      expect(_row(tester, 'maker/other').checked, isTrue);
    });

    appTest('leaving a lost answer unchecked is told to the page', (
      tester,
    ) async {
      await open(
        tester,
        routes: (g) =>
            g.json['PUT $providerPath'] = (_) =>
                throw const TransportException('response lost'),
      );
      await _toggle(tester, 'maker/one');
      await _save(tester);
      await _tap(tester, find.widgetWithText(TextButton, 'Cancel'));
      expect(
        find.byKey(const ValueKey('providers-action-check')),
        findsOneWidget,
      );
    });

    appTest('a change made elsewhere is shown, not overwritten', (
      tester,
    ) async {
      final state = _state();
      final g = await open(tester, state: state);
      await _toggle(tester, 'maker/one');
      await _toggle(tester, 'maker/new');
      // Another device added a model meanwhile.
      state.row = routerRow([
        savedModel('maker/one', name: 'One'),
        savedModel('maker/two'),
        savedModel('maker/other'),
      ]);
      await _save(tester);
      expect(g.sent('PUT', providerPath), isEmpty);
      expect(find.textContaining('changed somewhere else'), findsOneWidget);
      expect(_shown(tester), [
        'maker/one',
        'maker/two',
        'maker/other',
        'maker/new',
      ]);
      expect(_row(tester, 'maker/one').checked, isFalse);
      expect(_row(tester, 'maker/other').checked, isTrue);
      expect(_row(tester, 'maker/new').checked, isTrue);
      await _save(tester);
      expect(_sentIds(g), ['maker/two', 'maker/other', 'maker/new']);
    });

    appTest('a new address is listed again', (tester) async {
      final state = _state();
      final g = await open(tester, state: state);
      state.row = routerRow([
        savedModel('maker/one'),
        savedModel('maker/two'),
      ], baseUrl: 'https://moved.test/v1');
      state.listed = [
        {'id': 'maker/elsewhere'},
      ];
      await _toggle(tester, 'maker/one');
      await _save(tester);
      expect(g.sent('PUT', providerPath), isEmpty);
      expect(g.sent('POST', '/api/providers/discover'), hasLength(2));
      expect(_shown(tester), ['maker/one', 'maker/two', 'maker/elsewhere']);
      expect(_row(tester, 'maker/one').checked, isFalse);
      await _save(tester);
      expect(_sent(g)['baseUrl'], 'https://moved.test/v1');
    });

    appTest('a provider removed meanwhile is not brought back', (tester) async {
      final state = _state();
      final g = await open(tester, state: state);
      await _toggle(tester, 'maker/one');
      state.row = null;
      await _save(tester);
      expect(g.sent('PUT', providerPath), isEmpty);
      expect(find.textContaining('Nothing was saved.'), findsOneWidget);
      expect(_button(tester, 'Save').onPressed, isNull);
      expect(_row(tester, 'maker/two').enabled, isFalse);
    });

    appTest('models are chosen from the keyboard', (tester) async {
      await open(tester);
      await tester.tap(find.byKey(const Key('provider-model-search')));
      await tester.pump();
      // Past select all and clear to the first model.
      for (var i = 0; i < 6; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        final focused = FocusManager.instance.primaryFocus?.context;
        final row = focused?.findAncestorWidgetOfExactType<PircOptionRow>();
        if (row != null) break;
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(_row(tester, 'maker/one').checked, isFalse);
    });

    appTest('fits a narrow phone with large text', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await open(
        tester,
        width: 360,
        height: 640,
        state: _state(listed: const []),
      );
      expect(tester.takeException(), isNull);
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final row = find.byKey(const ValueKey('provider-model-maker/two'));
      await tester.scrollUntilVisible(
        row,
        100,
        scrollable: find
            .descendant(
              of: find.byKey(const ValueKey('pirc-form-scroll')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      // The row is taller than what the keyboard leaves of the list.
      await Scrollable.ensureVisible(tester.element(row));
      await tester.pumpAndSettle();
      await tester.tapAt(tester.getTopLeft(row) + const Offset(24, 24));
      await tester.pumpAndSettle();
      expect(_row(tester, 'maker/two').checked, isFalse);
      expect(tester.takeException(), isNull);
    });
  });

  appTest('that a server sends no end signal is changed with the models', (
    tester,
  ) async {
    final state = ProvidersState(
      row: routerRow([savedModel('a')])..remove('preset'),
      listed: [
        {'id': 'a'},
      ],
    );
    final g = await openProviders(
      tester,
      state,
      capabilities: capabilitiesJson(providerNoEndEvent: true),
    );
    await pickProviderAction(tester, 'Edit models');
    expect(_button(tester, 'Save').onPressed, isNull);
    await _tap(
      tester,
      find.byKey(const ValueKey('edit-provider-no-end-event')),
    );
    await _save(tester);
    expect(_sent(g)['noEndEvent'], isTrue);
  });

  appTest('a saved price is shown, and removed by emptying it', (tester) async {
    final state = ProvidersState(
      row: routerRow([
        {
          ...savedModel('a'),
          'cost': {'input': 2, 'output': 8, 'cacheRead': 2, 'cacheWrite': 0},
        },
      ])..remove('preset'),
      listed: [
        {'id': 'a'},
      ],
    );
    final g = await openProviders(
      tester,
      state,
      capabilities: capabilitiesJson(providerModelPrices: true),
    );
    await pickProviderAction(tester, 'Edit models');
    expect(find.textContaining('US\$2 in, US\$8 out'), findsOneWidget);
    expect(_button(tester, 'Save').onPressed, isNull);
    await _tap(tester, find.byKey(const ValueKey('provider-model-price-a')));
    for (final rate in ['input', 'output', 'cacheRead', 'cacheWrite']) {
      await tester.enterText(find.byKey(ValueKey('model-price-$rate')), '');
    }
    await tester.pumpAndSettle();
    await _tap(
      tester,
      find.descendant(
        of: find.byKey(const ValueKey('model-price')),
        matching: find.widgetWithText(FilledButton, 'Save'),
      ),
    );
    expect(find.textContaining('US\$2 in'), findsNothing);
    await _save(tester);
    final model = ((_sent(g)['models'] as List).single as Map);
    expect(model.containsKey('cost'), isTrue);
    expect(model['cost'], isNull);
  });

  appTest('one model is counted in the singular', (tester) async {
    await openProviders(
      tester,
      ProvidersState(row: routerRow([savedModel('a')]), listed: const []),
    );
    expect(find.textContaining('· 1 model'), findsOneWidget);
    expect(find.textContaining('1 models'), findsNothing);
  });
}
