import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_app/src/settings/settings_widgets.dart';

import 'support/harness.dart';
import 'support/work_fixtures.dart';

Saved _chinese() => Saved(
  prefs: {
    PrefKeys.gatewayUrl: 'https://gateway.test/',
    PrefKeys.language: 'zh-TW',
  },
);

FakeGateway _deviceErrorGateway() {
  final gateway = FakeGateway();
  gateway.json['GET /api/device'] = (_) => apiError(500, 'internal');
  return gateway;
}

void main() {
  appTest('This device errors share the grouped settings error row and retry', (
    tester,
  ) async {
    final gateway = _deviceErrorGateway();
    final container = await pumpApp(
      tester,
      gateway: gateway,
      location: '/settings/device',
      width: 320,
      height: 900,
      saved: _chinese(),
      overrides: [clockProvider.overrideWithValue(() => fixedNow)],
    );
    container.read(textScaleProvider.notifier).select(1.3);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    expect(find.byKey(const Key('pairing-end-warning')), findsNothing);
    expect(find.byType(SettingsErrorRow), findsOneWidget);
    expect(find.text('無法載入列表。'), findsOneWidget);
    final retry = find.widgetWithText(TextButton, '重試');
    expect(retry, findsOneWidget);
    final retryRect = tester.getRect(retry);
    expect(retryRect.right, lessThanOrEqualTo(288));
    expect(retryRect.left, greaterThan(160));

    gateway.json['GET /api/device'] = (_) => {
      'device': {
        'id': 'd1',
        'name': 'Pixel 9',
        'createdAt': 1000,
        'expiresAt': 2000,
        'lastUsedAt': 1500,
      },
    };
    await tester.tap(retry);
    await tester.pumpAndSettle();
    expect(find.byType(SettingsErrorRow), findsNothing);
    expect(find.byKey(const Key('this-device-name')), findsOneWidget);
  });
}
