import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/preferences.dart';

import 'environment_states.dart';
import 'fonts.dart';
import 'harness.dart';

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _open(
  WidgetTester tester,
  FakeGateway gateway, {
  required bool chinese,
  required double width,
  required ThemeMode mode,
}) async {
  await tester.runAsync(
    () => loadGoldenFonts(
      textFont: chinese ? cjkGoldenFont : '/System/Library/Fonts/SFNS.ttf',
    ),
  );
  final container = await pumpApp(
    tester,
    gateway: gateway,
    width: width,
    height: goldenHeight(width),
    location: '/work?open=s2',
    settle: false,
    reduceMotion: true,
  );
  container.read(themeModeProvider.notifier).select(mode);
  if (chinese) container.read(languageProvider.notifier).select('zh-TW');
  await _settle(tester);
}

/// Each state of the switch banner and, open, the preview that cannot be
/// confirmed: a phone in light and a wide window in dark.
void runEnvironmentBannerGoldens({required bool chinese}) {
  for (final (width, mode) in [
    (375.0, ThemeMode.light),
    (1300.0, ThemeMode.dark),
  ]) {
    final look = '${chinese ? 'zh_' : ''}${width.toInt()}_${mode.name}';
    for (final scene in SwitchScene.values) {
      final name = 'environment_${scene.name}_$look';
      appTest(name, (tester) async {
        await _open(
          tester,
          switchGateway(scene).gateway,
          chinese: chinese,
          width: width,
          mode: mode,
        );
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/$name.png'),
        );
      });
    }

    final name = 'environment_preview_$look';
    appTest(name, (tester) async {
      final fixture = switchGateway(SwitchScene.stopping);
      final gateway = fixture.gateway;
      gateway.json['GET /api/sessions/s2/environment'] = (_) => {
        ...fixture.environment(),
        'activeTransition': null,
      };
      gateway.json['GET /api/workspaces'] = (_) => {
        'workspaces': [
          {'id': 'laptop:pirc', 'hostId': 'h', 'displayName': 'pirc'},
          {'id': 'laptop:wt', 'hostId': 'h', 'displayName': 'pirc worktree'},
        ],
      };
      gateway.json['GET /api/sessions/s2/grants'] = (_) => {
        'grantsEnabled': true,
        'effectiveAccess': {'grants': <Object?>[]},
      };
      gateway.json['POST /api/sessions/s2/environment-transitions/previews'] =
          (_) => {
            'preview': {'operationId': 'op2', 'planHash': 'a'},
            'canConfirm': false,
            'blockedBy': ['source_has_pending_work', 'source_already_fenced'],
            'resourcePreflight': {
              'observation': {'unobservedRecords': 2},
            },
          };
      await _open(tester, gateway, chinese: chinese, width: width, mode: mode);
      await tester.tap(find.byKey(const Key('environment-line')));
      await _settle(tester);
      await tester.tap(find.text(chinese ? '切換主機…' : 'Switch host…'));
      await _settle(tester);
      await tester.tap(find.text('pirc worktree · laptop'));
      await _settle(tester);
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/$name.png'),
      );
    });
  }
}
