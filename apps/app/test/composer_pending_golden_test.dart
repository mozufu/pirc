// The Work composer's messages that may not have arrived.
@Tags(['golden'])
library;

import 'package:flutter_test/flutter_test.dart';

import 'support/composer_pending_goldens.dart';

void main() {
  composerPendingGolden('composer_pending_375_light', width: 375);
  composerPendingGolden('composer_pending_375_dark', width: 375, dark: true);
  composerPendingGolden('composer_pending_1300_light', width: 1300);
  composerPendingGolden(
    'composer_pending_restore_375_light',
    width: 375,
    draft: false,
  );
}
