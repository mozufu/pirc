import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/preferences.dart';

import 'fonts.dart';
import 'harness.dart';
import 'work_fixtures.dart';

FakeGateway _projectWithChecks() {
  final g = WorkFixture().install();
  g.capabilities = capabilitiesJson(runChecks: true);
  g.json['GET /api/workspaces'] = (_) => {
    'workspaces': [
      {
        'id': 'laptop:pirc',
        'hostId': 'h',
        'displayName': 'pirc mobile',
        'mode': 'default',
        'kind': 'directory',
      },
    ],
  };
  g.json['GET /api/modes'] = (_) => {
    'modes': [
      {'id': 'default', 'label': 'Coding', 'project_config': true},
    ],
  };
  g.json['GET /api/workspaces/laptop%3Apirc/checks'] = (_) => {
    'revision': 3,
    'timeoutSeconds': 600,
    'checks': [
      {'name': 'Unit tests', 'command': 'cargo test --workspace'},
      {'name': 'Flutter tests', 'command': 'flutter test'},
    ],
    'limits': {
      'maxChecks': 10,
      'nameMaxChars': 60,
      'commandMaxChars': 2000,
      'defaultTimeoutSeconds': 600,
      'minTimeoutSeconds': 10,
      'maxTimeoutSeconds': 3600,
      'outputTailBytes': 8192,
    },
    'updatedAt': 1764000000000,
  };
  return g;
}

/// P79 project checks at the four golden widths, in [language] and light/dark.
void projectChecksGoldens(String language, {String? textFont}) {
  final chinese = language.startsWith('zh');
  final name = chinese ? 'project_checks_zh' : 'project_checks';
  for (final width in goldenWidths) {
    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      appTest('$name ${width.toInt()} ${mode.name}', (tester) async {
        await tester.runAsync(
          () => textFont == null
              ? loadGoldenFonts()
              : loadGoldenFonts(textFont: textFont),
        );
        final container = await pumpApp(
          tester,
          gateway: _projectWithChecks(),
          saved: Saved(
            prefs: {
              PrefKeys.gatewayUrl: 'https://gateway.test/',
              if (chinese) PrefKeys.language: language,
            },
          ),
          width: width,
          height: goldenHeight(width),
          location: '/work?open=project:laptop%3Apirc',
          overrides: [clockProvider.overrideWithValue(() => fixedNow)],
          reduceMotion: true,
        );
        container.read(themeModeProvider.notifier).select(mode);
        await tester.pumpAndSettle();
        await tester.tap(
          find.descendant(
            of: find.byType(TabBar),
            matching: find.text(chinese ? '檢查' : 'Checks'),
          ),
        );
        await tester.pumpAndSettle();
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
