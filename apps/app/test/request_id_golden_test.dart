// The request ID in the shared error widgets: a failed list, a refused
// message and a failed settings read, at phone and desktop width, light and
// dark, and 200% text.
@Tags(['golden'])
library;

import 'package:flutter_test/flutter_test.dart';

import 'support/request_id_goldens.dart';

void main() {
  for (final width in [375.0, 1300.0]) {
    for (final dark in [false, true]) {
      final theme = dark ? '_dark' : '';
      for (final screen in ErrorScreen.values) {
        requestIdGolden(
          'request_id_${screen.name}_${width.toInt()}_en$theme',
          screen: screen,
          width: width,
          dark: dark,
        );
      }
    }
  }
  for (final screen in ErrorScreen.values) {
    requestIdGolden(
      'request_id_${screen.name}_375_en_text200',
      screen: screen,
      width: 375,
      textScale: 2,
    );
  }
}
