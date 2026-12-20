@Tags(['golden'])
library;

import 'package:flutter_test/flutter_test.dart';

import 'support/work_conversation_goldens.dart';

// Keep the CJK face in a separate test isolate from the Latin goldens.
void main() => runWorkConversationGoldens(chinese: true);
