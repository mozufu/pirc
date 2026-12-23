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

Map<String, Object?> _account(
  String id,
  String name, {
  bool connected = false,
  String? textVerbosity,
}) => {
  'id': id,
  'name': name,
  'providerId': 'oauth:$id',
  'connected': connected,
  'textVerbosity': ?textVerbosity,
};

final _snapshot = <String, Object?>{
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
    _account('anthropic', 'Anthropic (Claude Pro/Max)'),
    _account(
      'openai-codex',
      'ChatGPT Plus/Pro (Codex Subscription)',
      connected: true,
      textVerbosity: 'medium',
    ),
    _account('github-copilot', 'GitHub Copilot'),
  ],
  'defaultModel': {'provider': 'openrouter', 'id': 'm1'},
};

/// Settings, model providers, with the reply detail menu of the ChatGPT
/// account open. The CJK font covers both languages.
void main() {
  for (final language in ['en', 'zh-TW']) {
    for (final width in [375.0, 1300.0]) {
      for (final mode in [ThemeMode.light, ThemeMode.dark]) {
        final name =
            'settings_reply_detail_${language.split('-').first}_'
            '${width.toInt()}_${mode.name}';
        appTest(name, (tester) async {
          await tester.runAsync(() => loadGoldenFonts(textFont: cjkGoldenFont));
          final gateway = FakeGateway();
          gateway.json['GET /api/providers'] = (_) => _snapshot;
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
          await tester.tap(
            find.byKey(
              const ValueKey('reply-detail-select-oauth:openai-codex'),
            ),
          );
          await tester.pumpAndSettle();
          await expectLater(
            find.byType(MaterialApp),
            matchesGoldenFile('goldens/$name.png'),
          );
        });
      }
    }
  }
}
