// The Diagnostics group in Traditional Chinese, with the open confirmation.
@Tags(['golden'])
library;

import 'package:flutter_test/flutter_test.dart';

import 'support/diagnostics_goldens.dart';

void main() {
  for (final width in [375.0, 1300.0]) {
    diagnosticsGolden(
      'diagnostics_${width.toInt()}_zh-TW',
      width: width,
      language: 'zh-TW',
    );
  }
  diagnosticsGolden(
    'diagnostics_clear_375_zh-TW',
    width: 375,
    language: 'zh-TW',
    state: DiagnosticsPageState.confirm,
  );
}
