import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'chat_fixtures.dart';
import 'fonts.dart';
import 'harness.dart';
import 'work_fixtures.dart';

/// F-手機 06/07 and plan UX-07: a DM with real work-card states side by side.
///
/// The running and waiting cards live in the session list (no snapshot read);
/// the neutral, failed and unknown cards read the session snapshot. The
/// failed reason is the backend's own text. A succeeded run is neutral
/// completion without task result proof, never a success check.
FakeGateway workCardGoldenGateway({required bool chinese}) {
  final fixture = ConversationFixture();
  final title = chinese ? '管家' : 'Butler';
  final testerName = chinese ? '測試員' : 'Tester';
  for (final pot in fixture.pots) {
    final profile = pot['profile'] as Map<String, Object?>;
    if (pot['id'] == 'p-butler') profile['name'] = title;
    if (pot['id'] == 'p-tester') profile['name'] = testerName;
  }
  Map<String, Object?> session(
    String id,
    String name, {
    String? runStatus,
    int minute = 50,
  }) => sessionJson(
    id,
    name,
    workspace: 'ci:pirc',
    node: 'CI-runner',
    runStatus: runStatus,
    updatedAt: at(10, minute),
  );
  List<Map<String, Object?>> sessions() => [
    session('s-run', title, runStatus: 'running'),
    session('s-wait', title, runStatus: 'waiting_input'),
    session('s-done', title),
    session('s-fail', title),
    session('s-unknown', title),
  ];
  fixture.workTab.sessions = sessions();
  final workTitles = chinese
      ? const {
          'w-run': '重跑 nightly 測試',
          'w-wait': '更新 API 文件',
          'w-done': '整理版本說明',
          'w-fail': '驗證預備環境建置',
          'w-unknown': '同步變更紀錄',
        }
      : const {
          'w-run': 'Rerun the nightly tests',
          'w-wait': 'Update the API docs',
          'w-done': 'Tidy the release notes',
          'w-fail': 'Verify the staging build',
          'w-unknown': 'Sync the changelog',
        };
  final works = [
    for (final entry in workTitles.entries)
      (
        id: entry.key,
        title: entry.value,
        sessionId: switch (entry.key) {
          'w-run' => 's-run',
          'w-wait' => 's-wait',
          'w-done' => 's-done',
          'w-fail' => 's-fail',
          _ => 's-unknown',
        },
      ),
  ];
  fixture.messages = [
    messageJson(
      1,
      chinese ? '看一下 nightly 測試和文件。' : 'Check the nightly tests and docs.',
      authorKind: 'user',
      createdAt: at(10, 48),
    ),
    for (final (index, work) in works.indexed)
      messageJson(
        index + 2,
        '',
        authorKind: 'system',
        card: {'kind': 'work', 'workId': work.id, 'sessionId': work.sessionId},
        createdAt: at(10, 49 + index),
      ),
  ];
  fixture.unread = 0;
  final gateway = fixture.install();
  for (final work in works) {
    gateway.json['GET /api/pot-works/${work.id}'] = (_) => {
      'work': {
        'id': work.id,
        'potId': 'p-tester',
        'sessionId': work.sessionId,
        'workspaceId': 'ci:pirc',
        'title': work.title,
        'state': 'open',
      },
    };
  }
  gateway.json['GET /api/sessions/s-done/snapshot'] = (_) => {
    'session': session('s-done', title),
    'run': {'id': 'r-done', 'status': 'succeeded'},
    'interactions': <Object?>[],
    'history': <Object?>[],
  };
  gateway.json['GET /api/sessions/s-fail/snapshot'] = (_) => {
    'session': session('s-fail', title),
    'run': {
      'id': 'r-fail',
      'status': 'failed',
      'failureReason': chinese
          ? '結束碼 1：兩項檢查失敗'
          : 'Exit code 1: two checks failed',
    },
    'interactions': <Object?>[],
    'history': <Object?>[],
  };
  gateway.json['GET /api/sessions/s-unknown/snapshot'] = (_) =>
      apiError(503, 'node_offline');
  return gateway;
}

void runWorkCardGoldens({required bool chinese}) {
  for (final width in goldenWidths) {
    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      final name =
          'work_card${chinese ? '_zh' : ''}_${width.toInt()}_${mode.name}';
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
          gateway: workCardGoldenGateway(chinese: chinese),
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
          find.text(chinese ? '重跑 nightly 測試' : 'Rerun the nightly tests'),
          findsOneWidget,
        );
        expect(find.text(chinese ? '重新查詢' : 'Check again'), findsOneWidget);
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/$name.png'),
        );
      });
    }
  }
}
