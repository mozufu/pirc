@Tags(['golden'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/web_push_golden.dart';

/// The Web Push group in Traditional Chinese.
void main() {
  for (final (image, mode) in [
    (WebPushImage.on, ThemeMode.light),
    (WebPushImage.on, ThemeMode.dark),
    (WebPushImage.shared, ThemeMode.light),
    (WebPushImage.blocked, ThemeMode.dark),
  ]) {
    webPushGolden(image, width: 375, mode: mode, language: 'zh-TW');
  }
}
