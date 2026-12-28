@Tags(['golden'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart' show Tags;

import 'support/project_notes_goldens.dart';

void main() {
  projectNotesGoldens('en');
  projectNotesSharedGolden('en', 1300, ThemeMode.dark);
}
