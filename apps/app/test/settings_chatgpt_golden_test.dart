@Tags(['golden'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_app/src/settings/management_access.dart';

import 'support/fonts.dart';
import 'support/harness.dart';

class _Granted extends ManagementAccess {
  @override
  AccessState build() => AccessState(
    phase: AccessPhase.granted,
    capabilities: const ['providers'],
  );
}

Map<String, Object?> _snapshot({required bool legacy}) => {
  'providers': [
    {
      'id': 'openrouter',
      'name': 'OpenRouter',
      'source': 'ui',
      'api': 'openai-chat',
      'models': [
        {'id': 'm1', 'name': 'Model one'},
      ],
    },
  ],
  'oauthProviders': [
    {
      'id': 'openai-codex',
      'name': 'ChatGPT Plus/Pro (Codex Subscription)',
      'providerId': 'oauth:openai-codex',
      'connected': legacy,
      'officialSignIn': true,
      'legacySignIn': legacy,
      'registered': false,
      if (legacy) 'textVerbosity': 'low',
    },
    {
      'id': 'github-copilot',
      'name': 'GitHub Copilot',
      'providerId': 'oauth:github-copilot',
      'connected': false,
    },
  ],
  'defaultModel': {'provider': 'openrouter', 'id': 'm1'},
};

/// Settings, model providers, with a ChatGPT account signed out ("out") and
/// one signed in before the official sign-in ("old"), and the dialog that
/// starts a sign-in ("dialog"), and what follows the first one ("intro"). The
/// CJK font covers both languages.
void main() {
  for (final state in ['out', 'old', 'dialog', 'intro']) {
    for (final language in ['en', 'zh-TW']) {
      for (final width in [375.0, 1300.0]) {
        for (final mode in [ThemeMode.light, ThemeMode.dark]) {
          final name =
              'settings_chatgpt_${state}_${language.split('-').first}_'
              '${width.toInt()}_${mode.name}';
          appTest(name, (tester) async {
            await tester.runAsync(
              () => loadGoldenFonts(textFont: cjkGoldenFont),
            );
            final gateway = FakeGateway();
            gateway.json['GET /api/providers'] = (_) =>
                _snapshot(legacy: state == 'old');
            const sessions = '/api/provider-auth/sessions';
            for (final (route, status) in [
              ('POST $sessions', 'pending'),
              ('GET $sessions/s1', 'succeeded'),
            ]) {
              gateway.json[route] = (_) => {
                'id': 's1',
                'providerId': 'openai-codex',
                'status': status,
                'prompts': <Object?>[],
              };
            }
            final container = await pumpApp(
              tester,
              gateway: gateway,
              saved: Saved(
                prefs: {
                  PrefKeys.gatewayUrl: 'https://gateway.test/',
                  PrefKeys.language: language,
                },
              ),
              width: width,
              height: goldenHeight(width),
              location: '/settings/providers',
              overrides: [managementAccessProvider.overrideWith(_Granted.new)],
              reduceMotion: true,
            );
            container.read(themeModeProvider.notifier).select(mode);
            await tester.pumpAndSettle();
            final account = find.byKey(const ValueKey('account-openai-codex'));
            await tester.ensureVisible(account);
            await tester.pumpAndSettle();
            if (state == 'dialog' || state == 'intro') {
              await tester.tap(
                find.descendant(of: account, matching: find.byType(TextButton)),
              );
              await tester.pumpAndSettle();
            }
            if (state == 'intro') {
              await tester.tap(
                find.descendant(
                  of: find.byKey(const ValueKey('sign-in')),
                  matching: find.byType(FilledButton),
                ),
              );
              await tester.pump();
              await tester.pump(const Duration(seconds: 2));
              await tester.pumpAndSettle();
            }
            await expectLater(
              find.byType(MaterialApp),
              matchesGoldenFile('goldens/$name.png'),
            );
          });
        }
      }
    }
  }
}
