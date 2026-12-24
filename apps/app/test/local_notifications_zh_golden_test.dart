@Tags(['golden'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/local_notifications_golden.dart';

/// The macOS Notifications page in Traditional Chinese.
void main() {
  for (final (image, width, mode) in [
    (LocalNotificationsImage.granted, 375.0, ThemeMode.light),
    (LocalNotificationsImage.granted, 375.0, ThemeMode.dark),
    (LocalNotificationsImage.granted, 1300.0, ThemeMode.light),
    (LocalNotificationsImage.granted, 1300.0, ThemeMode.dark),
    (LocalNotificationsImage.ask, 375.0, ThemeMode.light),
    (LocalNotificationsImage.denied, 375.0, ThemeMode.dark),
  ]) {
    localNotificationsGolden(
      image,
      width: width,
      mode: mode,
      language: 'zh-TW',
    );
  }
}
