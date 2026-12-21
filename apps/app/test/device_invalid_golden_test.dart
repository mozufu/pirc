@Tags(['golden'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/fonts.dart';
import 'support/harness.dart';

Map<String, Object?> _device(String name) => {
  'id': 'd1',
  'name': name,
  'createdAt': 1000,
  'expiresAt': 2000,
  'lastUsedAt': 1500,
};

FakeGateway _gateway() {
  final gateway = FakeGateway();
  gateway.json['GET /api/device'] = (_) => {'device': _device('Pixel 9')};
  return gateway;
}

void main() {
  setUpAll(loadGoldenFonts);

  for (final width in goldenWidths) {
    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      testWidgets(
        'invalid device name at ${width.toInt()} px, ${mode.name}',
        (tester) async {
          final container = await pumpApp(
            tester,
            gateway: _gateway(),
            width: width,
            height: goldenHeight(width),
            location: '/settings/device',
          );
          container.read(themeModeProvider.notifier).select(mode);
          await tester.pumpAndSettle();
          await tester.enterText(
            find.byKey(const Key('this-device-name')),
            '   ',
          );
          await tester.pump();
          await tester.tap(find.byKey(const Key('this-device-save')));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 120));
          expect(
            find.text('A name must be 1 to 60 characters.'),
            findsOneWidget,
          );
          final transform = tester.widget<Transform>(
            find.byKey(PircInvalidShake.defaultTransformKey),
          );
          expect(transform.transform.storage[12], closeTo(-6, 1e-6));
          expect(tester.takeException(), isNull);
          await expectLater(
            find.byType(MaterialApp),
            matchesGoldenFile(
              'goldens/feedback_device_invalid_${width.toInt()}_${mode.name}.png',
            ),
          );
        },
        tags: ['golden'],
      );
    }
  }
}
