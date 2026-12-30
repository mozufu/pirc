@Tags(['golden'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_app/src/settings/management_access.dart';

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

/// Settings → model providers, scrolled to the switch and the node states.
FakeGateway _settings() {
  final gateway = FakeGateway();
  installClaudeCode(
    gateway,
    states: {
      'laptop': 'ready',
      'server': 'not_signed_in',
      'studio': {'nodeId': 'studio', 'state': 'too_old', 'version': '2.1.0'},
    },
  );
  gateway.json['GET /api/providers'] = (_) => {
    'providers': <Object?>[],
    'oauthProviders': [
      {
        'id': 'openai-codex',
        'name': 'ChatGPT',
        'providerId': 'oauth:openai-codex',
        'connected': true,
      },
    ],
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
  installClaudeCode(gateway, states: {'laptop': 'ready'});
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

/// A running Claude Code conversation: the notice, a turn with its usage, the
/// key notice and an approval card.
FakeGateway _conversation(bool chinese) {
  final conversation = ClaudeCodeConversation(running: true);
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
      'customType': 'claude-code.usage',
      'display': true,
      'content': 'Claude Code: 12500 input tokens.',
      'details': {
        'inputTokens': 500,
        'outputTokens': 1200,
        'cacheReadTokens': 11000,
        'cacheWriteTokens': 1000,
        'estimatedCostUsd': 0.0421,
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
            'Reason: Claude Code asks to run a command',
      },
    },
  ];
  conversation.gateway.json['GET /api/sessions/s2/files'] = (_) => {
    'path': '',
    'entries': [
      {'name': 'lib', 'kind': 'dir'},
      {'name': 'README.md', 'kind': 'file', 'size': 12},
    ],
    'truncated': false,
  };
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
          matchesGoldenFile('goldens/claude_code_${name}_$suffix.png'),
        );

        appTest('settings $suffix', (tester) async {
          await pump(tester, _settings(), '/settings/providers');
          await tester.scrollUntilVisible(
            find.byKey(const ValueKey('claude-code-node-travel')),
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
          // The shield is hidden outside full access unless asked for.
          ProviderScope.containerOf(
            tester.element(find.byType(MaterialApp)),
          ).read(approvalShieldProvider.notifier).select(ApprovalShield.always);
          await tester.tap(find.byKey(const Key('composer-field')));
          await tester.pumpAndSettle();
          await capture('conversation');
          await tester.tap(find.byTooltip(chinese ? '核准模式' : 'Approval mode'));
          await tester.pumpAndSettle();
          await capture('approval_menu');
          await tester.tapAt(const Offset(8, 120));
          await tester.pumpAndSettle();
          await tester.tap(find.byIcon(LucideIcons.panelRight));
          await tester.pumpAndSettle();
          await capture('panels');
        });
      }
    }
  }
}
