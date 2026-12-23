import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/connection.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/notifications/web_push_controller.dart';
import 'package:pirc_app/src/platform/web_push.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/harness.dart';
import 'support/web_push_fixture.dart';

const _switch = Key('web-push-switch');
const _sharedTile = ValueKey('shared-computer');

Future<ProviderContainer> _open(
  WidgetTester tester,
  PushGateway server,
  FakeWebPush browser, {
  Saved? saved,
  String location = '/settings/notifications',
}) => pumpApp(
  tester,
  gateway: server.gateway,
  web: true,
  location: location,
  height: 2400,
  saved: saved,
  overrides: [webPushPlatformProvider.overrideWithValue(browser)],
);

/// A browser that turned push on, and the Gateway that lists it.
(PushGateway, FakeWebPush) _on({List<Map<String, Object?>>? others}) {
  final server = PushGateway(
    targets: [
      webTarget('push-this', timeZone: 'Asia/Taipei'),
      ...?others,
    ],
  );
  server.endpoints['push-this'] = 'https://push.example.test/first';
  final browser = FakeWebPush(
    permission: WebPushPermission.granted,
    current: held(),
  );
  return (server, browser);
}

GroupedSwitchRow _row(WidgetTester tester) =>
    tester.widget<GroupedSwitchRow>(find.byKey(_switch));

Future<void> _tapSwitch(WidgetTester tester) async {
  await tester.tap(find.byKey(_switch));
  await tester.pumpAndSettle();
}

Future<String?> _record() async =>
    (await SharedPreferences.getInstance()).getString(PrefKeys.webPush);

/// The tab comes back to the front, as after a visit to another page.
Future<void> _resume(WidgetTester tester) async {
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  await tester.pumpAndSettle();
}

