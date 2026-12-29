@Tags(['golden'])
library;

import 'package:flutter_test/flutter_test.dart';

import 'support/updates_goldens.dart';

void main() {
  updatesGoldens('en');
  reloadGoldens('en', dark: false);
  securityGoldens('en');
  macReleaseGoldens('en');
  hostGoldens('en');
  heldSendGoldens('en');
}
