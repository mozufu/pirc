// A picture and a file waiting to be sent, in Traditional Chinese.
@Tags(['golden'])
library;

import 'package:flutter_test/flutter_test.dart';

import 'support/attachment_goldens.dart';

void main() {
  for (final work in [true, false]) {
    for (final width in [375.0, 1300.0]) {
      for (final dark in [false, true]) {
        attachmentsGolden(work: work, width: width, dark: dark);
      }
    }
  }
}
