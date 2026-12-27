// The composer dock's waiting and not-sent messages, in Traditional Chinese.
@Tags(['golden'])
library;

import 'package:flutter_test/flutter_test.dart';

import 'support/queue_dock_goldens.dart';

void main() {
  queueDockGolden('queue_dock_zh_375_light', width: 375, language: 'zh-TW');
  queueDockGolden(
    'queue_dock_not_sent_zh_1300_light',
    width: 1300,
    language: 'zh-TW',
    notSent: true,
  );
}
