import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_client/pirc_client.dart';

import 'fonts.dart';
import 'harness.dart';
import 'work_fixtures.dart';

FakeGateway _projectWithChecks({
  List<Map<String, Object?>> checks = const [
    {'name': 'Unit tests', 'command': 'cargo test --workspace'},
    {'name': 'Flutter tests', 'command': 'flutter test'},
  ],
  int revision = 3,
  int timeoutSeconds = 600,
}) {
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
  g.json['GET /api/workspaces/laptop%3Apirc/checks'] = (_) => _checksJson(
    checks: checks,
    revision: revision,
    timeoutSeconds: timeoutSeconds,
  );
  return g;
}

Map<String, Object?> _checksJson({
  required List<Map<String, Object?>> checks,
  required int revision,
  required int timeoutSeconds,
}) => {
  'revision': revision,
  'timeoutSeconds': timeoutSeconds,
  'checks': checks,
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

/// The editor dialog, the conflict notice and the unknown-save lock at the
/// four golden widths, in [language] and light/dark.
void projectChecksStateGoldens(String language, {String? textFont}) {
  final chinese = language.startsWith('zh');
  final checks = [
    {'name': 'Unit tests', 'command': 'cargo test --workspace'},
  ];
  for (final state in ['editor', 'conflict', 'unknown']) {
    final name = 'project_checks_$state${chinese ? '_zh' : ''}';
    for (final width in goldenWidths) {
      for (final mode in [ThemeMode.light, ThemeMode.dark]) {
        appTest('$name ${width.toInt()} ${mode.name}', (tester) async {
          await tester.runAsync(
            () => textFont == null
                ? loadGoldenFonts()
                : loadGoldenFonts(textFont: textFont),
          );
          final gateway = _projectWithChecks(checks: checks);
          if (state == 'conflict') {
            var conflicted = false;
            gateway.json['GET /api/workspaces/laptop%3Apirc/checks'] = (_) =>
                _checksJson(
                  checks: checks,
                  revision: conflicted ? 4 : 3,
                  timeoutSeconds: 600,
                );
            gateway.json['PUT /api/workspaces/laptop%3Apirc/checks'] = (_) {
              conflicted = true;
              return apiError(
                409,
                'stale_checks',
                'The checks changed since they were read',
              );
            };
          } else if (state == 'unknown') {
            var applied = false;
            gateway.json['GET /api/workspaces/laptop%3Apirc/checks'] = (_) =>
                _checksJson(
                  checks: checks,
                  revision: applied ? 4 : 3,
                  timeoutSeconds: applied ? 900 : 600,
                );
            gateway.json['PUT /api/workspaces/laptop%3Apirc/checks'] = (_) {
              applied = true;
              throw const TransportException('response lost');
            };
          }
          final container = await pumpApp(
            tester,
            gateway: gateway,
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
          if (state == 'editor') {
            await tester.tap(find.byKey(const ValueKey('project-check-0')));
            await tester.pumpAndSettle();
            expect(find.text(chinese ? '編輯檢查' : 'Edit check'), findsOneWidget);
          } else {
            await tester.enterText(
              find.byKey(const ValueKey('project-checks-timeout')),
              '900',
            );
            await tester.pump();
            await tester.tap(find.byKey(const ValueKey('project-checks-save')));
            await tester.pumpAndSettle();
            expect(
              find.byKey(const ValueKey('project-checks-notice')),
              findsOneWidget,
            );
          }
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
