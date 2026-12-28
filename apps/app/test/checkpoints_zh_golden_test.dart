@Tags(['golden'])
library;

import 'package:flutter_test/flutter_test.dart';

import 'support/checkpoints_goldens.dart';

// Keep the CJK face in a separate test isolate from the Latin goldens.
void main() => runCheckpointsGoldens(chinese: true);
