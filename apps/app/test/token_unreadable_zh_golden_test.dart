@Tags(['golden'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/token_unreadable_golden.dart';

/// The unreadable sign-in page in Traditional Chinese.
void main() {
  for (final width in [375.0, 1300.0]) {
    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      tokenUnreadableGolden(width: width, mode: mode, language: 'zh-TW');
    }
  }
  tokenUnreadableGolden(
    width: 375,
    mode: ThemeMode.dark,
    language: 'zh-TW',
    platform: TargetPlatform.android,
    again: true,
  );
}
