import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/preferences.dart';

import 'fonts.dart';
import 'harness.dart';

/// The approval page's widths here: a phone and a wide window. The pending
/// page with a source, in English, is in `m8_golden_test.dart` at every
/// width.
const _widths = [375.0, 1300.0];
final _now = DateTime(2026, 11, 27, 9);

/// What the Gateway says about one request in each scene.
final _scenes = <String, Map<String, Object?>>{
  'source': {'status': 'pending', 'sourceAddress': '192.168.1.24'},
  'unknown_source': {'status': 'pending'},
  'replaced': {
    'status': 'expired',
    'sourceAddress': '192.168.1.24',
    'replaced': true,
  },
};

/// The Web approval page's [scenes], in [language] and light/dark.
void pairingApprovalGoldens(
  String language,
  List<String> scenes, {
  String? textFont,
}) {
  final chinese = language.startsWith('zh');
  for (final scene in scenes) {
    final name = 'pairing_approval_$scene${chinese ? '_zh' : ''}';
    for (final width in _widths) {
      for (final mode in [ThemeMode.light, ThemeMode.dark]) {
        appTest('$name ${width.toInt()} ${mode.name}', (tester) async {
          await tester.runAsync(
            () => textFont == null
                ? loadGoldenFonts()
                : loadGoldenFonts(textFont: textFont),
          );
          final gateway = FakeGateway();
          gateway.json['GET /api/pairing/approvals/p1'] = (_) => {
            'id': 'p1',
            'createdAt': _now.millisecondsSinceEpoch - 2 * 60000,
            'expiresAt': _now.millisecondsSinceEpoch + 8 * 60000,
            'serverNow': _now.millisecondsSinceEpoch,
            'deviceName': 'Pixel 9',
            'platform': 'android',
            'pairing': {'idleDays': 7, 'maxDays': 30},
            ..._scenes[scene]!,
          };
          final container = await pumpApp(
            tester,
            gateway: gateway,
            web: true,
            saved: Saved.unpaired(),
            location: '/?pair=p1',
            width: width,
            height: goldenHeight(width),
            reduceMotion: true,
            overrides: [clockProvider.overrideWithValue(() => _now)],
          );
          container.read(languageProvider.notifier).select(language);
          container.read(themeModeProvider.notifier).select(mode);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          await expectLater(
            find.byType(MaterialApp),
            matchesGoldenFile(
              'goldens/${name}_${width.toInt()}_${mode.name}.png',
            ),
          );
        });
      }
    }
  }
}
