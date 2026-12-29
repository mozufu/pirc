// What Settings -> Notifications says follows the present state, and a tab
// acts only for its own account.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/cache/other_tabs.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/platform/web_push.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/harness.dart';
import 'support/web_push_fixture.dart';

const _switch = Key('web-push-switch');
final _gone = find.textContaining('The Gateway no longer has this browser');
final _unsure = find.textContaining('Not sure the Gateway got');

bool _isOn(WidgetTester tester) =>
    tester.widget<GroupedSwitchRow>(find.byKey(_switch)).value;

/// The other tabs of the browser.
class _Tabs {
  final _changes = StreamController<String?>.broadcast();

  /// Another tab saves [record], or removes it.
  Future<void> save(Map<String, Object?>? record) async {
    final prefs = await SharedPreferences.getInstance();
    if (record == null) {
      await prefs.remove(PrefKeys.webPush);
    } else {
      await prefs.setString(PrefKeys.webPush, jsonEncode(record));
    }
    _changes.add(PrefKeys.webPush);
  }
}

Future<_Tabs> _open(
  WidgetTester tester,
  PushGateway server,
  FakeWebPush browser, {
  Saved? saved,
}) async {
  final tabs = _Tabs();
  addTearDown(tabs._changes.close);
  await pumpApp(
    tester,
    gateway: server.gateway,
    web: true,
    location: '/settings/notifications',
    height: 2400,
    saved: saved,
    overrides: [
      webPushPlatformProvider.overrideWithValue(browser),
      otherTabChangesProvider.overrideWithValue(tabs._changes.stream),
    ],
  );
  return tabs;
}

FakeWebPush _browser([WebPushSubscription? current]) =>
    FakeWebPush(permission: WebPushPermission.granted, current: current);

PushGateway _server(List<String> ids) => PushGateway(
  targets: [for (final id in ids) webTarget(id, timeZone: 'Asia/Taipei')],
);

/// Holds the reads of the list back while [holding]; [waiting] completes them.
class _LateList {
  _LateList(PushGateway server) {
    final answer = server.gateway.json.remove('GET /api/push')!;
    server.gateway.routes.insert(0, (request) async {
      if (request.method != 'GET' || request.path != '/api/push') return null;
      if (holding) {
        final gate = Completer<void>();
        waiting.add(gate);
        await gate.future;
      }
      final value = answer(request);
      return value is ApiResponse ? value : reply(200, value);
    });
  }

  var holding = false;
  final waiting = <Completer<void>>[];
}

/// The tab comes back to the front.
Future<void> _comeBack(WidgetTester tester) async {
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  await tester.pumpAndSettle();
}

Future<void> _run(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 20));
  }
}

