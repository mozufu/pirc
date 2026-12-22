@Tags(['golden'])
library;

import 'package:flutter_test/flutter_test.dart' show Tags;

import 'support/fonts.dart';
import 'support/project_checks_goldens.dart';

// A file of its own: its default font has the Chinese glyphs.
void main() => projectChecksGoldens('zh-TW', textFont: cjkGoldenFont);
