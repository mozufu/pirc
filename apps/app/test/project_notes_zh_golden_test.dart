@Tags(['golden'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart' show Tags;

import 'support/fonts.dart';
import 'support/project_notes_goldens.dart';

// A file of its own: its default font has the Chinese glyphs.
void main() {
  projectNotesGoldens('zh-TW', textFont: cjkGoldenFont);
  projectNotesSharedGolden(
    'zh-TW',
    375,
    ThemeMode.light,
    textFont: cjkGoldenFont,
  );
}
