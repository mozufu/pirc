// The answer to turning push on was lost. The app sends the subscription
// again by itself when the tab comes back, and the page offers Retry at the
// same time. Both name the same endpoint, so the Gateway answers both with the
// same entry, and removals wait until they are done.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/platform/web_push.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/harness.dart';
import 'support/web_push_fixture.dart';

const _switch = Key('web-push-switch');
const _retry = ValueKey('web-push-failure-action');

bool _isOn(WidgetTester tester) =>
    tester.widget<GroupedSwitchRow>(find.byKey(_switch)).value;

Future<Map?> _record() async {
  final saved = (await SharedPreferences.getInstance()).getString(
    PrefKeys.webPush,
  );
  return saved == null ? null : jsonDecode(saved) as Map;
}

/// Holds back answers of the Gateway. The Gateway has acted; only its answer is
/// late.
class _LateAnswers {
  _LateAnswers(PushGateway server, this.method, this.path) {
    final act = server.gateway.routes.single;
    server.gateway.routes.insert(0, (request) async {
      if (request.method != method || request.path != path) return null;
      final answer = await act(request);
      if (!holding) return answer;
      final gate = Completer<void>();
      waiting.add(gate);
      await gate.future;
      return answer;
    });
  }

  final String method;
  final String path;
  var holding = false;
  final waiting = <Completer<void>>[];
}

/// A page where turning push on got no answer: the browser holds the
/// subscription, and nothing here has the Gateway's ID for it.
Future<(PushGateway, FakeWebPush, _LateAnswers)> _unconfirmed(
  WidgetTester tester,
) async {
  final server = PushGateway();
  final browser = FakeWebPush(
    permission: WebPushPermission.granted,
    // The Gateway's own zone, so no request about the zone is part of this.
    timeZone: 'UTC',
  );
  final posts = _LateAnswers(server, 'POST', '/api/push/subscriptions');
  await pumpApp(
    tester,
    gateway: server.gateway,
    web: true,
    location: '/settings/notifications',
    height: 2400,
    overrides: [webPushPlatformProvider.overrideWithValue(browser)],
  );
  server.postFails = const TransportException('connection lost');
  await tester.tap(find.byKey(_switch));
  await tester.pumpAndSettle();
  server.postFails = null;
  expect(find.byKey(_retry), findsOneWidget);
  expect(_unsure, findsOneWidget);
  expect(browser.current, isNotNull);
  expect((await _record())?['id'], isNull);
  return (server, browser, posts);
}

/// Lets everything run that does not wait for a held answer.
Future<void> _run(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 20));
  }
}

final _unsure = find.text(
  "Not sure the Gateway got this browser's subscription. Try again.",
);

void _comeBack(WidgetTester tester) {
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
}

void main() {
  appTest('Retry pressed while the app already sends it keeps the entry', (
    tester,
  ) async {
    final (server, browser, posts) = await _unconfirmed(tester);
    posts.holding = true;
    _comeBack(tester);
    await _run(tester);
    expect(posts.waiting, hasLength(1), reason: 'the app sends it by itself');

    await tester.tap(find.byKey(_retry));
    await _run(tester);
    expect(posts.waiting, hasLength(1), reason: 'one at a time');

    posts.waiting[0].complete();
    await _run(tester);
    expect(posts.waiting, hasLength(2), reason: 'then Retry sends it again');
    posts.waiting[1].complete();
    await tester.pumpAndSettle();

    expect(browser.current, isNotNull);
    expect((await _record())?['id'], 'push-1');
    expect(
      server.endpoints['push-1'],
      browser.current!.endpoint,
      reason: 'the Gateway still has the entry it confirmed twice',
    );
    expect(server.removals, isEmpty);
    expect(_isOn(tester), isTrue);
  });

  // The same two steps, one after the other.
  appTest('Retry pressed before the app sends it keeps the entry', (
    tester,
  ) async {
    final (server, browser, _) = await _unconfirmed(tester);
    await tester.tap(find.byKey(_retry));
    await tester.pumpAndSettle();
    _comeBack(tester);
    await tester.pumpAndSettle();
    expect(server.endpoints['push-1'], browser.current!.endpoint);
    expect(server.removals, isEmpty);
    expect(_isOn(tester), isTrue);
    expect(_unsure, findsNothing);
  });

  // What the page says once the app has confirmed the subscription by itself.
  appTest('the failure goes when the app has confirmed the subscription', (
    tester,
  ) async {
    final (server, _, _) = await _unconfirmed(tester);
    _comeBack(tester);
    await tester.pumpAndSettle();
    expect(server.targets.single['id'], 'push-1');
    expect((await _record())?['id'], 'push-1');
    expect(_isOn(tester), isTrue);
    expect(_unsure, findsNothing);
  });

  appTest('a removal that failed is kept until done, after a reload too', (
    tester,
  ) async {
    final server = PushGateway(targets: [webTarget('push-this')])
      ..deleteFails = const TransportException('down');
    final browser = FakeWebPush(
      permission: WebPushPermission.granted,
      current: held(),
    );
    await pumpApp(
      tester,
      gateway: server.gateway,
      web: true,
      location: '/settings/notifications',
      height: 2400,
      saved: subscribed(),
      overrides: [webPushPlatformProvider.overrideWithValue(browser)],
    );
    await tester.tap(find.byKey(_switch));
    await tester.pumpAndSettle();
    expect(server.targets.single['id'], 'push-this');
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(PrefKeys.webPushRemovals), contains('push-this'));

    server.deleteFails = null;
    _comeBack(tester);
    await tester.pumpAndSettle();
    expect(server.targets, isEmpty);
    expect(prefs.getString(PrefKeys.webPushRemovals), isNull);
  });

  appTest('a queued removal never removes the current entry', (tester) async {
    final server = PushGateway(targets: [webTarget('push-this')]);
    final browser = FakeWebPush(
      permission: WebPushPermission.granted,
      current: held(),
    );
    final saved = subscribed();
    await pumpApp(
      tester,
      gateway: server.gateway,
      web: true,
      location: '/settings/notifications',
      height: 2400,
      saved: Saved(
        prefs: {
          ...saved.prefs,
          PrefKeys.webPushRemovals: jsonEncode([
            {'account': 'ana', 'id': 'push-this'},
          ]),
        },
      ),
      overrides: [webPushPlatformProvider.overrideWithValue(browser)],
    );
    expect(server.removals, isEmpty);
    expect(_isOn(tester), isTrue);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(PrefKeys.webPushRemovals), isNull);
  });
}
