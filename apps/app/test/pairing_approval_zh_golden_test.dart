@Tags(['golden'])
library;

import 'package:flutter_test/flutter_test.dart' show Tags;

import 'support/fonts.dart';
import 'support/pairing_approval_goldens.dart';

// A file of its own: its default font has the Chinese glyphs.
void main() => pairingApprovalGoldens('zh-TW', const [
  'source',
  'unknown_source',
  'replaced',
], textFont: cjkGoldenFont);
