import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/chatgpt_plan.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/platform/links.dart';
import 'package:pirc_app/src/settings/management_access.dart';

import 'support/chat_fixtures.dart';
import 'support/harness.dart';

class _Granted extends ManagementAccess {
  @override
  AccessState build() => AccessState(
    phase: AccessPhase.granted,
    capabilities: const ['providers'],
  );
}

const _sessions = '/api/provider-auth/sessions';
const _account = '/api/providers/oauth%3Aopenai-codex';
const _action = 'Continue with ChatGPT';

Map<String, Object?> _snapshot({
  bool connected = false,
  bool registered = false,
  bool legacy = false,
  bool ended = false,
}) => {
  'providers': const [],
  'oauthProviders': [
    {
      'id': 'openai-codex',
      'name': 'ChatGPT Plus/Pro (Codex Subscription)',
      'providerId': 'oauth:openai-codex',
      'connected': connected,
      'requiresPolicyConsent': false,
      'officialSignIn': true,
      'legacySignIn': legacy,
      'signInEnded': ended,
      'registered': registered,
    },
  ],
};

Map<String, Object?> _session({
  String status = 'pending',
  String? errorCode,
  bool prompt = true,
}) => {
  'id': 's1',
  'providerId': 'openai-codex',
  'status': status,
  'errorCode': ?errorCode,
  if (status == 'failed') 'error': 'Authorization failed. Please retry.',
  if (status == 'pending') 'auth': {'url': 'https://auth.example/authorize'},
  'prompts': [
    if (status == 'pending' && prompt)
      {'id': 'p1', 'kind': 'manual', 'message': 'Paste the address'},
  ],
};

Future<FakeGateway> _page(
  WidgetTester tester,
  Map<String, Object?> snapshot, {
  double width = 1300,
  String language = 'en',
  bool explained = false,
  AppLinks? links,
  void Function(FakeGateway g)? routes,
}) async {
  final gateway = FakeGateway();
  gateway.json['GET /api/providers'] = (_) => snapshot;
  routes?.call(gateway);
  await pumpApp(
    tester,
    gateway: gateway,
    width: width,
    location: '/settings/providers',
    links: links,
    saved: Saved(
      prefs: {
        PrefKeys.gatewayUrl: 'https://gateway.test/',
        PrefKeys.language: language,
        if (explained) PrefKeys.chatGptPlanExplained: true,
      },
    ),
    overrides: [managementAccessProvider.overrideWith(_Granted.new)],
  );
  return gateway;
}

