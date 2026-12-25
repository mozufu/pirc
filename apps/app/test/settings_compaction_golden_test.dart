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
    {
      'id': 'openai-codex',
      'name': 'ChatGPT Plus/Pro (Codex Subscription)',
      'providerId': 'oauth:openai-codex',
      'connected': true,
      'textVerbosity': 'medium',
    },
  ],
  'defaultModel': {'provider': 'openrouter', 'id': 'm1'},
};

/// Settings, model providers, with the share of the context window to compact
/// at below the default model. The CJK font covers both languages.
void main() {
  for (final (state, percent) in [('', 65), ('_automatic', null)]) {
    _goldens(state, percent);
  }
}

void _goldens(String state, int? percent) {
  for (final language in ['en', 'zh-TW']) {
    for (final width in [375.0, 1300.0]) {
      for (final mode in [ThemeMode.light, ThemeMode.dark]) {
        final name =
            'settings_compaction${state}_${language.split('-').first}_'
            '${width.toInt()}_${mode.name}';
        appTest(name, (tester) async {
          await tester.runAsync(() => loadGoldenFonts(textFont: cjkGoldenFont));
          final gateway = FakeGateway(
            capabilities: capabilitiesJson(compactionPercent: true),
          );
          gateway.json['GET /api/providers'] = (_) => _snapshot;
          gateway.json['GET /api/models'] = (_) => {
            'models': [
              {
                'provider': 'openrouter',
                'id': 'm1',
                'name': 'Model one',
                'contextWindow': 1000000,
              },
            ],
            'defaultModel': {'provider': 'openrouter', 'id': 'm1'},
          };
          gateway.json['GET /api/agent-preferences'] = (_) => {
            'compactionPercent': percent,
          };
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
          await expectLater(
            find.byType(MaterialApp),
            matchesGoldenFile('goldens/$name.png'),
          );
        });
      }
    }
  }
}
