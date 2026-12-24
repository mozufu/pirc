import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_ui/pirc_ui.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/platform/notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/harness.dart';
import 'support/local_notifications_fixture.dart';

final _mac = TargetPlatformVariant.only(TargetPlatform.macOS);

Future<WaitingGateway> _page(
  WidgetTester tester, {
  required FakeLocalNotifications notifications,
}) async {
  final server = WaitingGateway()..notifications = notifications;
  await pumpApp(
    tester,
    gateway: server.gateway,
    notifications: notifications,
    location: '/settings/notifications',
    height: 1400,
  );
  await tester.pumpAndSettle();
  return server;
}

const _denied = 'macOS does not allow pirc to show notifications';
const _notAsked = 'pirc may not show notifications yet';
const _granted = 'pirc may show notifications';

void main() {
  appTest('before asking, the page offers to allow', (tester) async {
    final notifications = FakeLocalNotifications();
    await _page(tester, notifications: notifications);

    expect(find.text(_notAsked), findsOneWidget);
    expect(find.byKey(const Key('open-system-settings')), findsNothing);
    expect(notifications.asked, 0);

    await tester.tap(find.byKey(const Key('ask-permission')));
    await tester.pumpAndSettle();
    expect(notifications.asked, 1);
    expect(find.text(_granted), findsOneWidget);
    expect(find.byKey(const Key('ask-permission')), findsNothing);
  }, variant: _mac);

  appTest('denied, the page says how to change it in System Settings', (
    tester,
  ) async {
    final notifications = FakeLocalNotifications(canAsk: false);
    await _page(tester, notifications: notifications);

    expect(find.text(_denied), findsOneWidget);
    expect(find.textContaining('open System Settings'), findsOneWidget);
    expect(find.byKey(const Key('ask-permission')), findsNothing);
    await tester.tap(find.byKey(const Key('open-system-settings')));
    expect(notifications.settingsOpened, 1);

    // Changed there: the page follows when the app is in front again.
    notifications.granted = true;
    notifications.resume();
    await tester.pumpAndSettle();
    expect(find.text(_granted), findsOneWidget);
    expect(find.textContaining('open System Settings'), findsNothing);
  }, variant: _mac);

  appTest('granted, each category has a switch kept on this device', (
    tester,
  ) async {
    final server = await _page(
      tester,
      notifications: FakeLocalNotifications(granted: true),
    );
    expect(find.text(_granted), findsOneWidget);

    PircSwitch switchOf(String key) => tester.widget<PircSwitch>(
      find.descendant(
        of: find.byKey(Key(key)),
        matching: find.byType(PircSwitch),
      ),
    );
    expect(switchOf('local-needsYou').value, isTrue);
    expect(switchOf('local-missedRuns').value, isTrue);

    await tester.tap(find.byKey(const Key('local-missedRuns')));
    await tester.pumpAndSettle();
    expect(switchOf('local-missedRuns').value, isFalse);
    expect(switchOf('local-needsYou').value, isTrue);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool(PrefKeys.notifyMissedRuns), isFalse);
    expect(prefs.getBool(PrefKeys.notifyNeedsYou), isNull);
    // Nothing of it goes to the Gateway.
    expect(server.gateway.requests.where((r) => r.method != 'GET'), isEmpty);
  }, variant: _mac);

  appTest('the Gateway targets are other devices, with no phone settings', (
    tester,
  ) async {
    await _page(tester, notifications: FakeLocalNotifications(granted: true));

    expect(find.text('Push to phones and browsers'), findsOneWidget);
    expect(
      find.text('No phone or browser receives push notifications.'),
      findsOneWidget,
    );
    expect(find.byKey(const Key('push-switch')), findsNothing);
    expect(find.text('Lock screen'), findsNothing);
  }, variant: _mac);
}
