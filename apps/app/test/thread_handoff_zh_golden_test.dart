@Tags(['golden'])
library;

import 'package:flutter_test/flutter_test.dart';

import 'support/thread_handoff_goldens.dart';

void main() => runHandoffGoldens(chinese: true);