void main() {
  appTest('turned on in another tab, it never says the Gateway lost it', (
    tester,
  ) async {
    final server = _server([]);
    final browser = _browser();
    final list = _LateList(server);
    final tabs = await _open(tester, server, browser);
    expect(_isOn(tester), isFalse);

    server.targets.add(webTarget('push-new', timeZone: 'Asia/Taipei'));
    browser.current = held();
    list.holding = true;
    await tabs.save({
      'account': 'ana',
      'id': 'push-new',
      'endpoint': browser.current!.endpoint,
    });
    await _run(tester);
    expect(list.waiting, isNotEmpty, reason: 'the list is read again');
    expect(_gone, findsNothing);

    list.holding = false;
    for (final gate in list.waiting) {
      gate.complete();
    }
    await tester.pumpAndSettle();
    expect(_isOn(tester), isTrue);
    expect(_gone, findsNothing);
  });

  appTest('a read of the list that failed does not say the Gateway lost it', (
    tester,
  ) async {
    final server = _server([]);
    final browser = _browser();
    final tabs = await _open(tester, server, browser);

    browser.current = held();
    server.refuseList = apiError(500, 'internal');
    await tabs.save({
      'account': 'ana',
      'id': 'push-new',
      'endpoint': browser.current!.endpoint,
    });
    await tester.pumpAndSettle();
    expect(_gone, findsNothing);
  });

  appTest('"Not sure" goes once another tab has confirmed it', (tester) async {
    final server = _server([])..postFails = const TransportException('lost');
    final browser = _browser();
    final tabs = await _open(tester, server, browser);
    await tester.tap(find.byKey(_switch));
    await tester.pumpAndSettle();
    expect(_unsure, findsOneWidget);

    server.targets.add(webTarget('push-1', timeZone: 'Asia/Taipei'));
    await tabs.save({
      'account': 'ana',
      'id': 'push-1',
      'endpoint': browser.current!.endpoint,
    });
    await tester.pumpAndSettle();
    expect(_unsure, findsNothing);
    expect(_isOn(tester), isTrue);
  });

  appTest('the time zone is sent again when it changed', (tester) async {
    final server = _server(['push-this']);
    final browser = _browser(held());
    await _open(tester, server, browser, saved: subscribed());
    final patch = ('PATCH', '/api/push/subscriptions/push-this');
    expect(server.gateway.sent(patch.$1, patch.$2), isEmpty);

    browser.timeZone = 'Europe/Berlin';
    await _comeBack(tester);
    expect(server.gateway.sent(patch.$1, patch.$2).single.json, {
      'revision': 1,
      'timeZone': 'Europe/Berlin',
    });
    expect(find.textContaining('Europe/Berlin'), findsOneWidget);
  });

  const levels = {
    'needs_you': 'immediate',
    'done': 'off',
    'progress': 'digest',
    'calendar': 'immediate',
  };
  const quiet = {'start': '23:00', 'end': '07:30'};

  PushGateway withSettings() {
    final server = _server(['push-this']);
    server.targets.single.addAll({
      'levels': levels,
      'quietHours': quiet,
      'digestAt': '07:45',
      'revision': 4,
    });
    server.endpoints['push-this'] = held().endpoint;
    return server;
  }

  void expectSettings(PushGateway server) {
    final target = server.targets.single;
    expect(target['id'], isNot('push-this'));
    expect(target['levels'], levels);
    expect(target['quietHours'], quiet);
    expect(target['digestAt'], '07:45');
    expect(target['timeZone'], 'Asia/Taipei');
  }

  for (final away in [false, true]) {
    appTest('off and on keeps the settings, Gateway away at off: $away', (
      tester,
    ) async {
      final server = withSettings();
      final browser = _browser(held());
      await _open(tester, server, browser, saved: subscribed());
      if (away) server.deleteFails = const TransportException('down');
      await tester.tap(find.byKey(_switch));
      await tester.pumpAndSettle();
      expect(browser.current, isNull);
      server.deleteFails = null;
      browser.endpoint = 'https://push.example.test/second';
      await tester.tap(find.byKey(_switch));
      await tester.pumpAndSettle();
      expectSettings(server);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(PrefKeys.webPushSettings), isNull);
    });
  }

  appTest('turning on does not depend on reading the old settings', (
    tester,
  ) async {
    final server = withSettings();
    // The browser dropped its subscription and the list cannot be read.
    final browser = _browser();
    await _open(tester, server, browser, saved: subscribed());
    server.refuseList = apiError(500, 'internal');
    browser.endpoint = 'https://push.example.test/second';
    await tester.tap(find.byKey(_switch));
    await tester.pumpAndSettle();
    expect(browser.current, isNotNull);
    expect(server.posts, hasLength(1));
  });

  appTest('a new Gateway key keeps the settings', (tester) async {
    final server = withSettings()..publicKey = 'BNew';
    final browser = _browser(held());
    await _open(tester, server, browser, saved: subscribed());
    browser.endpoint = 'https://push.example.test/second';
    await tester.tap(find.byKey(const ValueKey('web-push-again-action')));
    await tester.pumpAndSettle();
    expectSettings(server);
  });

  // This tab is signed in as ana; since it was opened, bob has signed in and
  // turned notifications on in another tab.
  for (final turnOn in [false, true]) {
    appTest('an old tab leaves the other account on, switch tapped: $turnOn', (
      tester,
    ) async {
      final server = _server(['push-this']);
      final browser = _browser(held());
      final tabs = await _open(tester, server, browser, saved: subscribed());
      server
        ..refuseList = apiError(409, 'account_changed')
        ..postFails = apiError(409, 'account_changed');
      await tabs.save({
        'account': 'bob',
        'id': 'push-bob',
        'endpoint': browser.current!.endpoint,
      });
      await tester.pumpAndSettle();
      expect(_isOn(tester), isFalse, reason: "bob's is not this tab's");
      if (turnOn) {
        await tester.tap(find.byKey(_switch));
      } else {
        await _comeBack(tester);
      }
      await tester.pumpAndSettle();

      expect(browser.current, isNotNull);
      expect(browser.calls, isNot(contains('unsubscribe')));
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(PrefKeys.webPush), contains('push-bob'));
      expect(server.removals, isEmpty);
    });
  }
}
