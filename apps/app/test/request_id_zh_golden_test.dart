// The request ID in Traditional Chinese. A test file loads one default font,
// so this is apart from the English images.
@Tags(['golden'])
library;

import 'package:flutter_test/flutter_test.dart';

import 'support/request_id_goldens.dart';

void main() {
  for (final screen in ErrorScreen.values) {
    requestIdGolden(
      'request_id_${screen.name}_375_zh-TW',
      screen: screen,
      width: 375,
      language: 'zh-TW',
    );
  }
}
