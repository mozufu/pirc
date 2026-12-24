@Tags(['golden'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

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

/// The dialogs that replace a key and sign an account in. The CJK font covers both languages.
void main() {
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

  // The keyboard up on a phone, over a typed key.
  for (final state in ['key']) {
    final name = 'provider_${state}_keyboard_zh_375_dark';
    appTest(name, (tester) async {
      await _open(tester, 375, ThemeMode.dark, 'zh-TW');
      await pickProviderAction(tester, '更換 API key');
      final field = find.byKey(const Key('replace-key-field'));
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
