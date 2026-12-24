@Tags(['golden'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/local_notifications_golden.dart';

/// The macOS Notifications page in English;
/// local_notifications_zh_golden_test.dart has it in Traditional Chinese,
/// which needs another system font.
void main() {
  for (final (image, width, mode) in [
    (LocalNotificationsImage.granted, 375.0, ThemeMode.light),
    (LocalNotificationsImage.granted, 375.0, ThemeMode.dark),
    (LocalNotificationsImage.granted, 1300.0, ThemeMode.light),
    (LocalNotificationsImage.granted, 1300.0, ThemeMode.dark),
    (LocalNotificationsImage.ask, 375.0, ThemeMode.dark),
    (LocalNotificationsImage.denied, 375.0, ThemeMode.light),
  ]) {
    localNotificationsGolden(image, width: width, mode: mode, language: 'en');
  }
}
