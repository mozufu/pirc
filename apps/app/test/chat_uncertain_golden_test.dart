// The "Not sure it arrived" note above the chat composer.
@Tags(['golden'])
library;

import 'package:flutter_test/flutter_test.dart';

import 'support/chat_uncertain_goldens.dart';

void main() {
  chatUncertainGolden('chat_uncertain_375_light', width: 375);
  chatUncertainGolden('chat_uncertain_375_dark', width: 375, dark: true);
  chatUncertainGolden('chat_uncertain_1300_light', width: 1300);
}
