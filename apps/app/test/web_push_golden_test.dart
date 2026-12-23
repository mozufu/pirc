@Tags(['golden'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/web_push_golden.dart';

/// The Web Push group in English; web_push_zh_golden_test.dart has it in
/// Traditional Chinese, which needs another system font.
void main() {
  for (final (image, width, mode) in [
    (WebPushImage.on, 375.0, ThemeMode.light),
    (WebPushImage.on, 375.0, ThemeMode.dark),
    (WebPushImage.on, 1300.0, ThemeMode.light),
    (WebPushImage.shared, 375.0, ThemeMode.light),
    (WebPushImage.blocked, 375.0, ThemeMode.dark),
  ]) {
    webPushGolden(image, width: width, mode: mode, language: 'en');
  }
}
