import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_app/src/work/session_controller.dart';
import 'package:pirc_app/src/work/timeline.dart';

import 'fonts.dart';
import 'harness.dart';
import 'session_fixture.dart';
import 'work_fixtures.dart';

/// Work timeline jump pill scenes:
/// - [newMessages]: scrolled up while a new assistant message arrives.
/// - [question]: scrolled up while a question waits for the user.
enum WorkMotionScene {
  newMessages('new'),
  question('question');

  const WorkMotionScene(this.fileName);
  final String fileName;
}

FakeGateway workMotionGoldenGateway({
  required bool chinese,
  required WorkMotionScene scene,
  FixtureSession? session,
}) {
  final s = session ?? FixtureSession('joined-mid-stream.json');
  final history = s.snapshot['history']! as List;
  history.clear();
  for (var i = 0; i < 32; i++) {
    final user = i.isEven;
    history.add({
      'role': user ? 'user' : 'assistant',
      'content': user
          ? (chinese
                ? '檢查第 ${i + 1} 步的平板版面。'
                : 'Check the tablet layout at step ${i + 1}.')
          : (chinese
                ? '第 ${i + 1} 步在平板上通過。'
                : 'Step ${i + 1} passed on the tablet.'),
      if (!user) 'stopReason': 'stop',
      'timestamp': 1000 + i,
    });
  }
  (s.snapshot['session']! as Map)
    ..['name'] = chinese ? '修復平板版面' : 'Fix the tablet layout'
    ..['workspaceId'] = 'laptop:pirc';
  s.snapshot['run'] = {'id': 'r1', 'status': 'running'};
  if (scene == WorkMotionScene.question) {
    s.snapshot['interactions'] = [
      {
        'id': 'q1',
        'kind': 'select',
        'runnerEpoch': 1,
        'status': 'pending',
        'expiresAt': fixedNow
            .add(const Duration(minutes: 14))
            .millisecondsSinceEpoch,
        'request': {
          'title': chinese ? '重新執行失敗的平板檢查？' : 'Rerun the failed tablet checks?',
          'options': chinese ? ['再次執行', '先不要'] : ['Run again', 'Not now'],
        },
      },
    ];
  }
  final gateway = WorkFixture().install(s.install());
  s.gateway = gateway;
  gateway.json['GET /api/pots'] = (_) => {'pots': <Object?>[]};
  gateway.json['GET /api/pot-works'] = (_) => {'works': <Object?>[]};
  gateway.json['GET /api/models'] = (_) => {'models': <Object?>[]};
  return gateway;
}

void runWorkMotionGoldens({required bool chinese}) {
  for (final scene in WorkMotionScene.values) {
    for (final width in goldenWidths) {
      for (final mode in [ThemeMode.light, ThemeMode.dark]) {
        final name =
            'work_jump_${scene.fileName}${chinese ? '_zh' : ''}_'
            '${width.toInt()}_${mode.name}';
        appTest(name, (tester) async {
          await tester.runAsync(
            () => loadGoldenFonts(
              textFont: chinese
                  ? cjkGoldenFont
                  : '/System/Library/Fonts/SFNS.ttf',
            ),
          );
          final session = FixtureSession('joined-mid-stream.json');
          final gateway = workMotionGoldenGateway(
            chinese: chinese,
            scene: scene,
            session: session,
          );
          final container = await pumpApp(
            tester,
            gateway: gateway,
            width: width,
            height: goldenHeight(width),
            location: '/work?open=s2',
            overrides: [clockProvider.overrideWithValue(() => fixedNow)],
            reduceMotion: true,
          );
          container.read(themeModeProvider.notifier).select(mode);
          if (chinese) {
            container.read(languageProvider.notifier).select('zh-TW');
          }
          await tester.pumpAndSettle();
          final scrollable = find
              .descendant(
                of: find.byType(WorkTimeline),
                matching: find.byType(Scrollable),
              )
              .first;
          final position = tester.state<ScrollableState>(scrollable).position;
          position.jumpTo(500);
          await tester.pump();
          final readingRow = find.text(
            chinese ? '檢查第 17 步的平板版面。' : 'Check the tablet layout at step 17.',
            findRichText: true,
          );
          double? readingY;
          if (scene == WorkMotionScene.newMessages) {
            readingY = tester.getTopLeft(readingRow).dy;
            (session.snapshot['history']! as List).add({
              'role': 'assistant',
              'content': [
                {
                  'type': 'text',
                  'text': chinese
                      ? '所有平板版面檢查都已成功完成。'
                      : 'All tablet layout checks finished successfully.',
                },
              ],
              'stopReason': 'stop',
              'timestamp': 2000,
            });
            await container
                .read(sessionControllerProvider('s2').notifier)
                .reload();
          }
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 200));
          if (readingY != null) {
            expect(
              tester.getTopLeft(readingRow).dy,
              closeTo(readingY, 0.5),
              reason: 'Appending a reply must keep the reading row stationary.',
            );
          }
          expect(find.byKey(const ValueKey('work-jump-pill')), findsOneWidget);
          expect(
            find.text(
              scene == WorkMotionScene.question
                  ? (chinese ? '有問題等你回答' : 'A question waits for you')
                  : (chinese ? '新訊息' : 'New messages'),
            ),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);
          await expectLater(
            find.byType(MaterialApp),
            matchesGoldenFile('goldens/$name.png'),
          );
        });
      }
    }
  }
}
