// The Work composer's messages that may not have arrived, in Traditional
// Chinese.
@Tags(['golden'])
library;

import 'package:flutter_test/flutter_test.dart';

import 'support/composer_pending_goldens.dart';

void main() {
  composerPendingGolden(
    'composer_pending_375_zh-TW',
    width: 375,
    language: 'zh-TW',
  );
}
