import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/platform/notifications.dart';
import 'package:pirc_app/src/platform/push.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'fonts.dart';
import 'harness.dart';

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

/// Opened notification time picker goldens at phone width in [language].
/// Pass [cjkGoldenFont] as [textFont] in a file of its own so the default
/// family has Chinese glyphs.
void timePickerGoldens(String language, {String? textFont}) {
  for (final brightness in Brightness.values) {
    final mode = brightness.name;
    appTest('opened notification time picker $language, $mode', (tester) async {
      await tester.runAsync(
        () => textFont == null
            ? loadGoldenFonts()
            : loadGoldenFonts(textFont: textFont),
      );
      await _openNotifications(
        tester,
        brightness: brightness,
        language: language == 'zh-TW' ? 'zh-TW' : null,
      );
      final suffix = language == 'zh-TW' ? '_zh_375' : '_375';
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile(
          'goldens/overlays_notifications_time_picker${suffix}_$mode.png',
        ),
      );
    });
  }
}
