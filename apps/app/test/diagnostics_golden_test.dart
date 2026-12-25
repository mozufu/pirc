// Settings → About and updates, scrolled to Diagnostics: phone and desktop
// width, light and dark, the empty state, the failure state, the open
// confirmation and 200% text.
@Tags(['golden'])
library;

import 'package:flutter_test/flutter_test.dart';

import 'support/diagnostics_goldens.dart';

void main() {
  for (final width in [375.0, 1300.0]) {
    for (final dark in [false, true]) {
      final theme = dark ? '_dark' : '';
      diagnosticsGolden(
        'diagnostics_${width.toInt()}_en$theme',
        width: width,
        dark: dark,
      );
      diagnosticsGolden(
        'diagnostics_clear_${width.toInt()}_en$theme',
        width: width,
        dark: dark,
        state: DiagnosticsPageState.confirm,
      );
    }
  }
  diagnosticsGolden(
    'diagnostics_empty_375_en',
    width: 375,
    state: DiagnosticsPageState.empty,
  );
  diagnosticsGolden(
    'diagnostics_failed_375_en',
    width: 375,
    state: DiagnosticsPageState.failed,
  );
  diagnosticsGolden('diagnostics_375_en_text200', width: 375, textScale: 2);
  diagnosticsGolden(
    'diagnostics_clear_375_en_text200',
    width: 375,
    textScale: 2,
    state: DiagnosticsPageState.confirm,
  );
}
