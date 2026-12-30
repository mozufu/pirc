/// Golden images of a picture and a file waiting to be sent, and with [viewer]
/// of the picture on the whole screen, in Traditional Chinese.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/work/composer/attachments.dart';

import 'fonts.dart';
import 'harness.dart';
import 'pictures.dart';
import 'session_fixture.dart';
import 'work_fixtures.dart';

void attachmentsGolden({
  required bool work,
  required double width,
  required bool dark,
  bool viewer = false,
}) {
  final scene = viewer
      ? 'image_viewer'
      : work
      ? 'attachments_work'
      : 'attachments_new';
  final name = '${scene}_zh_${width.round()}_${dark ? 'dark' : 'light'}';
  appTest(name.replaceAll('_', ' '), (tester) async {
    await tester.runAsync(() => loadGoldenFonts(textFont: cjkGoldenFont));
    tester.platformDispatcher.platformBrightnessTestValue = dark
        ? Brightness.dark
        : Brightness.light;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    final session = FixtureSession('joined-mid-stream.json')..lease = null;
    final gateway = work
        ? WorkFixture().install(session.install())
        : WorkFixture().install();
    gateway.json['GET /api/models'] = (_) => {'models': <Object?>[]};
    await pumpApp(
      tester,
      gateway: gateway,
      saved: Saved(
        prefs: {
          PrefKeys.gatewayUrl: 'https://gateway.test/',
          PrefKeys.language: 'zh-TW',
        },
      ),
      width: width,
      height: goldenHeight(width),
      location: work ? '/work?open=s2' : '/work?open=new',
      overrides: [
        clockProvider.overrideWithValue(() => fixedNow),
        filePickerProvider.overrideWithValue(
          () async => AttachmentPick([
            PendingAttachment(
              id: 'a',
              name: '登入畫面.png',
              mimeType: 'image/png',
              bytes: pngBytes(900, 640),
            ),
            PendingAttachment(
              id: 'b',
              name: '夜間測試失敗紀錄與重現步驟整理.pdf',
              mimeType: 'application/pdf',
              bytes: Uint8List(248 * 1024),
            ),
          ]),
        ),
      ],
      reduceMotion: true,
    );
    final field = find.byKey(
      Key(work ? 'composer-field' : 'new-conversation-field'),
    );
    await tester.tap(field);
    await tester.enterText(field, '這兩個檔案是昨晚的結果，請先看登入那段。');
    await tester.tap(find.byTooltip('附加檔案'));
    await decodePictures(tester);
    if (viewer) {
      await tester.tapAt(
        tester.getRect(find.byKey(const ValueKey('attachment-a'))).centerLeft +
            const Offset(12, 0),
      );
      await decodePictures(tester);
    }
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/$name.png'),
    );
    await disposeApp(tester);
  });
}
