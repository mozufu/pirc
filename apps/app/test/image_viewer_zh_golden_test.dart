// A picture waiting to be sent on the whole screen, in Traditional Chinese.
@Tags(['golden'])
library;

import 'package:flutter_test/flutter_test.dart';

import 'support/attachment_goldens.dart';

void main() {
  attachmentsGolden(work: true, width: 375, dark: false, viewer: true);
}
