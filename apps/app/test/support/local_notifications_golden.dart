import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/platform/notifications.dart';
import 'package:pirc_app/src/preferences.dart';

import 'fonts.dart';
import 'harness.dart';
import 'local_notifications_fixture.dart';

/// What macOS says about the permission.
enum LocalNotificationsImage { granted, ask, denied }

/// Settings → Notifications of the macOS app. There is no design mock: the
/// groups are the page's own (the permission row of the Android page, shared
/// switch rows under "Categories", the push targets list). The window is
/// taller than usual so that the whole page is in the image.
void localNotificationsGolden(
  LocalNotificationsImage image, {
  required double width,
  required ThemeMode mode,
  required String language,
}) {
  final name =
      'mac_notifications_${image.name}_${width.toInt()}_${mode.name}'
      '${language == 'en' ? '' : '_zh'}';
  appTest(
    name.replaceAll('_', ' '),
    (tester) async {
      await tester.runAsync(
        () => language == 'en'
            ? loadGoldenFonts()
            : loadGoldenFonts(textFont: cjkGoldenFont),
      );
      final server = WaitingGateway()
        ..notifications = FakeLocalNotifications(
          granted: image == LocalNotificationsImage.granted,
          canAsk: image == LocalNotificationsImage.ask,
        );
      server.targets.add({
        'id': 'push-phone',
        'kind': 'unifiedpush',
        'name': 'Pixel 8',
        'revision': 1,
      });
      final container = await pumpApp(
        tester,
        gateway: server.gateway,
        notifications: server.notifications,
        width: width,
        height: width < 600 ? 1000 : 900,
        location: '/settings/notifications',
        saved: Saved(
          prefs: {
            PrefKeys.gatewayUrl: 'https://gateway.test/',
            PrefKeys.language: language,
            PrefKeys.notifyMissedRuns: image != LocalNotificationsImage.ask,
          },
        ),
        reduceMotion: true,
      );
      container.read(themeModeProvider.notifier).select(mode);
      await tester.pumpAndSettle();
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/$name.png'),
      );
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );
}
