// The composer dock's waiting and not-sent messages.
@Tags(['golden'])
library;

import 'package:flutter_test/flutter_test.dart';

import 'support/queue_dock_goldens.dart';

void main() {
  queueDockGolden('queue_dock_375_light', width: 375);
  queueDockGolden('queue_dock_1300_dark', width: 1300, dark: true);
  queueDockGolden(
    'queue_dock_not_sent_375_dark',
    width: 375,
    dark: true,
    notSent: true,
  );
}
