import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/platform/links.dart';
import 'package:pirc_app/src/settings/management_access.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/antigravity.dart';
import 'support/harness.dart';

final _section = find.byKey(const ValueKey('antigravity-section'));
final _switch = find.byKey(const ValueKey('antigravity-switch'));
final _dialog = find.byKey(const ValueKey('antigravity-risk'));
final _turnOn = find.byKey(const ValueKey('antigravity-turn-on'));
final _accept = find.byKey(const ValueKey('antigravity-accept'));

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
  AppLinks? links,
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
    links: links,
    overrides: [
      managementAccessProvider.overrideWith(
        () => _Granted(const ['providers']),
      ),
    ],
  );
  return gateway;
}

String _line(WidgetTester tester, String node) => tester
    .widget<GroupedRow>(
      find.descendant(
        of: find.byKey(ValueKey('antigravity-node-$node')),
        matching: find.byType(GroupedRow),
      ),
    )
    .subtitle!;

int _asked(FakeGateway gateway, String node) =>
    gateway.sent('GET', '/api/antigravity/nodes/$node').length;

Future<void> _show(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
}

void main() {
  appTest('an older Gateway shows nothing and is asked nothing', (
    tester,
  ) async {
    final gateway = await _page(tester, (_) {});
    expect(_section, findsNothing);
    expect(find.textContaining('Antigravity'), findsNothing);
    expect(gateway.sent('GET', '/api/antigravity'), isEmpty);
  });

  appTest('switching on needs the notice read and its box ticked', (
    tester,
  ) async {
    final gateway = await _page(
      tester,
      (g) => installAntigravity(
        g,
        enabled: false,
        states: {'laptop': 'ready', 'server': signedOutNode('server')},
      ),
    );
    await _show(tester, _switch);
    expect(tester.widget<GroupedSwitchRow>(_switch).value, false);
    await tester.tap(_switch);
    await tester.pumpAndSettle();
    expect(_dialog, findsOneWidget);
    expect(
      find.textContaining('suspended, possibly by mistake'),
      findsOneWidget,
    );
    expect(find.text('I understand and accept this risk'), findsOneWidget);
    expect(tester.widget<FilledButton>(_turnOn).onPressed, isNull);

    // Cancelled: nothing is sent and no node is asked.
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(gateway.sent('PUT', '/api/antigravity'), isEmpty);
    expect(tester.widget<GroupedSwitchRow>(_switch).value, false);
    expect(_asked(gateway, 'laptop'), 0);

    await tester.tap(_switch);
    await tester.pumpAndSettle();
    // The box starts empty again.
    expect(tester.widget<FilledButton>(_turnOn).onPressed, isNull);
    await tester.tap(_accept);
    await tester.pumpAndSettle();
    await tester.tap(_turnOn);
    await tester.pumpAndSettle();
    expect(gateway.sent('PUT', '/api/antigravity').single.json, {
      'enabled': true,
      'noticeVersion': 1,
    });
    expect(tester.widget<GroupedSwitchRow>(_switch).value, true);
    expect(_line(tester, 'laptop'), 'Ready on this node');
    expect(_line(tester, 'server'), 'Not signed in on this node · 1.6.4');
    expect(_line(tester, 'asleep'), 'This node is offline');
    expect(_asked(gateway, 'asleep'), 0);

    // Nothing is read again until the owner asks.
    await tester.pump(const Duration(minutes: 5));
    expect(_asked(gateway, 'laptop'), 1);
    await _show(tester, find.byKey(const ValueKey('antigravity-check-laptop')));
    await tester.tap(find.byKey(const ValueKey('antigravity-check-laptop')));
    await tester.pumpAndSettle();
    expect(_asked(gateway, 'laptop'), 2);
    expect(_asked(gateway, 'server'), 1);

    // Off needs no notice.
    await _show(tester, _switch);
    await tester.tap(_switch);
    await tester.pumpAndSettle();
    expect(_dialog, findsNothing);
    expect(gateway.sent('PUT', '/api/antigravity').last.json, {
      'enabled': false,
    });
  });

  appTest('the sign-in command of a node is copied as sent', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    final node = signedOutNode('server');
    await _page(
      tester,
      (g) => installAntigravity(g, states: {'laptop': 'ready', 'server': node}),
    );
    final notice = find.byKey(const ValueKey('antigravity-sign-in-server'));
    await _show(tester, notice);
    expect(
      find.descendant(
        of: notice,
        matching: find.textContaining('as the account ana'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: notice,
        matching: find.textContaining(node['signInCommand']! as String),
      ),
      findsOneWidget,
    );
    await tester.tap(find.descendant(of: notice, matching: find.text('Copy')));
    await tester.pumpAndSettle();
    expect(copied, node['signInCommand']);
    // A ready node has none.
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('antigravity-sign-in-laptop')),
        matching: find.byType(PircInlineNotice),
      ),
      findsNothing,
    );
  });

  for (final (state, line) in [
    ('node_too_old', 'Update this node'),
    ('unsupported', 'Not supported on this node'),
    ('not_installed', 'Install the Antigravity CLI on this node'),
    ('too_old', 'Update the Antigravity CLI on this node'),
    ('not_signed_in', 'Not signed in on this node'),
    ('could_not_check', 'The sign-in could not be checked. Try again later.'),
    ('something_new', 'Update the app to see this node\'s state'),
  ]) {
    appTest('a node that is $state says so', (tester) async {
      await _page(
        tester,
        (g) => installAntigravity(g, states: {'laptop': state}),
      );
      expect(_line(tester, 'laptop'), line);
    });
  }

  appTest('a newer notice than the app has cannot be accepted here', (
    tester,
  ) async {
    await _page(
      tester,
      (g) => installAntigravity(g, enabled: false, noticeVersion: 2),
    );
    expect(tester.widget<GroupedSwitchRow>(_switch).onChanged, isNull);
    expect(find.text('Update the app to switch this on.'), findsOneWidget);
  });

  appTest('a refused switch stays off and says so', (tester) async {
    await _page(tester, (g) {
      installAntigravity(g, enabled: false);
      g.json['PUT /api/antigravity'] = (_) => apiError(403, 'forbidden');
    });
    await _show(tester, _switch);
    await tester.tap(_switch);
    await tester.pumpAndSettle();
    await tester.tap(_accept);
    await tester.pumpAndSettle();
    await tester.tap(_turnOn);
    await tester.pumpAndSettle();
    expect(tester.widget<GroupedSwitchRow>(_switch).value, false);
    expect(
      find.textContaining("did not accept this device's access"),
      findsOneWidget,
    );
  });

  for (final (status, code, words) in [
    (409, 'antigravity_notice_required', 'the notice has changed'),
    (500, 'node_error', 'could not write the setting to its disk'),
  ]) {
    appTest('a save that fails with $code says why, with its request ID', (
      tester,
    ) async {
      await _page(tester, (g) {
        installAntigravity(g, enabled: false);
        g.json['PUT /api/antigravity'] = (_) => apiError(status, code);
      });
      await _show(tester, _switch);
      await tester.tap(_switch);
      await tester.pumpAndSettle();
      await tester.tap(_accept);
      await tester.pumpAndSettle();
      await tester.tap(_turnOn);
      await tester.pumpAndSettle();
      final notice = tester.widget<PircInlineNotice>(
        find.byKey(const ValueKey('antigravity-save-error')),
      );
      expect(notice.text, contains(words));
      expect(notice.reference, startsWith('ID '));
    });
  }

  appTest('the terms open in the browser', (tester) async {
    final links = FakeAppLinks();
    await _page(tester, installAntigravity, links: links);
    final row = find.byKey(const ValueKey('antigravity-terms'));
    await _show(tester, row);
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(links.opened.single.toString(), 'https://antigravity.google/terms');
  });

  appTest('the section and the notice read in Traditional Chinese at 375', (
    tester,
  ) async {
    await _page(
      tester,
      (g) => installAntigravity(g, enabled: false),
      width: 375,
      height: 800,
      saved: Saved(
        prefs: {
          PrefKeys.gatewayUrl: 'https://gateway.test/',
          PrefKeys.language: 'zh-TW',
        },
      ),
    );
    await _show(tester, _switch);
    expect(find.text('執行 Antigravity'), findsOneWidget);
    await tester.tap(_switch);
    await tester.pumpAndSettle();
    expect(find.textContaining('可能是誤判'), findsOneWidget);
    expect(find.text('我了解並接受這個風險'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
