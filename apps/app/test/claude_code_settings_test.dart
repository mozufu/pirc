import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/platform/links.dart';
import 'package:pirc_app/src/platform/web_page.dart';
import 'package:pirc_app/src/settings/management_access.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/claude_code.dart';
import 'support/harness.dart';

const _terms = 'https://www.anthropic.com/legal/commercial-terms';
final _section = find.byKey(const ValueKey('claude-code-section'));
final _switch = find.byKey(const ValueKey('claude-code-switch'));

class _Granted extends ManagementAccess {
  _Granted(this.capabilities);
  final List<String> capabilities;

  @override
  AccessState build() =>
      AccessState(phase: AccessPhase.granted, capabilities: capabilities);
}

Future<FakeGateway> _page(
  WidgetTester tester,
  void Function(FakeGateway g) routes, {
  double width = 1300,
  double height = 900,
  Saved? saved,
  List<String> granted = const ['providers'],
  bool web = false,
  AppLinks? links,
  List<Object> overrides = const [],
}) async {
  final gateway = FakeGateway();
  gateway.json['GET /api/providers'] = (_) => {
    'providers': <Object?>[],
    'oauthProviders': <Object?>[],
  };
  gateway.json['GET /api/nodes'] = (_) => {
    'nodes': [
      {'id': 'laptop', 'role': 'node'},
      {'id': 'server', 'role': 'node'},
      {'id': 'asleep', 'role': 'node', 'online': false},
      {'id': 'gateway-chat', 'role': 'chat'},
    ],
  };
  routes(gateway);
  await pumpApp(
    tester,
    gateway: gateway,
    width: width,
    height: height,
    location: '/settings/providers',
    saved: saved,
    web: web,
    links: links,
    overrides: [
      managementAccessProvider.overrideWith(() => _Granted(granted)),
      ...overrides,
    ],
  );
  return gateway;
}

String _line(WidgetTester tester, String node) => tester
    .widget<GroupedRow>(
      find.descendant(
        of: find.byKey(ValueKey('claude-code-node-$node')),
        matching: find.byType(GroupedRow),
      ),
    )
    .subtitle!;

int _asked(FakeGateway gateway, String node) =>
    gateway.sent('GET', '/api/claude-code/nodes/$node').length;

