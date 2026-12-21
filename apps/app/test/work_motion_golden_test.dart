@Tags(['golden'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_app/src/work/session_controller.dart';
import 'package:pirc_app/src/work/timeline.dart';

import 'support/fonts.dart';
import 'support/harness.dart';
import 'support/session_fixture.dart';
import 'support/work_fixtures.dart';

enum _JumpScene {
  newMessages('new'),
  question('question');

  const _JumpScene(this.fileName);
  final String fileName;
}

FakeGateway _gateway(FixtureSession session, {required bool question}) {
  final history = session.snapshot['history']! as List;
  history.clear();
  for (var i = 0; i < 18; i++) {
    final user = i.isEven;
    history.add({
      'role': user ? 'user' : 'assistant',
      'content': user
          ? 'Check the tablet layout at step ${i + 1}.'
          : 'Step ${i + 1} passed on the tablet.',
      if (!user) 'stopReason': 'stop',
      'timestamp': 1000 + i,
    });
  }
  (session.snapshot['session']! as Map)
    ..['name'] = 'Fix the tablet layout'
    ..['workspaceId'] = 'laptop:pirc';
  session.snapshot['run'] = {'id': 'r1', 'status': 'running'};
  if (question) {
    session.snapshot['interactions'] = [
      {
        'id': 'q1',
        'kind': 'select',
        'runnerEpoch': 1,
        'status': 'pending',
        'expiresAt': fixedNow
            .add(const Duration(minutes: 14))
            .millisecondsSinceEpoch,
        'request': {
          'title': 'Rerun the failed tablet checks?',
          'options': ['Run again', 'Not now'],
        },
      },
    ];
  }
  final gateway = WorkFixture().install(session.install());
  session.gateway = gateway;
  gateway.json['GET /api/pots'] = (_) => {'pots': <Object?>[]};
  gateway.json['GET /api/pot-works'] = (_) => {'works': <Object?>[]};
  gateway.json['GET /api/models'] = (_) => {'models': <Object?>[]};
  return gateway;
}

void main() {
  for (final scene in _JumpScene.values) {
    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      final name = 'work_jump_${scene.fileName}_375_${mode.name}';
      appTest(name, (tester) async {
        await tester.runAsync(loadGoldenFonts);
        final session = FixtureSession('joined-mid-stream.json');
        final gateway = _gateway(
          session,
          question: scene == _JumpScene.question,
        );
        final container = await pumpApp(
          tester,
          gateway: gateway,
          width: 375,
          height: 812,
          location: '/work?open=s2',
          overrides: [clockProvider.overrideWithValue(() => fixedNow)],
          reduceMotion: true,
        );
        container.read(themeModeProvider.notifier).select(mode);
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
        if (scene == _JumpScene.newMessages) {
          (session.snapshot['history']! as List).add({
            'role': 'assistant',
            'content': [
              {
                'type': 'text',
                'text': 'All tablet layout checks finished successfully.',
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
        expect(find.byKey(const ValueKey('work-jump-pill')), findsOneWidget);
        expect(
          find.text(
            scene == _JumpScene.question
                ? 'A question waits for you'
                : 'New messages',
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
