// A conversation whose first message was not sent.
@Tags(['golden'])
library;

import 'package:flutter/material.dart' show Brightness, MaterialApp;
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/router.dart';

import 'support/fonts.dart';
import 'support/harness.dart';
import 'support/session_fixture.dart';
import 'support/work_fixtures.dart';

void _golden(
  String name, {
  required double width,
  bool dark = false,
  bool discard = false,
}) {
  appTest(name.replaceAll('_', ' '), (tester) async {
    await tester.runAsync(loadGoldenFonts);
    tester.platformDispatcher.platformBrightnessTestValue = dark
        ? Brightness.dark
        : Brightness.light;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    final session = FixtureSession('joined-mid-stream.json')..lease = null;
    session.snapshot
      ..['history'] = <Object?>[]
      ..['queue'] = <Object?>[]
      ..['interactions'] = <Object?>[]
      ..remove('partialMessage')
      ..remove('run');
    final gateway = WorkFixture().install(session.install());
    gateway.json['GET /api/conversation-submissions/session/s2'] = (_) => {
      'preparation': {
        'operationId': 'op-1',
        'sessionId': 's2',
        'workspaceId': 'm3air:notes',
        'state': 'ready',
        'accepted': true,
        'submission': {
          'message': 'Write the release notes from the merged changes.',
          'attachments': [
            {'name': 'changes.txt'},
          ],
        },
      },
    };
    final container = await pumpApp(
      tester,
      gateway: gateway,
      saved: Saved(prefs: {PrefKeys.gatewayUrl: 'https://gateway.test/'}),
      width: width,
      height: goldenHeight(width),
      location: '/work',
      overrides: [clockProvider.overrideWithValue(() => fixedNow)],
      reduceMotion: true,
    );
    container.read(routerProvider).go('/work?open=s2');
    await tester.pumpAndSettle();
    if (discard) {
      await tester.tap(find.text('Discard'));
      await tester.pumpAndSettle();
    }
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/$name.png'),
    );
    await disposeApp(tester);
  });
}

void main() {
  _golden('first_message_375_light', width: 375);
  _golden('first_message_375_dark', width: 375, dark: true);
  _golden('first_message_1300_light', width: 1300);
  _golden('first_message_discard_375_light', width: 375, discard: true);
  _golden(
    'first_message_discard_1300_dark',
    width: 1300,
    dark: true,
    discard: true,
  );
}