void main() {
  appTest('an older Gateway shows nothing and is asked nothing', (
    tester,
  ) async {
    final gateway = await _page(tester, (_) {});
    expect(find.text('Model providers and default model'), findsWidgets);
    expect(_section, findsNothing);
    expect(find.textContaining('Claude Code'), findsNothing);
    expect(gateway.sent('GET', '/api/claude-code'), isEmpty);
  });

  appTest('switched off, no node is asked; switching on asks each once', (
    tester,
  ) async {
    final gateway = await _page(
      tester,
      (g) => installClaudeCode(
        g,
        enabled: false,
        states: {'laptop': 'ready', 'server': 'not_signed_in'},
      ),
    );
    expect(find.text('Run Claude Code'), findsOneWidget);
    expect(
      find.text(
        'pirc starts the Claude Code you installed and signed in to on a '
        'node.',
      ),
      findsOneWidget,
    );
    expect(tester.widget<GroupedSwitchRow>(_switch).value, false);
    expect(_asked(gateway, 'laptop'), 0);

    await tester.tap(_switch);
    await tester.pumpAndSettle();
    expect(gateway.sent('PUT', '/api/claude-code').single.json, {
      'enabled': true,
    });
    expect(tester.widget<GroupedSwitchRow>(_switch).value, true);
    expect(_line(tester, 'laptop'), 'Ready on this node');
    expect(
      _line(tester, 'server'),
      'Open a terminal on this node and sign in there',
    );
    // An offline node is not asked, and the chat node runs no Work.
    expect(_line(tester, 'asleep'), 'This node is offline');
    expect(
      find.byKey(const ValueKey('claude-code-node-gateway-chat')),
      findsNothing,
    );
    expect(_asked(gateway, 'laptop'), 1);
    expect(_asked(gateway, 'asleep'), 0);

    // Nothing is read again until the owner asks.
    await tester.pump(const Duration(minutes: 5));
    expect(_asked(gateway, 'laptop'), 1);
    await tester.tap(find.byKey(const ValueKey('claude-code-check-laptop')));
    await tester.pumpAndSettle();
    expect(_asked(gateway, 'laptop'), 2);
    expect(_asked(gateway, 'server'), 1);
  });

  for (final (state, line) in [
    ('node_too_old', 'Update this node'),
    ('unsupported', 'Not supported on this node'),
    ('not_installed', 'Install Claude Code on this node'),
    ('too_old', 'Update Claude Code on this node'),
    ('something_new', 'Update the app to see this node\'s state'),
  ]) {
    appTest('a node that is $state says so', (tester) async {
      await _page(
        tester,
        (g) => installClaudeCode(g, states: {'laptop': state}),
      );
      expect(_line(tester, 'laptop'), line);
    });
  }

  appTest('a node that does not answer says so', (tester) async {
    await _page(
      tester,
      (g) => installClaudeCode(
        g,
        states: {
          'laptop': apiError(503, 'node_offline'),
          'server': apiError(504, 'node_timeout'),
        },
      ),
    );
    expect(_line(tester, 'laptop'), 'This node is offline');
    expect(_line(tester, 'server'), 'This node could not be checked');
  });

  appTest('a refused switch stays off and says so', (tester) async {
    final gateway = await _page(tester, (g) {
      installClaudeCode(g, enabled: false);
      g.json['PUT /api/claude-code'] = (_) => apiError(403, 'forbidden');
    });
    await tester.tap(_switch);
    await tester.pumpAndSettle();
    expect(tester.widget<GroupedSwitchRow>(_switch).value, false);
    expect(
      find.textContaining("did not accept this device's access"),
      findsOneWidget,
    );
    expect(gateway.sent('PUT', '/api/claude-code'), hasLength(1));
  });

  for (final (status, code, words) in [
    (403, 'forbidden', 'Ask for access again'),
    (500, 'node_error', 'could not write the setting to its disk'),
    (500, 'internal_error', 'The change could not be saved.'),
  ]) {
    appTest('a save that fails with $code says why, with its request ID', (
      tester,
    ) async {
      await _page(tester, (g) {
        installClaudeCode(g, enabled: false);
        g.json['PUT /api/claude-code'] = (_) => apiError(status, code);
      });
      await tester.tap(_switch);
      await tester.pumpAndSettle();
      final notice = tester.widget<PircInlineNotice>(
        find.byKey(const ValueKey('claude-code-save-error')),
      );
      expect(notice.text, contains(words));
      expect(notice.reference, startsWith('ID '));
    });
  }

  appTest('a switch that cannot be read is retried', (tester) async {
    var fail = true;
    await _page(tester, (g) {
      installClaudeCode(g);
      g.json['GET /api/claude-code'] = (_) =>
          fail ? apiError(500, 'node_error') : {'enabled': true};
    });
    expect(find.text('The switch could not be read.'), findsOneWidget);
    expect(tester.widget<GroupedSwitchRow>(_switch).onChanged, isNull);
    fail = false;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.text('The switch could not be read.'), findsNothing);
    expect(tester.widget<GroupedSwitchRow>(_switch).value, true);
  });

  appTest('without the providers grant there is only the access card', (
    tester,
  ) async {
    final gateway = await _page(tester, installClaudeCode, granted: const []);
    expect(_section, findsNothing);
    expect(gateway.sent('GET', '/api/claude-code'), isEmpty);
  });

  appTest('the terms open in the browser', (tester) async {
    final links = FakeAppLinks();
    await _page(tester, installClaudeCode, links: links);
    await tester.tap(find.byKey(const ValueKey('claude-code-terms')));
    await tester.pumpAndSettle();
    expect(links.opened.single.toString(), _terms);
  });

  appTest('the terms open in a tab on Web', (tester) async {
    final page = FakeWebPage();
    await _page(
      tester,
      installClaudeCode,
      web: true,
      overrides: [webPageProvider.overrideWithValue(page)],
    );
    await tester.tap(find.byKey(const ValueKey('claude-code-terms')));
    await tester.pumpAndSettle();
    expect(page.opened.single.toString(), _terms);
  });

  appTest('without a browser the terms address is shown', (tester) async {
    await _page(
      tester,
      installClaudeCode,
      links: FakeAppLinks(browserFails: true),
    );
    await tester.tap(find.byKey(const ValueKey('claude-code-terms')));
    await tester.pumpAndSettle();
    expect(find.textContaining(_terms), findsOneWidget);
  });

  appTest('the section reads in Traditional Chinese at 375', (tester) async {
    await _page(
      tester,
      (g) => installClaudeCode(g, states: {'laptop': 'too_old'}),
      width: 375,
      height: 800,
      saved: Saved(
        prefs: {
          PrefKeys.gatewayUrl: 'https://gateway.test/',
          PrefKeys.language: 'zh-TW',
        },
      ),
    );
    expect(find.text('執行 Claude Code'), findsOneWidget);
    expect(find.text('Anthropic 商業條款'), findsOneWidget);
    expect(_line(tester, 'laptop'), '請更新這台主機上的 Claude Code');
    expect(tester.takeException(), isNull);
  });
}
