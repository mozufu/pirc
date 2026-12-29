// The warnings of the macOS app speak of this Mac.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/rotation.dart';
import 'package:pirc_app/src/platform/notifications.dart';
import 'package:pirc_client/pirc_client.dart';

import 'support/harness.dart';
import 'support/local_notifications_fixture.dart';

final _mac = TargetPlatformVariant.only(TargetPlatform.macOS);

void main() {
  appTest('a test push whose answer was lost names no phone', (tester) async {
    final notifications = FakeLocalNotifications(granted: true);
    final server = WaitingGateway()..notifications = notifications;
    server.targets.add({
      'id': 'push-phone',
      'kind': 'unifiedpush',
      'name': 'Pixel 9',
      'levels': <String, String>{},
      'revision': 1,
    });
    server.gateway.json['POST /api/push/test'] = (_) =>
        throw const TransportException('lost');
    await pumpApp(
      tester,
      gateway: server.gateway,
      notifications: notifications,
      location: '/settings/notifications',
      height: 2000,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Send a test'));
    await tester.pumpAndSettle();
    expect(find.textContaining('this Mac receives no push'), findsOneWidget);
    expect(find.textContaining('this phone'), findsNothing);
  }, variant: _mac);

  appTest('the warning that pairing ends names this Mac', (tester) async {
    await pumpApp(
      tester,
      gateway: FakeGateway(),
      location: '/settings/device',
      height: 2000,
      overrides: [
        pairingEndWarningProvider.overrideWithValue(DateTime(2027, 1, 2)),
      ],
    );
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Open pirc on this Mac before then'),
      findsWidgets,
    );
    expect(find.textContaining('this phone before then'), findsNothing);
  }, variant: _mac);
}
