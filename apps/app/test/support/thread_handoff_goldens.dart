import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/chat/handoff_label.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/preferences.dart';

import 'chat_fixtures.dart';
import 'fonts.dart';
import 'handoff_fixture.dart';
import 'harness.dart';
import 'work_fixtures.dart';

enum _Scene {
  running,
  received,
  deleted,
  checking,
  verified,
  checksFailed,
  checksUnknown,
}

FakeGateway _gateway(_Scene scene, bool chinese) {
  final checks = switch (scene) {
    _Scene.checking ||
    _Scene.verified ||
    _Scene.checksFailed ||
    _Scene.checksUnknown => true,
    _ => false,
  };
  final fixture = HandoffFixture(
    sessionStatus: scene == _Scene.running
        ? 'running'
        : checks
        ? null
        : 'idle',
  );
  final names = chinese
      ? {'p-butler': '管家', 'p-research': '研究員', 'p-tester': '測試員'}
      : {
          'p-butler': 'Butler',
          'p-research': 'Researcher',
          'p-tester': 'Tester',
        };
  for (final pot in fixture.pots) {
    final id = pot['id']! as String;
    final name = names[id];
    if (name == null) continue;
    final profile = Map<String, Object?>.from(
      pot['profile']! as Map<Object?, Object?>,
    );
    profile['name'] = name;
    pot['profile'] = profile;
  }
  if (chinese) fixture.group['name'] = '行動開發小組';
  final question = chinese
      ? '誰能把 #412 修好？順便更新 changelog。'
      : 'Who can fix #412 and update the changelog?';
  final answer = chinese
      ? '看過了，是測試逾時。我請測試員重跑。'
      : 'I looked; it is the test timeout. I asked Tester to rerun.';
  final work = chinese ? '重跑 #412 測試' : 'Rerun #412 tests';
  fixture.messages = [
    messageJson(
      1,
      question,
      authorKind: 'user',
      createdAt: at(10, 20),
      threadId: 't-mobile',
    ),
    messageJson(
      2,
      answer,
      authorId: 'p-research',
      createdAt: at(10, 21),
      threadId: 't-mobile',
    ),
  ];
  fixture.handovers = [
    handoverJson(
      toPotId: scene == _Scene.deleted ? null : 'p-tester',
      items: [
        {'kind': 'work', 'ref': 'w-rerun', 'label': work, 'fit': 'ok'},
      ],
    ),
  ];
  fixture.works[0]['title'] = work;
  fixture.threads.firstWhere((t) => t['id'] == 't-mobile')
    ..['lastMessage'] = lastJson(answer, at(10, 21), authorId: 'p-research')
    ..['updatedAt'] = at(10, 21)
    ..['unread'] = 0;
  if (checks) {
    final verification = switch (scene) {
      _Scene.checking => verificationRoundJson(
        id: 'round-checking',
        runId: 'r1',
        outcome: 'checking',
        checks: [checkSpecJson()],
      ),
      _Scene.verified => verifiedRoundJson(
        id: 'round-verified',
        runId: 'r1',
        passed: 32,
      ),
      _Scene.checksFailed => verificationRoundJson(
        id: 'round-failed',
        runId: 'r1',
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
      _ => verificationRoundJson(
        id: '',
        runId: 'r1',
        seq: 0,
        outcome: 'unknown',
        reason: 'host_unsupported',
        checks: [],
        results: [],
      ),
    };
    fixture.snapshots['s-rerun'] = {
      'run': {'id': 'r1', 'status': 'succeeded', 'verification': verification},
      'interactions': <Object?>[],
    };
  }
  final gateway = fixture.install();
  if (checks) setRunChecksCapability(gateway);
  return gateway;
}

void runHandoffGoldens({bool chinese = false}) {
  for (final scene in _Scene.values) {
    for (final width in goldenWidths) {
      for (final mode in [ThemeMode.light, ThemeMode.dark]) {
        final name =
            'thread_handoff_${scene.name}${chinese ? '_zh' : ''}_${width.toInt()}_${mode.name}';
        appTest(name, (tester) async {
          await tester.runAsync(
            () => chinese
                ? loadGoldenFonts(textFont: cjkGoldenFont)
                : loadGoldenFonts(),
          );
          final gateway = _gateway(scene, chinese);
          final container = await pumpApp(
            tester,
            gateway: gateway,
            width: width,
            height: goldenHeight(width),
            location: '/chat?open=t-mobile',
            overrides: [clockProvider.overrideWithValue(() => fixedNow)],
            reduceMotion: true,
          );
          container.read(themeModeProvider.notifier).select(mode);
          if (chinese) {
            container.read(languageProvider.notifier).select('zh-TW');
          }
          await tester.pump(const Duration(milliseconds: 300));
          await tester.pumpAndSettle();
          expect(find.byType(HandoffLabel), findsOneWidget);
          await expectLater(
            find.byType(MaterialApp),
            matchesGoldenFile('goldens/$name.png'),
          );
        });
      }
    }
  }
}
