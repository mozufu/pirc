// The "Not sure it arrived" note above the chat composer, in Traditional
// Chinese.
@Tags(['golden'])
library;

import 'package:flutter_test/flutter_test.dart';

import 'support/chat_uncertain_goldens.dart';

void main() {
  chatUncertainGolden(
    'chat_uncertain_375_zh-TW',
    width: 375,
    language: 'zh-TW',
  );
}
