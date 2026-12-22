import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'chat_fixtures.dart';
import 'fonts.dart';
import 'harness.dart';
import 'work_fixtures.dart';

/// P79 verification outcomes on the chat WorkCard, side by side:
/// checking, verified, checksFailed with real counts, unknown because the
/// host has no checks, and the ordinary unverified neutral completion.
FakeGateway workChecksGoldenGateway({required bool chinese}) {
  final fixture = ConversationFixture();
  final title = chinese ? '管家' : 'Butler';
  final testerName = chinese ? '測試員' : 'Tester';
  for (final pot in fixture.pots) {
    final profile = pot['profile'] as Map<String, Object?>;
    if (pot['id'] == 'p-butler') profile['name'] = title;
    if (pot['id'] == 'p-tester') profile['name'] = testerName;
  }
  final titles = chinese
      ? const {
          'w-checking': '執行 nightly 檢查',
          'w-verified': '驗證發佈版本',
          'w-failed': '測試 API 變更',
          'w-host': '檢視主機檢查',
          'w-unverified': '檢查文件建置',
        }
      : const {
          'w-checking': 'Run the nightly checks',
          'w-verified': 'Verify the release build',
          'w-failed': 'Test the API changes',
          'w-host': 'Inspect the host checks',
          'w-unverified': 'Check the docs build',
        };
  final ids = {
    'w-checking': ('s-checking', 'r-checking'),
    'w-verified': ('s-verified', 'r-verified'),
    'w-failed': ('s-failed', 'r-failed'),
    'w-host': ('s-host', 'r-host'),
    'w-unverified': ('s-unverified', 'r-unverified'),
  };
  fixture.workTab.sessions = [
    for (final entry in titles.entries)
      sessionJson(
        ids[entry.key]!.$1,
        entry.value,
        workspace: 'ci:pirc',
        node: 'CI-runner',
        updatedAt: at(10, 50),
      ),
  ];
  fixture.messages = [
    messageJson(
      1,
      chinese ? '看一下 nightly 檢查和版本。' : 'Check the nightly checks and build.',
      authorKind: 'user',
      createdAt: at(10, 48),
    ),
    for (final (index, entry) in titles.entries.indexed)
      messageJson(
        index + 2,
        '',
        authorKind: 'system',
        card: {
          'kind': 'work',
          'workId': entry.key,
          'sessionId': ids[entry.key]!.$1,
        },
        createdAt: at(10, 49 + index),
      ),
  ];
  fixture.unread = 0;
  final gateway = fixture.install();
  setRunChecksCapability(gateway);
  for (final entry in titles.entries) {
    final (sessionId, runId) = ids[entry.key]!;
    gateway.json['GET /api/pot-works/${entry.key}'] = (_) => {
      'work': {
        'id': entry.key,
        'potId': 'p-tester',
        'sessionId': sessionId,
        'workspaceId': 'ci:pirc',
        'title': entry.value,
        'state': 'open',
      },
    };
  }
  Map<String, Object?> snapshot(
    String sessionId,
    String runId,
    Map<String, Object?>? verification,
  ) => {
    'session': sessionJson(
      sessionId,
      titles.values.first,
      workspace: 'ci:pirc',
      node: 'CI-runner',
      updatedAt: at(10, 50),
    ),
    'run': {'id': runId, 'status': 'succeeded', 'verification': ?verification},
    'interactions': <Object?>[],
    'history': <Object?>[],
  };
  gateway.json['GET /api/sessions/s-checking/snapshot'] = (_) => snapshot(
    's-checking',
    'r-checking',
    verificationRoundJson(
      id: 'round-checking',
      runId: 'r-checking',
      seq: 1,
      outcome: 'checking',
      checks: [checkSpecJson()],
    ),
  );
  gateway.json['GET /api/sessions/s-verified/snapshot'] = (_) => snapshot(
    's-verified',
    'r-verified',
    verifiedRoundJson(id: 'round-verified', runId: 'r-verified', passed: 32),
  );
  gateway.json['GET /api/sessions/s-failed/snapshot'] = (_) => snapshot(
    's-failed',
    'r-failed',
    verificationRoundJson(
      id: 'round-failed',
      runId: 'r-failed',
      outcome: 'checksFailed',
      checks: [checkSpecJson()],
      results: [
        checkResultJson(
          state: 'failed',
          exitCode: 1,
          counts: {'passed': 32, 'failed': 3, 'skipped': 0},
        ),
      ],
      counts: {'passed': 32, 'failed': 3, 'skipped': 0},
    ),
  );
  gateway.json['GET /api/sessions/s-host/snapshot'] = (_) => snapshot(
    's-host',
    'r-host',
    verificationRoundJson(
      id: '',
      runId: 'r-host',
      seq: 0,
      outcome: 'unknown',
      reason: 'host_unsupported',
      checks: [],
      results: [],
    ),
  );
  gateway.json['GET /api/sessions/s-unverified/snapshot'] = (_) =>
      snapshot('s-unverified', 'r-unverified', null);
  return gateway;
}

void runWorkChecksGoldens({required bool chinese}) {
  for (final width in goldenWidths) {
    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      final name =
          'work_checks${chinese ? '_zh' : ''}_${width.toInt()}_${mode.name}';
      appTest(name, (tester) async {
        await tester.runAsync(
          () => loadGoldenFonts(
            textFont: chinese
                ? cjkGoldenFont
                : '/System/Library/Fonts/SFNS.ttf',
          ),
        );
        final container = await pumpApp(
          tester,
          gateway: workChecksGoldenGateway(chinese: chinese),
          width: width,
          height: goldenHeight(width),
          location: '/chat?open=pot:p-butler',
          settle: false,
          overrides: [clockProvider.overrideWithValue(() => fixedNow)],
        );
        container.read(themeModeProvider.notifier).select(mode);
        if (chinese) {
          container.read(languageProvider.notifier).select('zh-TW');
        }
        for (var i = 0; i < 24; i++) {
          await tester.pump(const Duration(milliseconds: 60));
        }
        expect(find.byType(WorkCard), findsNWidgets(5));
        expect(
          find.textContaining(
            chinese ? '檢查通過' : 'Checks passed',
            findRichText: true,
          ),
          findsOneWidget,
        );
        expect(
          find.textContaining(
            chinese ? '32 通過、3 失敗' : '32 passed, 3 failed',
            findRichText: true,
          ),
          findsOneWidget,
        );
        expect(
          find.textContaining(
            chinese ? '此主機無法執行檢查' : 'Checks unavailable on this host',
            findRichText: true,
          ),
          findsOneWidget,
        );
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/$name.png'),
        );
      });
    }
  }
}
