@Tags(['golden'])
library;

import 'package:flutter_test/flutter_test.dart';

import 'support/fonts.dart';
import 'support/pot_forms_goldens.dart';

// A file of its own: its default font has the Chinese glyphs.
void main() => potFormsGoldens('zh-TW', textFont: cjkGoldenFont);
