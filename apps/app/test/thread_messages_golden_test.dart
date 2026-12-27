@Tags(['golden'])
library;

import 'package:flutter_test/flutter_test.dart';

import 'support/thread_message_goldens.dart';

void main() => runThreadMessageGoldens(chinese: false);
