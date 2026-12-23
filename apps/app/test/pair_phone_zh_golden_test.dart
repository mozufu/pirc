@Tags(['golden'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/pair_phone_golden.dart';

/// The panel that pairs a phone, in Traditional Chinese.
void main() {
  for (final width in [375.0, 1300.0]) {
    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      pairPhoneGolden(
        PairPhoneImage.localhost,
        width: width,
        mode: mode,
        language: 'zh-TW',
      );
    }
  }
  for (final (image, width, mode) in [
    (PairPhoneImage.ready, 375.0, ThemeMode.light),
    (PairPhoneImage.http, 375.0, ThemeMode.dark),
    (PairPhoneImage.link, 375.0, ThemeMode.dark),
  ]) {
    pairPhoneGolden(image, width: width, mode: mode, language: 'zh-TW');
  }
}
