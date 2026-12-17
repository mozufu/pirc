@Tags(['golden'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_ui/pirc_ui.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/platform/notifications.dart';
import 'package:pirc_app/src/platform/push.dart';
import 'package:pirc_app/src/preferences.dart';

import 'support/fonts.dart';
import 'support/harness.dart';

final _now = DateTime(2026, 11, 25, 9);
FakeGateway _notificationsGateway() {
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
        'quietHours': {'start': '23:00', 'end': '07:30'},
        'timeZone': 'Asia/Taipei',
        'lockScreen': 'title',
        'digestAt': '18:00',
        'revision': 4,
      },
    ],
  };
  return gateway;
}

Future<void> _openNotifications(
  WidgetTester tester, {
  required Brightness brightness,
  String? language,
}) async {
  final container = await pumpApp(
    tester,
    gateway: _notificationsGateway(),
    location: '/settings/notifications',
    width: 375,
    height: 812,
    reduceMotion: true,
    push: FakePush(
      current: const PushStatus(
        PushState.on,
        distributor: 'io.heckel.ntfy',
        subscriptionId: 'push-phone',
        timeZone: 'Asia/Taipei',
      ),
    ),
    notifications: FakeNotifications(),
    overrides: [clockProvider.overrideWithValue(() => _now)],
  );
  container
      .read(themeModeProvider.notifier)
      .select(brightness == Brightness.dark ? ThemeMode.dark : ThemeMode.light);
  if (language != null) {
    container.read(languageProvider.notifier).select(language);
  }
  await tester.pumpAndSettle();
  final button = find.byKey(const Key('digest-at'));
  await tester.scrollUntilVisible(
    button,
    160,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
  await tester.tap(button);
  await tester.pumpAndSettle();
  expect(find.byType(PircTimePickerDialog), findsOneWidget);
}

void main() {
  for (final brightness in Brightness.values) {
    final mode = brightness.name;
    appTest('opened notification time picker, $mode', (tester) async {
      await tester.runAsync(loadGoldenFonts);
      await _openNotifications(tester, brightness: brightness);
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile(
          'goldens/overlays_notifications_time_picker_375_$mode.png',
        ),
      );
    });

    appTest('opened notification time picker in Traditional Chinese, $mode', (
      tester,
    ) async {
      await tester.runAsync(loadGoldenFonts);
      await _openNotifications(
        tester,
        brightness: brightness,
        language: 'zh-TW',
      );
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile(
          'goldens/overlays_notifications_time_picker_zh_375_$mode.png',
        ),
      );
    });
  }
}
