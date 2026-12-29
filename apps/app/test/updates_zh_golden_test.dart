@Tags(['golden'])
library;

import 'package:flutter_test/flutter_test.dart';

import 'support/fonts.dart';
import 'support/updates_goldens.dart';

// A file of its own: its default font has the Chinese glyphs.
void main() {
  updatesGoldens('zh-TW', textFont: cjkGoldenFont);
  reloadGoldens('zh-TW', dark: true, textFont: cjkGoldenFont);
  securityGoldens('zh-TW', textFont: cjkGoldenFont);
  macReleaseGoldens('zh-TW', textFont: cjkGoldenFont);
  hostGoldens('zh-TW', textFont: cjkGoldenFont);
  heldSendGoldens('zh-TW', textFont: cjkGoldenFont);
}
