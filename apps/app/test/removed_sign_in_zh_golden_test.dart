@Tags(['golden'])
library;

import 'package:flutter_test/flutter_test.dart';

import 'support/fonts.dart';
import 'support/removed_sign_in_goldens.dart';

// A file of its own: its default font has the Chinese glyphs.
void main() => removedSignInGoldens('zh-TW', textFont: cjkGoldenFont);
