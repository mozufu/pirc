// A provider the Gateway knows is shown by its name everywhere; one the user
// named keeps that name.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/l10n/app_localizations.dart';
import 'package:pirc_app/src/chat/pot_form.dart';
import 'package:pirc_app/src/connection/connection.dart';
import 'package:pirc_app/src/connection/hints.dart';
import 'package:pirc_app/src/work/panels/context_panel.dart';
import 'package:pirc_app/src/work/panels/panel_common.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/harness.dart';
import 'support/work_fixtures.dart';

void main() {
  test('known providers and accounts have names, others keep theirs', () {
    final en = lookupAppLocalizations(const Locale('en'));
    expect(providerLabel(en, 'openai'), 'OpenAI');
    expect(
      providerLabel(en, 'oauth:openai-codex'),
      'OpenAI (ChatGPT subscription)',
    );
    expect(providerLabel(en, 'opencode-go'), 'OpenCode Go');
    expect(providerLabel(en, 'my-llm'), 'my-llm');
    expect(providerLabel(en, 'vLLM box'), 'vLLM box');
    expect(providerLabel(en, ''), '');
  });

  appTest('the model sheet of Work names each provider', (tester) async {
    final gateway = WorkFixture().install();
    gateway.json['GET /api/models'] = (_) => {
      'models': [
        {'provider': 'openai', 'id': 'gpt', 'name': 'GPT'},
        {'provider': 'oauth:openai-codex', 'id': 'codex', 'name': 'Codex'},
        {'provider': 'my-llm', 'id': 'local', 'name': 'Local model'},
      ],
    };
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
    await tester.tap(find.widgetWithText(TextButton, 'Default model'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, 'Model'));
    await tester.pumpAndSettle();

    expect(find.text('OpenAI'), findsOneWidget);
    expect(find.text('OpenAI (ChatGPT subscription)'), findsOneWidget);
    expect(find.text('my-llm'), findsOneWidget);
    expect(find.text('openai'), findsNothing);
  });

  testWidgets('the context panel names the provider', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appConnectionStateProvider.overrideWithValue(
            AppConnectionState.online,
          ),
          panelReadProvider.overrideWith(
            (ref, key) async => {
              'snapshot': {
                'model': {'provider': 'openai', 'id': 'gpt-6.1-sol'},
              },
            },
          ),
        ],
        child: MaterialApp(
          theme: PircTheme.of(Brightness.light),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const Scaffold(body: ContextPanel(sessionId: 's1')),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('OpenAI · gpt-6.1-sol'), findsOneWidget);
  });
}
