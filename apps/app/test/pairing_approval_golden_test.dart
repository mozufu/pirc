@Tags(['golden'])
library;

import 'package:flutter_test/flutter_test.dart' show Tags;

import 'support/pairing_approval_goldens.dart';

void main() =>
    pairingApprovalGoldens('en', const ['unknown_source', 'replaced']);
