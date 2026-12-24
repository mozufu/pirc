@Tags(['golden'])
library;

import 'package:flutter_test/flutter_test.dart';

import 'support/fonts.dart';
import 'support/scripts_note_goldens.dart';

// Keep the CJK face in a separate test isolate from the Latin goldens.
void main() => scriptsNoteGoldens(language: 'zh-TW', font: cjkGoldenFont);
