import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/platform/notifications.dart';
import 'package:pirc_app/src/platform/push.dart';
import 'package:pirc_app/src/preferences.dart';

import 'support/harness.dart';

final _now = DateTime(2026, 11, 25, 9);

void main() {
  appTest('status card keeps its action at large text on a narrow window', (
    tester,
  ) async {
    final gateway = FakeGateway();
    gateway.json['GET /api/push'] = (_) => {
      'publicKey': 'KEY',
      'subscriptions': [
        {
          'id': 'push-phone',
          'kind': 'unifiedpush',
          'name': 'Pixel 9',
          'host': 'ntfy.sh',
          'createdAt': 1,
          'lastSuccessAt': DateTime(2026, 11, 25, 8, 53).millisecondsSinceEpoch,
          'failing': false,
          'levels': {
            'needs_you': 'immediate',
            'done': 'digest',
            'progress': 'off',
            'calendar': 'immediate',
          },
          'quietHours': null,
          'timeZone': 'UTC',
          'lockScreen': 'title',
          'digestAt': '18:00',
          'revision': 4,
        },
      ],
    };
    gateway.json['POST /api/push/test'] = (_) => {'delivered': 1};
    final container = await pumpApp(
      tester,
      gateway: gateway,
      location: '/settings/notifications',
      width: 320,
      height: 1400,
      push: FakePush(
        current: const PushStatus(
          PushState.on,
          distributor: 'io.heckel.ntfy',
          subscriptionId: 'push-phone',
          timeZone: 'UTC',
        ),
      ),
      notifications: FakeNotifications(),
      overrides: [clockProvider.overrideWithValue(() => _now)],
    );
    container.read(textScaleProvider.notifier).select(1.3);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    final button = find.byKey(const Key('send-test'));
    expect(button, findsOneWidget);
    final rect = tester.getRect(button);
    expect(rect.left, greaterThanOrEqualTo(0));
    expect(rect.right, lessThanOrEqualTo(320));
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(gateway.sent('POST', '/api/push/test'), hasLength(1));
    expect(find.text('Sent to 1 targets.'), findsOneWidget);
  });
}
