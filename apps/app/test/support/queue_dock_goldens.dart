import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/format.dart';

import 'fonts.dart';
import 'harness.dart';
import 'session_fixture.dart';
import 'updates_fixture.dart';
import 'work_fixtures.dart';

/// Golden images of the composer dock with waiting messages, and with
/// messages that were not sent. A test file loads one default font, so a
/// file holds one language.
void queueDockGolden(
  String name, {
  required double width,
  bool dark = false,
  String language = 'en',
  bool notSent = false,
}) {
  appTest(name.replaceAll('_', ' '), (tester) async {
    await tester.runAsync(
      () => language == 'en'
          ? loadGoldenFonts()
          : loadGoldenFonts(textFont: cjkGoldenFont),
    );
    tester.platformDispatcher.platformBrightnessTestValue = dark
        ? Brightness.dark
        : Brightness.light;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    final session = FixtureSession('joined-mid-stream.json')..lease = null;
    final english = language == 'en';
    final first = english
        ? 'Also run the release checks and send me the list of what failed.'
        : '也跑一次發版檢查，把失敗的項目列給我。';
    final second = english ? 'Then update the changelog.' : '然後更新變更紀錄。';
    session.snapshot['run'] = {'id': 'r1', 'status': 'running'};
    session.snapshot['queue'] = {
      'steering': notSent ? <String>[] : [first],
      'followUp': notSent ? <String>[] : [second],
    };
    if (notSent) {
      session.snapshot['notSent'] = [
        {'id': 'n1', 'kind': 'steer', 'message': first},
        {
          'id': 'n2',
          'kind': 'follow_up',
          'message': second,
          'attachments': [
            {'uploadId': 'u1', 'name': 'notes.md', 'mimeType': 'text/markdown'},
          ],
        },
      ];
    }
    final gateway = WorkFixture().install(session.install());
    // A node that takes back a queued message, so its remove button shows.
    gateway.json['GET /api/updates'] = (_) => updatesJson(
      nodes: [
        {
          'id': 'm3air',
          'role': 'node',
          'version': '0.11.0-alpha.2',
          'platform': 'linux-x86_64',
          'schema': 2105,
          'installKind': 'archive',
        },
      ],
    );
    await pumpApp(
      tester,
      gateway: gateway,
      saved: Saved(
        prefs: {
          PrefKeys.gatewayUrl: 'https://gateway.test/',
          PrefKeys.language: language,
        },
      ),
      width: width,
      height: goldenHeight(width),
      location: '/work?open=s2',
      overrides: [clockProvider.overrideWithValue(() => fixedNow)],
      reduceMotion: true,
    );
    final title = notSent
        ? (english ? '2 messages not sent' : '2 則未送出的訊息')
        : (english ? '2 queued messages' : '2 則排隊中的訊息');
    await tester.tap(find.text(title));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/$name.png'),
    );
    await disposeApp(tester);
  });
}
