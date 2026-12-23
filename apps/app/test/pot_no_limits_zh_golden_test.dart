@Tags(['golden'])
library;

import 'package:flutter_test/flutter_test.dart';

import 'support/fonts.dart';
import 'support/pot_no_limits_goldens.dart';

// A file of its own: its default font has the Chinese glyphs.
void main() => noLimitsGoldens('zh-TW', textFont: cjkGoldenFont);
