@Tags(['golden'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/token_unreadable_golden.dart';

/// The unreadable sign-in page in English;
/// token_unreadable_zh_golden_test.dart has it in Traditional Chinese, which
/// needs another system font.
void main() {
  for (final width in [375.0, 1300.0]) {
    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      tokenUnreadableGolden(width: width, mode: mode, language: 'en');
    }
  }
  tokenUnreadableGolden(
    width: 375,
    mode: ThemeMode.light,
    language: 'en',
    platform: TargetPlatform.android,
    again: true,
  );
}
