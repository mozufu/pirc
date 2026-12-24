import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/edit_provider.dart';
import 'support/harness.dart';

const _keyField = Key('replace-key-field');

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

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _save(WidgetTester tester) =>
    _tap(tester, find.widgetWithText(FilledButton, 'Save'));

Map _sent(FakeGateway g) => g.sent('PUT', providerPath).single.json! as Map;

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
      (
        'an expiry',
        'expired',
        null,
        'The sign-in expired. Close this and sign in again.',
      ),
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
        'The sign-in did not '
            'succeed.',
      ),
    ]) {
      appTest('says why after $name', (tester) async {
        var state = session();
        await open(tester, () => state);
        await start(tester);
        state = session(status: status, error: error);
        await tick(tester);
        expect(find.text(words), findsOneWidget);
        expect(find.widgetWithText(TextButton, 'Done'), findsOneWidget);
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
              'name': 'ChatGPT Plus/Pro (Codex Subscription)',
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
}
