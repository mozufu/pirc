@Tags(['golden'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/preferences.dart';

import 'support/fonts.dart';
import 'support/harness.dart';

void main() {
  setUpAll(loadGoldenFonts);

  for (final width in [375.0, 1300.0]) {
    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      testWidgets(
        'hidden device addresses at ${width.toInt()} px, ${mode.name}',
        (tester) async {
          final container = await pumpApp(
            tester,
            gateway: FakeGateway(
              capabilities: capabilitiesJson(pairingClientAddress: false),
            ),
            width: width,
            height: goldenHeight(width),
            location: '/settings/devices',
          );
          container.read(themeModeProvider.notifier).select(mode);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          await expectLater(
            find.byType(MaterialApp),
            matchesGoldenFile(
              'goldens/devices_proxy_address_${width.toInt()}_${mode.name}.png',
            ),
          );
        },
        tags: ['golden'],
      );
    }
  }
}
