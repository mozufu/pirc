@Tags(['golden'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_client/pirc_client.dart';

import 'support/edit_provider.dart';
import 'support/fonts.dart';
import 'support/harness.dart';

const _sessions = '/api/provider-auth/sessions';

String _text(String language, String en, String zh) =>
    language == 'en' ? en : zh;

/// A provider whose address dropped one saved model and lists more.
ProvidersState _state() => ProvidersState(
  row: routerRow([
    savedModel('maker/the-default', name: 'The default model'),
    savedModel(
      'maker/a-very-long-model-identifier-with-a-dated-snapshot-2026-12-01',
      name: 'A model whose name is long enough to take a second line',
    ),
    savedModel('maker/retired', name: 'An older model'),
  ]),
  defaultModel: {'provider': 'router', 'id': 'maker/retired'},
  listed: [
    {'id': 'maker/the-default'},
    {
      'id':
          'maker/a-very-long-model-identifier-with-a-dated-snapshot-2026-12-01',
    },
    for (var i = 1; i <= 8; i++) {'id': 'maker/model-$i', 'name': 'Maker $i'},
  ],
  accounts: [
    {
      'id': 'openai-codex',
      'name': 'ChatGPT Plus/Pro (Codex Subscription)',
      'providerId': 'oauth:openai-codex',
      'connected': false,
      'requiresPolicyConsent': false,
    },
    {
      'id': 'github-copilot',
      'name': 'GitHub Copilot',
      'providerId': 'oauth:github-copilot',
      'connected': false,
      'requiresPolicyConsent': true,
    },
  ],
);

Future<FakeGateway> _open(
  WidgetTester tester,
  double width,
  ThemeMode mode,
  String language, {
  void Function(FakeGateway g)? routes,
}) async {
  await tester.runAsync(() => loadGoldenFonts(textFont: cjkGoldenFont));
  return openProviders(
    tester,
    _state(),
    routes: routes,
    width: width,
    height: goldenHeight(width),
    language: language,
    mode: mode,
    reduceMotion: true,
  );
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _edit(WidgetTester tester, String language) =>
    pickProviderAction(tester, _text(language, 'Edit models', '編輯模型'));

/// Taps the row where it is, so that the list stays at its top.
Future<void> _toggle(WidgetTester tester, String id) async {
  await tester.tap(find.byKey(ValueKey('provider-model-$id')));
  await tester.pumpAndSettle();
}

Future<void> _signIn(WidgetTester tester, String language, String account) =>
    _tap(
      tester,
      find.descendant(
        of: find.byKey(ValueKey('account-$account')),
        matching: find.text(_text(language, 'Sign in', '登入')),
      ),
    );

typedef _State =
    Future<void> Function(
      WidgetTester tester, {
      required double width,
      required ThemeMode mode,
      required String language,
    });

final _states = <String, _State>{
  'menu': (tester, {required width, required mode, required language}) async {
    await _open(tester, width, mode, language);
    await _tap(tester, find.byKey(const ValueKey('provider-actions-router')));
  },
  // A saved model the address no longer lists, and one chosen anew.
  'edit': (tester, {required width, required mode, required language}) async {
    await _open(tester, width, mode, language);
    await _edit(tester, language);
    await _toggle(tester, 'maker/model-1');
  },
  'edit_list_error':
      (tester, {required width, required mode, required language}) async {
        await _open(
          tester,
          width,
          mode,
          language,
          routes: (g) =>
              g.json['POST /api/providers/discover'] = (_) => apiError(
                502,
                'node_error',
                'The endpoint rejected the API key (HTTP 401). Check the key '
                    'and try again.',
              ),
        );
        await _edit(tester, language);
      },
  'edit_in_use':
      (tester, {required width, required mode, required language}) async {
        await _open(
          tester,
          width,
          mode,
          language,
          routes: (g) =>
              g.json['GET /api/pots/settings/reader-model'] = (_) => {
                'readerModel': {'provider': 'router', 'model': 'maker/retired'},
                'revision': 1,
              },
        );
        await _edit(tester, language);
        await _toggle(tester, 'maker/retired');
        await _tap(
          tester,
          find.widgetWithText(FilledButton, _text(language, 'Save', '儲存')),
        );
      },
  'key': (tester, {required width, required mode, required language}) async {
    await _open(
      tester,
      width,
      mode,
      language,
      routes: (g) =>
          g.json['PUT $providerPath'] = (_) =>
              apiError(400, 'invalid_input', 'Invalid backend settings'),
    );
    await pickProviderAction(
      tester,
      _text(language, 'Replace the API key', '更換 API key'),
    );
    await tester.enterText(
      find.byKey(const Key('replace-key-field')),
      'made-up-key',
    );
    await tester.pumpAndSettle();
    await _tap(
      tester,
      find.widgetWithText(FilledButton, _text(language, 'Save', '儲存')),
    );
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
  },
  // The address and code of a device sign-in, while it waits.
  'sign_in':
      (tester, {required width, required mode, required language}) async {
        final session = {
          'id': 's1',
          'status': 'pending',
          'auth': {
            'url': 'https://auth.example/codex/device',
            'userCode': 'ABCD-12345',
          },
          'prompts': <Object?>[],
        };
        await _open(
          tester,
          width,
          mode,
          language,
          routes: (g) {
            g.json['POST $_sessions'] = (_) => session;
            g.json['GET $_sessions/s1'] = (_) => session;
            g.json['DELETE $_sessions/s1'] = (_) => session;
          },
        );
        await _signIn(tester, language, 'openai-codex');
        await _tap(
          tester,
          find.widgetWithText(FilledButton, _text(language, 'Sign in', '登入')),
        );
      },
};

/// The dialogs that change a provider or sign an account in, and the menu that
/// opens them. The CJK font covers both languages.
void main() {
  // The failure states show the request's ID, which is random otherwise.
  setUp(() => debugRequestIds = () => 'k3f9x2m7q1ab');
  tearDown(() => debugRequestIds = null);

  for (final MapEntry(key: state, value: show) in _states.entries) {
    for (final (language, width, mode) in [
      ('en', 375.0, ThemeMode.light),
      ('en', 375.0, ThemeMode.dark),
      ('en', 1300.0, ThemeMode.light),
      ('en', 1300.0, ThemeMode.dark),
      ('zh-TW', 375.0, ThemeMode.light),
    ]) {
      final name =
          'provider_${state}_${language.split('-').first}_'
          '${width.toInt()}_${mode.name}';
      appTest(name, (tester) async {
        await show(tester, width: width, mode: mode, language: language);
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/$name.png'),
        );
      });
    }
  }

  // The terms to accept before a sign-in.
  for (final (language, width, mode) in [
    ('zh-TW', 375.0, ThemeMode.dark),
    ('en', 1300.0, ThemeMode.light),
  ]) {
    final name =
        'provider_sign_in_consent_${language.split('-').first}_'
        '${width.toInt()}_${mode.name}';
    appTest(name, (tester) async {
      await _open(tester, width, mode, language);
      await _signIn(tester, language, 'github-copilot');
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/$name.png'),
      );
    });
  }

  // The keyboard up on a phone, over the search and over a typed key.
  for (final state in ['edit', 'key']) {
    final name = 'provider_${state}_keyboard_zh_375_dark';
    appTest(name, (tester) async {
      await _open(tester, 375, ThemeMode.dark, 'zh-TW');
      if (state == 'edit') {
        await _edit(tester, 'zh-TW');
      } else {
        await pickProviderAction(tester, '更換 API key');
      }
      final field = find.byKey(
        Key(state == 'edit' ? 'provider-model-search' : 'replace-key-field'),
      );
      await tester.tap(field);
      tester.view.viewInsets = const FakeViewPadding(bottom: 320);
      await tester.enterText(field, 'maker');
      await tester.pumpAndSettle();
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/$name.png'),
      );
    });
  }
}
