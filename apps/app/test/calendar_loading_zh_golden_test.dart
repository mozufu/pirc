@Tags(['golden'])
library;

import 'package:flutter_test/flutter_test.dart';

import 'support/calendar_loading_goldens.dart';

// Keep the CJK face in a separate test isolate from the Latin goldens.
void main() => runCalendarLoadingGoldens(chinese: true);