/// Opens the account's sign-in dialog and starts it.
Future<void> _start(WidgetTester tester) async {
  await tester.tap(find.widgetWithText(TextButton, _action));
  await tester.pumpAndSettle();
  await tester.tap(find.widgetWithText(FilledButton, _action));
  // The dialog polls, so it never settles while it waits.
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  appTest('says that the plan is used before and after signing in', (
    tester,
  ) async {
    await _page(tester, _snapshot());
    expect(
      find.text('Not signed in. Uses the usage included in your ChatGPT plan.'),
      findsOneWidget,
    );
    expect(find.text('Manage usage'), findsNothing);
    await tester.tap(find.widgetWithText(TextButton, _action));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('sign-in')), findsOneWidget);
    expect(
      find.textContaining('uses the usage included in your ChatGPT plan'),
      findsOneWidget,
    );
    // Nothing is kept yet that another account could replace.
    expect(find.text('Use a different account or workspace'), findsNothing);
  });

  appTest('starts the sign-in and asks for the address in the app language', (
    tester,
  ) async {
    final g = await _page(
      tester,
      _snapshot(),
      routes: (g) {
        g.json['POST $_sessions'] = (_) => _session();
        g.json['GET $_sessions/s1'] = (_) => _session();
        g.json['DELETE $_sessions/s1'] = (_) => _session(status: 'cancelled');
      },
    );
    await _start(tester);
    expect(g.sent('POST', _sessions).single.json, {
      'providerId': 'openai-codex',
    });
    expect(find.textContaining('127.0.0.1'), findsWidgets);
    expect(find.text('Paste the address'), findsNothing);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(g.sent('DELETE', '$_sessions/s1'), hasLength(1));
  });

  appTest('can register another account or workspace', (tester) async {
    final g = await _page(
      tester,
      _snapshot(registered: true),
      routes: (g) {
        g.json['POST $_sessions'] = (_) =>
            _session(status: 'failed', errorCode: 'plan_not_granted');
      },
    );
    await tester.tap(find.widgetWithText(TextButton, _action));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use a different account or workspace'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, _action));
    await tester.pumpAndSettle();
    expect(g.sent('POST', _sessions).single.json, {
      'providerId': 'openai-codex',
      'newAccount': true,
    });
  });

  for (final (code, words) in [
    ('declined', 'The ChatGPT sign-in was not approved.'),
    ('plan_not_granted', 'ChatGPT did not grant use of your plan'),
    ('account_mismatch', 'another ChatGPT account or workspace'),
    ('verification', 'could not be verified'),
  ]) {
    appTest('says why a sign-in failed: $code', (tester) async {
      await _page(
        tester,
        _snapshot(),
        routes: (g) {
          g.json['POST $_sessions'] = (_) =>
              _session(status: 'failed', errorCode: code);
        },
      );
      await tester.tap(find.widgetWithText(TextButton, _action));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, _action));
      await tester.pumpAndSettle();
      expect(find.textContaining(words), findsOneWidget);
    });
  }

  appTest('asks an old sign-in to sign in again', (tester) async {
    await _page(tester, _snapshot(connected: true, legacy: true));
    expect(
      find.text("Sign in again to use OpenAI's official sign-in"),
      findsOneWidget,
    );
    // It keeps working, and can still be signed out.
    expect(find.text('Signed in'), findsOneWidget);
    expect(find.widgetWithText(TextButton, 'Sign out'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('chatgpt-old-sign-in-action')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('sign-in')), findsOneWidget);
  });

  appTest('says when the sign-in ended', (tester) async {
    await _page(tester, _snapshot(ended: true, registered: true));
    expect(
      find.text('Your ChatGPT sign-in ended. Sign in again.'),
      findsOneWidget,
    );
    expect(find.widgetWithText(TextButton, _action), findsOneWidget);
    expect(find.text('Manage usage'), findsNothing);
  });

  appTest('opens the usage page of the plan', (tester) async {
    final links = FakeAppLinks();
    await _page(tester, _snapshot(connected: true), links: links);
    expect(find.text('Signed in. Uses your ChatGPT plan.'), findsOneWidget);
    await tester.tap(find.text('Manage usage'));
    await tester.pumpAndSettle();
    expect(links.opened, [chatGptUsageAddress]);
    expect(
      chatGptUsageAddress.toString(),
      'https://chatgpt.com/settings/usage',
    );
  });

  appTest('shows the usage address when no browser opens', (tester) async {
    await _page(
      tester,
      _snapshot(connected: true),
      links: FakeAppLinks(browserFails: true),
    );
    await tester.tap(find.text('Manage usage'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('https://chatgpt.com/settings/usage'),
      findsOneWidget,
    );
  });

  appTest('says when OpenAI did not confirm a sign-out', (tester) async {
    var snapshot = _snapshot(connected: true);
    final g = await _page(
      tester,
      snapshot,
      routes: (g) {
        g.json['GET /api/providers'] = (_) => snapshot;
        g.json['DELETE $_account'] = (_) {
          snapshot = _snapshot(registered: true);
          return {...snapshot, 'revocationUnconfirmed': true};
        };
      },
    );
    await tester.tap(find.widgetWithText(TextButton, 'Sign out'));
    await tester.pumpAndSettle();
    expect(g.sent('DELETE', _account), hasLength(1));
    expect(find.textContaining('OpenAI did not confirm it'), findsOneWidget);
  });

  appTest('fits a narrow screen in Chinese', (tester) async {
    await _page(
      tester,
      _snapshot(connected: true, legacy: true),
      width: 375,
      language: 'zh-TW',
    );
    expect(find.text('使用 ChatGPT 繼續'), findsOneWidget);
    expect(find.text('管理用量'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  void succeeds(FakeGateway g) {
    g.json['POST $_sessions'] = (_) => _session();
    g.json['GET $_sessions/s1'] = (_) => _session(status: 'succeeded');
  }

  /// Signs in and lets the dialog's next look find that it succeeded.
  Future<void> signIn(WidgetTester tester) async {
    await _start(tester);
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
  }

  final intro = find.byKey(const ValueKey('chatgpt-plan-intro'));

  appTest('explains the use of the plan once, after the first sign-in', (
    tester,
  ) async {
    await _page(tester, _snapshot(), routes: succeeds);
    await signIn(tester);
    expect(intro, findsOneWidget);
    expect(find.byKey(const ValueKey('sign-in')), findsNothing);
    expect(find.textContaining('pirc does not charge'), findsOneWidget);
    await tester.tap(find.text('Got it'));
    await tester.pumpAndSettle();
    expect(intro, findsNothing);
    // The next sign-in says in its own dialog that it worked.
    await signIn(tester);
    expect(intro, findsNothing);
    expect(find.text('Signed in.'), findsOneWidget);
  });

  appTest('does not explain the plan again on a device that has seen it', (
    tester,
  ) async {
    await _page(tester, _snapshot(), explained: true, routes: succeeds);
    await signIn(tester);
    expect(intro, findsNothing);
    expect(find.text('Signed in.'), findsOneWidget);
  });

  appTest('opens the usage page from the explanation', (tester) async {
    final links = FakeAppLinks();
    await _page(tester, _snapshot(), links: links, routes: succeeds);
    await signIn(tester);
    await tester.tap(
      find.descendant(of: intro, matching: find.text('Manage usage')),
    );
    await tester.pumpAndSettle();
    expect(intro, findsNothing);
    expect(links.opened, [chatGptUsageAddress]);
  });

  const plan = {'provider': 'oauth:openai-codex', 'id': 'gpt-x', 'name': 'X'};
  const other = {'provider': 'openrouter', 'id': 'm1', 'name': 'Model one'};
  final label = find.text('Using ChatGPT plan');

  Future<void> modelSheet(
    WidgetTester tester,
    Map<String, Object?> defaultModel, {
    AppLinks? links,
  }) async {
    final gateway = FakeGateway();
    gateway.json['GET /api/models'] = (_) => {
      'models': [plan, other],
      'defaultModel': {
        'provider': defaultModel['provider'],
        'id': defaultModel['id'],
      },
    };
    await pumpApp(
      tester,
      gateway: gateway,
      width: 375,
      location: '/work?open=new',
      links: links,
    );
    await tester.tap(find.byKey(const Key('new-conversation-field')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('new-conversation-model')));
    await tester.pumpAndSettle();
  }

  appTest('the model sheet says when the ChatGPT plan is used', (tester) async {
    final links = FakeAppLinks();
    await modelSheet(tester, plan, links: links);
    expect(label, findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('chatgpt-plan-manage')));
    await tester.pumpAndSettle();
    expect(links.opened, [chatGptUsageAddress]);
  });

  appTest('the model sheet shows the usage address without a browser', (
    tester,
  ) async {
    await modelSheet(tester, plan, links: FakeAppLinks(browserFails: true));
    await tester.tap(find.byKey(const ValueKey('chatgpt-plan-manage')));
    await tester.pumpAndSettle();
    expect(find.textContaining('$chatGptUsageAddress'), findsOneWidget);
  });

  appTest('the model sheet says nothing for another provider', (tester) async {
    await modelSheet(tester, other);
    expect(label, findsNothing);
  });

  for (final (name, main, fallback, signedIn, shown) in [
    ('main', plan, other, true, true),
    ('fallback', other, plan, true, true),
    ('neither', other, other, true, false),
    ('signed out', plan, plan, false, false),
  ]) {
    appTest('a pot says when its models use the plan: $name', (tester) async {
      final fixture = PotProfileFixture();
      Map<String, Object?> choice(Map<String, Object?> model) => {
        'provider': model['provider'],
        'model': model['id'],
      };
      fixture.pot = {
        ...fixture.pot,
        'models': {
          'main': choice(main),
          'fallbacks': [choice(fallback)],
          'thinking': 'medium',
          'thinkingAuto': true,
          'workModels': <Object?>[],
        },
      };
      final gateway = fixture.install();
      gateway.json['GET /api/models'] = (_) => {
        'models': [if (signedIn) plan, other],
      };
      await pumpApp(
        tester,
        gateway: gateway,
        width: 375,
        location: '/chat?open=settings:p-butler&section=models',
        reduceMotion: true,
      );
      expect(label, shown ? findsOneWidget : findsNothing);
    });
  }
}
