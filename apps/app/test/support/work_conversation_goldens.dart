import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/preferences.dart';

import 'fonts.dart';
import 'harness.dart';
import 'session_fixture.dart';
import 'work_fixtures.dart';

/// Work conversation scenes from plan UX-07:
/// - [coordinated]: a pot coordinates; its compact low-contrast row leaves
///   the pending question and failed turn dominant, and the composer keeps
///   only Stop.
/// - [takenOver]: the pot was taken over; the quiet banner links back, and
///   the running composer offers send and stop together with steer / queue.
/// - [largeText]: the compact row with a long pot name at the largest text
///   size, with the same question and error priority.
enum WorkConversationScene {
  coordinated('coordinated'),
  takenOver('takeover'),
  largeText('large');

  const WorkConversationScene(this.fileName);
  final String fileName;
}

FakeGateway workConversationGoldenGateway({
  required bool chinese,
  required WorkConversationScene scene,
}) {
  final longName = scene == WorkConversationScene.largeText;
  final potName = longName
      ? (chinese ? '名稱很長的協調測試員' : 'Tester with a long coordination name')
      : (chinese ? '測試員' : 'Tester');
  final s = FixtureSession('joined-mid-stream.json');
  final history = s.snapshot['history']! as List;
  if (scene == WorkConversationScene.takenOver) {
    history.add({
      'role': 'assistant',
      'content': [
        {
          'type': 'text',
          'text': chinese ? '已加入平板版面測試。' : 'Added the tablet layout test.',
        },
      ],
      'stopReason': 'stop',
      'timestamp': 1600,
    });
    s.snapshot['run'] = {'id': 'r1', 'status': 'running'};
  } else {
    history.addAll([
      {
        'role': 'custom',
        'customType': 'pot-instruction',
        'content': chinese
            ? '加入平板鍵盤測試。'
            : 'Add the iPad floating keyboard test.',
        'details': {
          'potId': 'p-tester',
          'potName': potName,
          'workId': 'w1',
          'instructionId': 'i1',
        },
        'timestamp': 1500,
      },
      {
        'role': 'assistant',
        'content': [
          {
            'type': 'text',
            'text': chinese ? '測試提前停止。' : 'The test run stopped early.',
          },
        ],
        'stopReason': 'error',
        'errorMessage': chinese ? '模型已停止：過載' : 'The model stopped: overloaded',
        'timestamp': 1600,
      },
    ]);
    s.snapshot['run'] = {'id': 'r1', 'status': 'waiting_input'};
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
          'title': chinese ? '只重跑失敗的案例？' : 'Run only the failed cases?',
          'options': chinese
              ? ['只失敗的 3 項', '全部重跑']
              : ['Only the 3 failures', 'All of them'],
        },
      },
    ];
  }
  final gateway = WorkFixture().install(s.install());
  s.gateway = gateway;
  gateway.json['GET /api/pots'] = (_) => {
    'pots': [
      {
        'id': 'p-tester',
        'state': 'active',
        'profile': {'name': potName, 'avatarColor': 2},
      },
    ],
  };
  gateway.json['GET /api/pot-works'] = (_) => {
    'works': [
      {
        'id': 'w1',
        'potId': 'p-tester',
        'sessionId': 's2',
        'workspaceId': 'laptop:pirc',
        'title': chinese ? 'iPad 測試' : 'iPad tests',
        'state': scene == WorkConversationScene.takenOver
            ? 'taken_over'
            : 'open',
      },
    ],
  };
  gateway.json['GET /api/models'] = (_) => {'models': <Object?>[]};
  return gateway;
}

void runWorkConversationGoldens({required bool chinese}) {
  final scenes = WorkConversationScene.values;
  for (final scene in scenes) {
    final widths = scene == WorkConversationScene.largeText
        ? const [375.0]
        : goldenWidths;
    for (final width in widths) {
      for (final mode in [ThemeMode.light, ThemeMode.dark]) {
        final name =
            'work_conversation${chinese ? '_zh' : ''}_${scene.fileName}_'
            '${width.toInt()}_${mode.name}';
        appTest(name, (tester) async {
          await tester.runAsync(
            () => loadGoldenFonts(
              textFont: chinese
                  ? cjkGoldenFont
                  : '/System/Library/Fonts/SFNS.ttf',
            ),
          );
          final gateway = workConversationGoldenGateway(
            chinese: chinese,
            scene: scene,
          );
          final container = await pumpApp(
            tester,
            gateway: gateway,
            width: width,
            height: goldenHeight(width),
            location: '/work?open=s2',
            saved: Saved(
              prefs: {
                PrefKeys.gatewayUrl: 'https://gateway.test/',
                if (scene == WorkConversationScene.takenOver)
                  '${PrefKeys.draftPrefix}s2': chinese
                      ? '接著檢查鍵盤版面'
                      : 'Also check the tablet layout',
              },
            ),
            reduceMotion: true,
            overrides: [clockProvider.overrideWithValue(() => fixedNow)],
          );
          container.read(themeModeProvider.notifier).select(mode);
          if (chinese) {
            container.read(languageProvider.notifier).select('zh-TW');
          }
          if (scene == WorkConversationScene.largeText) {
            container.read(textScaleProvider.notifier).select(1.3);
          }
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          if (scene == WorkConversationScene.takenOver) {
            expect(find.byKey(const Key('pot-bar')), findsNothing);
            expect(find.byKey(const Key('pot-bar-taken-over')), findsOneWidget);
            expect(find.byKey(const Key('stop-button')), findsOneWidget);
            expect(find.byTooltip(chinese ? '送出' : 'Send'), findsOneWidget);
            if (width >= 700) {
              expect(find.text(chinese ? '排隊' : 'Queue'), findsOneWidget);
            } else {
              expect(
                find.text(chinese ? '排隊' : 'Queue'),
                findsNothing,
                reason: 'compact active work uses the send gestures',
              );
            }
          } else {
            expect(find.byKey(const Key('pot-bar')), findsOneWidget);
            expect(
              find.text(chinese ? '只重跑失敗的案例？' : 'Run only the failed cases?'),
              findsOneWidget,
            );
            expect(
              find.text(chinese ? '模型已停止：過載' : 'The model stopped: overloaded'),
              findsOneWidget,
            );
          }
          await expectLater(
            find.byType(MaterialApp),
            matchesGoldenFile('goldens/$name.png'),
          );
        });
      }
    }
  }
}
