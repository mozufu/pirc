// Turning Web Push on again replaces the entry the Gateway
// had. The new subscription and the removal of the old entry are two requests,
// and each can fail on its own.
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
const _again = ValueKey('web-push-again-action');
const _refused = 'The Gateway did not accept this browser. Try again.';
const _unsure =
    "Not sure the Gateway got this browser's subscription. Try again.";

Future<void> _open(
  WidgetTester tester,
  PushGateway server,
  FakeWebPush browser,
) => pumpApp(
  tester,
  gateway: server.gateway,
  web: true,
  location: '/settings/notifications',
  height: 2400,
  saved: subscribed(),
  overrides: [webPushPlatformProvider.overrideWithValue(browser)],
);

bool _isOn(WidgetTester tester) =>
    tester.widget<GroupedSwitchRow>(find.byKey(_switch)).value;

Future<Map?> _record() async {
  final saved = (await SharedPreferences.getInstance()).getString(
    PrefKeys.webPush,
  );
  return saved == null ? null : jsonDecode(saved) as Map;
}

void main() {
  // The entry of this browser was removed from another device: the page says so
  // and offers "Turn on again". The Gateway confirms the new entry (201 with
  // its ID); then only the removal of the old ID differs between the cases.
  for (final (name, removal) in [
    ('works', null),
    ('answers 503', apiError(503, 'unavailable')),
    ('gets no answer', const TransportException('connection lost')),
  ]) {
    appTest('a confirmed subscription stays when removing the old entry $name', (
      tester,
    ) async {
      final server = PushGateway();
      final browser = FakeWebPush(
        permission: WebPushPermission.granted,
        current: held(),
      );
      await _open(tester, server, browser);
      expect(
        find.text(
          'The Gateway no longer has this browser. Turn notifications on '
          'again.',
        ),
        findsOneWidget,
      );
      server.deleteFails = removal;
      await tester.tap(find.byKey(_again));
      await tester.pumpAndSettle();

      // What both cases have in common: the Gateway confirmed the subscription.
      expect(server.posts, hasLength(1));
      expect(server.targets.single['id'], 'push-1');
      expect(server.removals, [
        {'id': 'push-this'},
      ]);

      expect(
        browser.current?.endpoint,
        server.endpoints['push-1'],
        reason: 'the browser keeps the subscription the Gateway sends to',
      );
      expect(browser.calls, isNot(contains('unsubscribe')));
      expect((await _record())?['id'], 'push-1');
      expect(_isOn(tester), isTrue);
      expect(find.text(_refused), findsNothing);
      expect(find.text(_unsure), findsNothing);
    });
  }

  // A registration the Gateway does refuse is taken back: the words are right
  // here, and nothing stays behind.
  appTest('a refused subscription is taken back', (tester) async {
    final server = PushGateway()..postFails = apiError(503, 'unavailable');
    final browser = FakeWebPush(
      permission: WebPushPermission.granted,
      current: held(),
    );
    await _open(tester, server, browser);
    await tester.tap(find.byKey(_again));
    await tester.pumpAndSettle();
    expect(server.targets, isEmpty);
    expect(browser.current, isNull);
    expect(_isOn(tester), isFalse);
    expect(find.text(_refused), findsOneWidget);
  });
}