void main() {
  group('turning on', () {
    appTest('asks the browser first, then registers it at the Gateway', (
      tester,
    ) async {
      final server = PushGateway();
      final browser = FakeWebPush();
      await _open(tester, server, browser);
      expect(find.text('This browser gets no notifications'), findsOneWidget);
      expect(_row(tester).value, isFalse);
      final before = server.gateway.requests.length;

      // Inside the tap: the permission is asked before anything is awaited.
      _row(tester).onChanged!(true);
      expect(browser.calls, ['requestPermission']);
      expect(server.gateway.requests.length, before);
      await tester.pumpAndSettle();

      expect(browser.calls, [
        'requestPermission',
        'workerReady',
        'subscribe BKey',
      ]);
      expect(server.posts.single, {
        'endpoint': 'https://push.example.test/first',
        'keys': {'p256dh': 'p256dh', 'auth': 'auth'},
        'kind': 'web',
        'name': 'Firefox · Linux',
      });
      // Quiet hours and the summary are read in the browser's zone.
      expect(
        server.gateway
            .sent('PATCH', '/api/push/subscriptions/push-1')
            .single
            .json,
        {'revision': 1, 'timeZone': 'Asia/Taipei'},
      );
      expect(_row(tester).value, isTrue);
      expect(find.text('This browser gets notifications'), findsOneWidget);
      expect(await _record(), contains('"id":"push-1"'));
      // In the list as this browser with its push service, with its
      // preferences and no lock screen.
      expect(find.text('This browser · push.example.test'), findsOneWidget);
      expect(find.text('Needs you'), findsOneWidget);
      expect(find.text('Quiet hours'), findsWidgets);
      expect(find.text('Times are in Asia/Taipei.'), findsOneWidget);
      expect(find.text('Lock screen'), findsNothing);
      expect(find.text('Send a test'), findsOneWidget);
    });

    appTest('uses the name the user gave this browser', (tester) async {
      final server = PushGateway();
      await _open(
        tester,
        server,
        FakeWebPush(permission: WebPushPermission.granted),
        saved: Saved(prefs: {PrefKeys.clientName: 'Kitchen laptop'}),
      );
      await _tapSwitch(tester);
      expect(server.posts.single['name'], 'Kitchen laptop');
    });

    appTest('two taps start one attempt', (tester) async {
      final server = PushGateway();
      final browser = FakeWebPush()..asking = Completer<WebPushPermission>();
      await _open(tester, server, browser);
      final tap = _row(tester).onChanged!;
      tap(true);
      tap(true);
      await tester.pump();
      expect(
        find.text('Waiting for your answer to the browser…'),
        findsOneWidget,
      );
      expect(_row(tester).onChanged, isNull);
      browser.asking!.complete(WebPushPermission.granted);
      await tester.pumpAndSettle();
      expect(
        browser.calls.where((c) => c == 'requestPermission'),
        hasLength(1),
      );
      expect(server.posts, hasLength(1));
    });

    appTest('a question closed without an answer can be asked again', (
      tester,
    ) async {
      final browser = FakeWebPush(answer: WebPushPermission.undecided);
      await _open(tester, PushGateway(), browser);
      await _tapSwitch(tester);
      expect(
        find.textContaining('Notifications were not allowed.'),
        findsOneWidget,
      );
      browser.answer = WebPushPermission.granted;
      await tester.tap(find.byKey(const ValueKey('web-push-failure-action')));
      await tester.pumpAndSettle();
      expect(_row(tester).value, isTrue);
      expect(find.byKey(const ValueKey('web-push-failure')), findsNothing);
    });

    appTest('a browser that never answers is given up on, in words', (
      tester,
    ) async {
      final browser = FakeWebPush()..asking = Completer<WebPushPermission>();
      final server = PushGateway();
      await _open(tester, server, browser);
      await tester.tap(find.byKey(_switch));
      await tester.pump();
      await tester.pump(webPushAskLimit);
      await tester.pumpAndSettle();
      expect(
        find.textContaining('The browser did not answer.'),
        findsOneWidget,
      );
      expect(_row(tester).onChanged, isNotNull);
      expect(server.posts, isEmpty);
    });

    appTest('without the service worker it says so instead of waiting', (
      tester,
    ) async {
      final browser = FakeWebPush()..worker = Completer<void>();
      await _open(tester, PushGateway(), browser);
      await tester.tap(find.byKey(_switch));
      await tester.pump();
      await tester.pump(webPushWorkerLimit);
      await tester.pumpAndSettle();
      expect(find.textContaining('background service'), findsOneWidget);
      expect(browser.calls, isNot(contains('subscribe BKey')));
      expect(await _record(), isNull);
    });

    appTest('a push service that refuses is said, and nothing is kept', (
      tester,
    ) async {
      final browser = FakeWebPush()..refuse = StateError('AbortError');
      final server = PushGateway();
      await _open(tester, server, browser);
      await _tapSwitch(tester);
      expect(
        find.textContaining('could not register with its push service'),
        findsOneWidget,
      );
      expect(_row(tester).value, isFalse);
      expect(server.posts, isEmpty);
      expect(await _record(), isNull);
      browser.refuse = null;
      await tester.tap(find.byKey(const ValueKey('web-push-failure-action')));
      await tester.pumpAndSettle();
      expect(_row(tester).value, isTrue);
    });

    appTest('a push service that never answers is given up on', (tester) async {
      final browser = FakeWebPush()..subscribing = Completer<void>();
      await _open(tester, PushGateway(), browser);
      await tester.tap(find.byKey(_switch));
      await tester.pump();
      await tester.pump(webPushBrowserLimit);
      await tester.pumpAndSettle();
      expect(
        find.textContaining('could not register with its push service'),
        findsOneWidget,
      );
      expect(_row(tester).onChanged, isNotNull);
    });

    appTest('a Gateway that refuses ends the browser subscription', (
      tester,
    ) async {
      final server = PushGateway()..postFails = apiError(400, 'invalid_input');
      final browser = FakeWebPush();
      await _open(tester, server, browser);
      await _tapSwitch(tester);
      expect(
        find.textContaining('did not accept this browser'),
        findsOneWidget,
      );
      expect(browser.current, isNull);
      expect(await _record(), isNull);
    });

    appTest('a lost answer is not called on, and trying again confirms it', (
      tester,
    ) async {
      final server = PushGateway()
        ..postFails = const TransportException('lost');
      final browser = FakeWebPush();
      await _open(tester, server, browser);
      await _tapSwitch(tester);
      expect(find.textContaining('Not sure the Gateway got'), findsOneWidget);
      expect(_row(tester).value, isFalse);
      expect(browser.current, isNotNull);
      server.postFails = null;
      await tester.tap(find.byKey(const ValueKey('web-push-failure-action')));
      await tester.pumpAndSettle();
      expect(_row(tester).value, isTrue);
      expect(await _record(), contains('"id":"push-1"'));
    });

    appTest('a refused permission is blocked: only the browser can undo it', (
      tester,
    ) async {
      final browser = FakeWebPush(answer: WebPushPermission.denied);
      final server = PushGateway();
      await _open(tester, server, browser);
      await _tapSwitch(tester);
      expect(find.textContaining('blocks notifications'), findsOneWidget);
      expect(_row(tester).onChanged, isNull);
      expect(server.posts, isEmpty);
      // Allowed again in the browser's settings.
      browser.permission = WebPushPermission.undecided;
      await tester.tap(find.byKey(const ValueKey('web-push-blocked-action')));
      await tester.pumpAndSettle();
      expect(find.textContaining('blocks notifications'), findsNothing);
      expect(_row(tester).onChanged, isNotNull);
    });

    appTest('choosing a shared computer meanwhile leaves push off', (
      tester,
    ) async {
      final browser = FakeWebPush()..asking = Completer<WebPushPermission>();
      final server = PushGateway();
      final app = await _open(tester, server, browser);
      await tester.tap(find.byKey(_switch));
      await tester.pump();
      (await SharedPreferences.getInstance()).setBool(
        PrefKeys.sharedComputer,
        true,
      );
      browser.asking!.complete(WebPushPermission.granted);
      await tester.pumpAndSettle();
      expect(browser.current, isNull);
      expect(server.posts, isEmpty);
      expect(app.read(webPushProvider).busy, isNull);
      expect(await _record(), isNull);
    });

    appTest('a sign-in that ends meanwhile leaves push off', (tester) async {
      final browser = FakeWebPush()..subscribing = Completer<void>();
      final server = PushGateway();
      final app = await _open(tester, server, browser);
      await tester.tap(find.byKey(_switch));
      await tester.pump();
      app
          .read(connectionProvider.notifier)
          .report(const PairingRequired('Signed out'));
      await tester.pump();
      browser.subscribing!.complete();
      await tester.pumpAndSettle();
      expect(browser.current, isNull);
      expect(server.posts, isEmpty);
      expect(await _record(), isNull);
    });
  });

  group('turning off', () {
    appTest('ends the browser side, then tells the Gateway', (tester) async {
      final (server, browser) = _on();
      await _open(tester, server, browser, saved: subscribed());
      expect(_row(tester).value, isTrue);
      await _tapSwitch(tester);
      expect(browser.current, isNull);
      expect(server.removals.single, {'id': 'push-this'});
      expect(_row(tester).value, isFalse);
      expect(await _record(), isNull);
      expect(find.byKey(const ValueKey('web-push-still-listed')), findsNothing);
    });

    appTest('without the Gateway the browser still ends, and it says so', (
      tester,
    ) async {
      final (server, browser) = _on();
      await _open(tester, server, browser, saved: subscribed());
      server.deleteFails = const TransportException('down');
      await _tapSwitch(tester);
      expect(browser.current, isNull);
      expect(_row(tester).value, isFalse);
      expect(
        find.textContaining('the Gateway could not be told'),
        findsOneWidget,
      );
      // Told once it can be.
      server.deleteFails = null;
      await _resume(tester);
      expect(server.targets, isEmpty);
      expect(find.byKey(const ValueKey('web-push-still-listed')), findsNothing);
    });

    appTest('a browser that keeps the subscription says so', (tester) async {
      final (server, browser) = _on();
      await _open(tester, server, browser, saved: subscribed());
      browser.stuck = true;
      await _tapSwitch(tester);
      expect(
        find.textContaining('could not turn notifications off'),
        findsOneWidget,
      );
      expect(_row(tester).value, isTrue);
      expect(server.removals, isEmpty);
      browser.stuck = false;
      await tester.tap(find.byKey(const ValueKey('web-push-failure-action')));
      await tester.pumpAndSettle();
      expect(_row(tester).value, isFalse);
    });

    appTest('removing this browser from the list turns it off here too', (
      tester,
    ) async {
      final (server, browser) = _on(
        others: [webTarget('push-other', name: 'Safari · iPhone')],
      );
      await _open(tester, server, browser, saved: subscribed());
      // One of the two targets is this browser; its preferences are shown.
      expect(find.text('This browser · push.example.test'), findsOneWidget);
      expect(find.text('Safari · iPhone'), findsOneWidget);
      expect(find.text('push.example.test'), findsOneWidget);
      expect(find.text('Times are in Asia/Taipei.'), findsOneWidget);
      await tester.tap(find.text('Remove').first);
      await tester.pumpAndSettle();
      expect(browser.current, isNull);
      expect(server.targets.map((t) => t['id']), ['push-other']);
      expect(_row(tester).value, isFalse);
    });

    appTest('removing another browser leaves this one on', (tester) async {
      final (server, browser) = _on(
        others: [webTarget('push-other', name: 'Safari · iPhone')],
      );
      await _open(tester, server, browser, saved: subscribed());
      await tester.tap(find.text('Remove').last);
      await tester.pumpAndSettle();
      expect(browser.current, isNotNull);
      expect(server.targets.map((t) => t['id']), ['push-this']);
      expect(_row(tester).value, isTrue);
    });
  });

  group('what the browser and the Gateway say', () {
    appTest('a dropped subscription is removed there and can be made again', (
      tester,
    ) async {
      final (server, browser) = _on();
      browser.current = null;
      await _open(tester, server, browser, saved: subscribed());
      expect(
        find.textContaining('The browser dropped this subscription.'),
        findsOneWidget,
      );
      expect(server.removals.single, {'id': 'push-this'});
      expect(_row(tester).value, isFalse);
      browser.endpoint = 'https://push.example.test/second';
      await tester.tap(find.byKey(const ValueKey('web-push-again-action')));
      await tester.pumpAndSettle();
      expect(_row(tester).value, isTrue);
      expect(server.targets.single['id'], 'push-1');
    });

    appTest('a new endpoint is sent to the Gateway without a tap', (
      tester,
    ) async {
      final (server, browser) = _on();
      browser.current = held(endpoint: 'https://push.example.test/rotated');
      await _open(tester, server, browser, saved: subscribed());
      expect(
        server.posts.single['endpoint'],
        'https://push.example.test/rotated',
      );
      expect(server.removals.single, {'id': 'push-this'});
      expect(server.targets.single['id'], 'push-1');
      expect(_row(tester).value, isTrue);
      expect(browser.calls, isEmpty);
    });

    appTest('a new Gateway key asks to turn on again', (tester) async {
      final (server, browser) = _on();
      server.publicKey = 'BNewKey';
      await _open(tester, server, browser, saved: subscribed());
      expect(find.textContaining('push key changed'), findsOneWidget);
      expect(server.removals.single, {'id': 'push-this'});
      browser.endpoint = 'https://push.example.test/second';
      await tester.tap(find.byKey(const ValueKey('web-push-again-action')));
      await tester.pumpAndSettle();
      expect(browser.current!.serverKey, 'BNewKey');
      expect(_row(tester).value, isTrue);
    });

    appTest('a browser the Gateway no longer has is not added unasked', (
      tester,
    ) async {
      final (server, browser) = _on();
      server.targets.clear();
      server.endpoints.clear();
      await _open(tester, server, browser, saved: subscribed());
      expect(
        find.textContaining('The Gateway no longer has this browser.'),
        findsOneWidget,
      );
      expect(server.posts, isEmpty);
      expect(_row(tester).value, isFalse);
      await tester.tap(find.byKey(const ValueKey('web-push-again-action')));
      await tester.pumpAndSettle();
      expect(_row(tester).value, isTrue);
    });

    appTest('a permission taken back ends the subscription on both sides', (
      tester,
    ) async {
      final (server, browser) = _on();
      await _open(tester, server, browser, saved: subscribed());
      browser.permission = WebPushPermission.denied;
      await _resume(tester);
      expect(find.textContaining('blocks notifications'), findsOneWidget);
      expect(browser.current, isNull);
      expect(server.targets, isEmpty);
      expect(await _record(), isNull);
    });

    appTest('a subscription nobody here asked for is ended', (tester) async {
      final browser = FakeWebPush(
        permission: WebPushPermission.granted,
        current: held(),
      );
      final server = PushGateway();
      await _open(tester, server, browser);
      expect(browser.current, isNull);
      expect(server.posts, isEmpty);
      expect(_row(tester).value, isFalse);
    });
  });

  group('when the account or the sign-in ends', () {
    appTest('sign-out ends the subscription and clears what was shown', (
      tester,
    ) async {
      final (server, browser) = _on();
      final app = await _open(tester, server, browser, saved: subscribed());
      server.refuseList = apiError(401, 'unauthenticated');
      await _resume(tester);
      expect(app.read(connectionProvider).phase, ConnectionPhase.signedOut);
      expect(browser.current, isNull);
      expect(browser.cleared, 1);
      expect(await _record(), isNull);
    });

    appTest('another account at the start ends the one that left', (
      tester,
    ) async {
      final (server, browser) = _on();
      await _open(
        tester,
        server,
        browser,
        saved: subscribed(account: 'bob'),
        location: '/chat',
      );
      expect(browser.current, isNull);
      expect(browser.cleared, 1);
      // Only that account could remove its entry.
      expect(server.removals, isEmpty);
      expect(await _record(), isNull);
    });

    appTest('another account in a tab that stayed open is noticed', (
      tester,
    ) async {
      final (server, browser) = _on();
      await _open(
        tester,
        server,
        browser,
        saved: subscribed(),
        location: '/chat',
      );
      expect(browser.current, isNotNull);
      server.refuseList = apiError(409, 'account_changed');
      await _resume(tester);
      expect(browser.current, isNull);
      expect(browser.cleared, 1);
      expect(server.removals, isEmpty);
      expect(await _record(), isNull);
    });
  });

  group('a shared computer', () {
    appTest('cannot turn push on, and the page says why', (tester) async {
      final browser = FakeWebPush();
      await _open(
        tester,
        PushGateway(),
        browser,
        saved: Saved(prefs: {PrefKeys.sharedComputer: true}),
      );
      expect(find.textContaining('Off on a shared computer'), findsOneWidget);
      expect(_row(tester).onChanged, isNull);
      expect(browser.calls, isEmpty);
    });

    appTest('choosing it ends push here and at the Gateway', (tester) async {
      final (server, browser) = _on();
      await _open(
        tester,
        server,
        browser,
        saved: subscribed(),
        location: '/settings/account',
      );
      await tester.tap(find.byKey(_sharedTile));
      await tester.pumpAndSettle();
      expect(browser.current, isNull);
      expect(browser.cleared, 1);
      expect(server.removals.single, {'id': 'push-this'});
      expect(await _record(), isNull);
      expect(
        find.byKey(const ValueKey('shared-computer-still-listed')),
        findsNothing,
      );
    });

    appTest('chosen without the Gateway, it says the Gateway still lists it', (
      tester,
    ) async {
      final (server, browser) = _on();
      server.gateway.sendError = const TransportException('down');
      await _open(
        tester,
        server,
        browser,
        saved: subscribed(),
        location: '/settings/account',
      );
      await tester.tap(find.byKey(_sharedTile));
      await tester.pumpAndSettle();
      expect(browser.current, isNull);
      expect(
        find.byKey(const ValueKey('shared-computer-still-listed')),
        findsOneWidget,
      );
      expect(await _record(), isNull);
    });

    appTest('chosen on the sign-in page, the same words are there', (
      tester,
    ) async {
      final (server, browser) = _on();
      await _open(tester, server, browser, saved: subscribed());
      server.refuseList = apiError(401, 'unauthenticated');
      await _resume(tester);
      // Signing out ended the browser's side already.
      expect(browser.current, isNull);
      await tester.tap(find.byKey(_sharedTile));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('shared-computer-still-listed')),
        findsOneWidget,
      );
    });

    appTest('a subscription left from before is ended at the start', (
      tester,
    ) async {
      final (server, browser) = _on();
      await _open(
        tester,
        server,
        browser,
        saved: subscribed(shared: true),
        location: '/chat',
      );
      expect(browser.current, isNull);
      expect(await _record(), isNull);
    });
  });

  group('a browser without Web Push', () {
    for (final (support, words) in [
      (WebPushSupport.insecure, 'Notifications need https.'),
      (WebPushSupport.needsHomeScreen, 'added to the Home Screen'),
      (WebPushSupport.unsupported, 'does not support Web Push'),
    ]) {
      appTest('says why: ${support.name}', (tester) async {
        final browser = FakeWebPush(support: support);
        await _open(tester, PushGateway(), browser);
        expect(find.textContaining(words), findsOneWidget);
        expect(_row(tester).onChanged, isNull);
      });
    }

    test('is told apart by what it says about itself', () {
      const iphone =
          'Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) '
          'AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 '
          'Mobile/15E148 Safari/604.1';
      const ipad =
          'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) '
          'AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 '
          'Safari/605.1.15';
      WebPushSupport of(
        String agent, {
        bool secure = true,
        bool apis = false,
        int touch = 5,
        bool standalone = false,
      }) => webPushSupportOf(
        secure: secure,
        hasApis: apis,
        userAgent: agent,
        maxTouchPoints: touch,
        standalone: standalone,
      );
      expect(of(iphone), WebPushSupport.needsHomeScreen);
      expect(of(ipad), WebPushSupport.needsHomeScreen);
      expect(of(ipad, touch: 0), WebPushSupport.unsupported);
      expect(of(iphone, standalone: true), WebPushSupport.unsupported);
      expect(
        of(iphone, apis: true, standalone: true),
        WebPushSupport.supported,
      );
      expect(of(iphone, secure: false), WebPushSupport.insecure);
    });

    test('names a browser by its browser and system only', () {
      for (final (agent, touch, name) in [
        (
          'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
              '(KHTML, like Gecko) Chrome/140.0 Safari/537.36 Edg/140.0',
          0,
          'Edge · Windows',
        ),
        (
          'Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36 (KHTML, '
              'like Gecko) Chrome/140.0 Mobile Safari/537.36',
          5,
          'Chrome · Android',
        ),
        (
          'Mozilla/5.0 (X11; Linux x86_64; rv:143.0) Gecko/20100101 '
              'Firefox/143.0',
          0,
          'Firefox · Linux',
        ),
        (
          'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) '
              'AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 '
              'Safari/605.1.15',
          0,
          'Safari · macOS',
        ),
        // Added to the Home Screen, iOS drops "Safari".
        (
          'Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) '
              'AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148',
          5,
          'Safari · iPhone',
        ),
        ('Something else', 0, 'Browser'),
      ]) {
        expect(browserDeviceName(agent, touch), name, reason: agent);
      }
    });
  });
}
