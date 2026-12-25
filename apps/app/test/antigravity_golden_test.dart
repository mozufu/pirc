@Tags(['golden'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_app/src/settings/management_access.dart';

import 'support/antigravity.dart';
import 'support/claude_code.dart';
import 'support/fonts.dart';
import 'support/harness.dart';
import 'support/work_fixtures.dart';

class _Granted extends ManagementAccess {
  @override
  AccessState build() => const AccessState(
    phase: AccessPhase.granted,
    capabilities: ['providers'],
  );
}

/// Settings → model providers, at the switch and the node states.
FakeGateway _settings({bool enabled = true}) {
  final gateway = FakeGateway();
  installAntigravity(
    gateway,
    enabled: enabled,
    states: {
      'laptop': {'nodeId': 'laptop', 'state': 'ready', 'version': '1.6.4'},
      'server': signedOutNode('server'),
      'studio': {'nodeId': 'studio', 'state': 'too_old', 'version': '1.5.0'},
    },
  );
  gateway.json['GET /api/providers'] = (_) => {
    'providers': <Object?>[],
    'oauthProviders': <Object?>[],
  };
  gateway.json['GET /api/nodes'] = (_) => {
    'nodes': [
      for (final id in ['laptop', 'server', 'studio'])
        {'id': id, 'role': 'node'},
      {'id': 'travel', 'role': 'node', 'online': false},
    ],
  };
  return gateway;
}

FakeGateway _picker() {
  final gateway = WorkFixture().install();
  installAntigravity(gateway, states: {'laptop': 'ready'});
  gateway.json['GET /api/nodes'] = (_) => {
    'nodes': [
      {'id': 'laptop', 'role': 'node'},
      {'id': 'ci', 'role': 'node'},
    ],
  };
  gateway.json['GET /api/models'] = (_) => {
    'models': [
      {'provider': 'anthropic', 'id': 'opus', 'name': 'Claude Opus'},
      {'provider': 'openai', 'id': 'gpt', 'name': 'GPT'},
    ],
  };
  return gateway;
}

/// A running Antigravity conversation: the notice, a turn with its usage and
/// an approval card.
FakeGateway _conversation(bool chinese) {
  final conversation = ClaudeCodeConversation(
    running: true,
    model: const {'provider': 'antigravity', 'id': 'default'},
  );
  final snapshot = conversation.session.snapshot;
  (snapshot['history']! as List).addAll([
    {
      'role': 'assistant',
      'content': [
        {
          'type': 'text',
          'text': chinese ? '我會先讀取設定檔。' : 'I will read the settings first.',
        },
      ],
      'stopReason': 'stop',
      'timestamp': 1100,
    },
    {
      'role': 'custom',
      'customType': 'antigravity.usage',
      'display': true,
      'content': 'Antigravity: 12500 input tokens.',
      'details': {
        'inputTokens': 12500,
        'outputTokens': 1200,
        'cacheReadTokens': 11000,
      },
      'timestamp': 1200,
    },
  ]);
  snapshot['interactions'] = [
    {
      'id': 'run',
      'kind': 'confirm',
      'runnerEpoch': 1,
      'status': 'pending',
      'request': {
        'title': 'Read-only mode: allow this action?',
        'message':
            'Command (bash, in /home/ana/notes):\n\ngit status --short\n\n'
            'Reason: Antigravity asks to run a command',
      },
    },
  ];
  return conversation.gateway;
}

void main() {
  for (final language in ['en', 'zh-TW']) {
    for (final width in [375.0, 1300.0]) {
      for (final mode in [ThemeMode.light, ThemeMode.dark]) {
        final suffix =
            '${language.split('-').first}_${width.toInt()}_${mode.name}';
        final chinese = language != 'en';

        Future<void> pump(
          WidgetTester tester,
          FakeGateway gateway,
          String location,
        ) async {
          // The CJK font covers both languages.
          await tester.runAsync(() => loadGoldenFonts(textFont: cjkGoldenFont));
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
            location: location,
            overrides: [
              clockProvider.overrideWithValue(() => fixedNow),
              managementAccessProvider.overrideWith(_Granted.new),
            ],
            reduceMotion: true,
          );
          container.read(themeModeProvider.notifier).select(mode);
          await tester.pumpAndSettle();
        }

        Future<void> capture(String name) => expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/antigravity_${name}_$suffix.png'),
        );

        appTest('settings $suffix', (tester) async {
          await pump(tester, _settings(), '/settings/providers');
          await tester.scrollUntilVisible(
            find.byKey(const ValueKey('antigravity-sign-in-server')),
            200,
            scrollable: find.byType(Scrollable).last,
          );
          await tester.drag(
            find.byType(Scrollable).last,
            const Offset(0, -200),
          );
          await tester.pumpAndSettle();
          await capture('settings');
        });

        appTest('notice $suffix', (tester) async {
          await pump(tester, _settings(enabled: false), '/settings/providers');
          final toggle = find.byKey(const ValueKey('antigravity-switch'));
          await tester.ensureVisible(toggle);
          await tester.pumpAndSettle();
          await tester.tap(toggle);
          await tester.pumpAndSettle();
          await capture('notice');
        });

        appTest('picker $suffix', (tester) async {
          await pump(tester, _picker(), '/work?open=new');
          await tester.tap(find.byKey(const Key('workspace-row')));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Travel').last);
          await tester.pumpAndSettle();
          await tester.enterText(
            find.byKey(const Key('new-conversation-field')),
            chinese ? '整理今天的筆記' : 'Tidy up the notes',
          );
          await tester.pumpAndSettle();
          await tester.tap(
            find.widgetWithText(TextButton, chinese ? '預設模型' : 'Default model'),
          );
          await tester.pumpAndSettle();
          await tester.tap(
            find.widgetWithText(ListTile, chinese ? '模型' : 'Model'),
          );
          await tester.pumpAndSettle();
          await capture('picker');
        });

        appTest('conversation $suffix', (tester) async {
          await pump(tester, _conversation(chinese), '/work?open=s2');
          await tester.tap(find.byKey(const Key('composer-field')));
          await tester.pumpAndSettle();
          await capture('conversation');
        });
      }
    }
  }
}
