@Tags(['golden'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/storage.dart';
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

// Keep the CJK face in a separate test isolate from the Latin goldens.
void main() {
  for (final width in goldenWidths) {
    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      testWidgets(
        'invalid device name zh-TW at ${width.toInt()} px, ${mode.name}',
        (tester) async {
          await tester.runAsync(() => loadGoldenFonts(textFont: cjkGoldenFont));
          final container = await pumpApp(
            tester,
            gateway: _gateway(),
            width: width,
            height: goldenHeight(width),
            location: '/settings/device',
            saved: Saved(
              prefs: {
                PrefKeys.gatewayUrl: 'https://gateway.test/',
                PrefKeys.language: 'zh-TW',
              },
            ),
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
          expect(find.text('名稱需為 1 至 60 個字元。'), findsOneWidget);
          final transform = tester.widget<Transform>(
            find.byKey(PircInvalidShake.defaultTransformKey),
          );
          expect(transform.transform.storage[12], closeTo(-6, 1e-6));
          expect(tester.takeException(), isNull);
          await expectLater(
            find.byType(MaterialApp),
            matchesGoldenFile(
              'goldens/feedback_device_invalid_zh_${width.toInt()}_${mode.name}.png',
            ),
          );
        },
        tags: ['golden'],
      );
    }
  }
}
