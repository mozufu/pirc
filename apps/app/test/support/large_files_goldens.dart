/// Golden images of files on their way: the Files panel with one being saved
/// and the places for another, and a conversation with the files of a message
/// while the next message sends a large one.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/platform/files.dart';
import 'package:pirc_app/src/work/composer/attachments.dart';

import 'file_host.dart';
import 'fonts.dart';
import 'harness.dart';
import 'pictures.dart';
import 'session_fixture.dart';
import 'work_fixtures.dart';

const _upload = 'upload_0a1b2c3d-0000-4000-8000-00000000abcd';
const _second = 'upload_0a1b2c3d-0000-4000-8000-00000000abce';

void largeFilesGoldens({required bool chinese}) {
  for (final width in goldenWidths) {
    for (final dark in [false, true]) {
      _golden(chinese: chinese, width: width, dark: dark, panel: true);
      _golden(chinese: chinese, width: width, dark: dark, panel: false);
    }
  }
}

void _golden({
  required bool chinese,
  required double width,
  required bool dark,
  required bool panel,
}) {
  final name =
      '${panel ? 'files_save' : 'files_sent'}_${chinese ? 'zh' : 'en'}'
      '_${width.round()}_${dark ? 'dark' : 'light'}';
  appTest(name.replaceAll('_', ' '), (tester) async {
    await tester.runAsync(
      () => chinese
          ? loadGoldenFonts(textFont: cjkGoldenFont)
          : loadGoldenFonts(),
    );
    tester.platformDispatcher.platformBrightnessTestValue = dark
        ? Brightness.dark
        : Brightness.light;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    final session = FixtureSession('joined-mid-stream.json')
      ..lease = null
      ..snapshot['history'] = [
        {
          'id': 'h1',
          'role': 'user',
          'content': [
            {
              'type': 'text',
              'text':
                  '${chinese ? '這是昨晚的紀錄，先看登入那段。' : 'The log of last night. Look at the sign-in first.'}'
                  '\n\nAttached file(s) available to read from the '
                  'workspace:\n- .pirc/uploads/$_upload-'
                  '${chinese ? '夜間測試失敗紀錄與重現步驟整理.pdf' : 'nightly-failures-and-steps-to-reproduce.pdf'}'
                  '\n- .pirc/uploads/$_second-trace.zip',
            },
            {
              'type': 'image',
              'mimeType': 'image/png',
              'data': base64Encode(pngBytes(900, 640)),
            },
          ],
        },
        // What the agent hands over, folded steps above it.
        {
          'role': 'assistant',
          'content': [
            {
              'type': 'text',
              'text': chinese ? '整理好了。' : 'Here is the summary.',
            },
            {
              'type': 'toolCall',
              'id': 'handed',
              'name': 'send_file',
              'arguments': {'path': 'summary.pdf'},
            },
          ],
          'stopReason': 'toolUse',
          'timestamp': 1600,
        },
        {
          'role': 'toolResult',
          'toolCallId': 'handed',
          'toolName': 'send_file',
          'content': [
            {'type': 'text', 'text': 'Sent summary.pdf'},
          ],
          'details': {
            'file': {
              'uploadId': 'upload_handed',
              'name': chinese ? '登入失敗摘要.pdf' : 'sign-in-summary.pdf',
              'mimeType': 'application/pdf',
              'byteSize': 482133,
            },
          },
          'timestamp': 1700,
        },
      ];
    final gateway = session.install();
    gateway.capabilities = capabilitiesJson(largeFiles: 100 * 1024 * 1024);
    gateway.json['GET /api/sessions/s2/files'] = (_) => {
      'path': '',
      'entries': [
        {'name': 'assets', 'kind': 'dir'},
        {'name': 'lib', 'kind': 'dir'},
        {'name': 'README.md', 'kind': 'file', 'size': 1204},
        {'name': 'latest', 'kind': 'symlink'},
        {'name': 'recording.mp4', 'kind': 'file', 'size': 88 * 1024 * 1024},
      ],
      'truncated': false,
    };
    FakeFileHost(gateway)
      ..files['recording.mp4'] = Uint8List(3 * filePiece)
      ..lostParts.addAll([for (var i = 2; i < 20; i++) i])
      ..lostPieces.addAll([for (var i = 2; i < 20; i++) i]);
    await pumpApp(
      tester,
      gateway: gateway,
      saved: Saved(
        prefs: {
          PrefKeys.gatewayUrl: 'https://gateway.test/',
          if (chinese) PrefKeys.language: 'zh-TW',
        },
      ),
      width: width,
      height: goldenHeight(width),
      location: panel ? '/work?open=s2&side=panel:files' : '/work?open=s2',
      files: FakeFilesPlatform(),
      reduceMotion: true,
      overrides: [
        clockProvider.overrideWithValue(() => fixedNow),
        filePickerProvider.overrideWithValue(
          () async => AttachmentPick([
            PendingAttachment.large(
              id: 'large-1',
              name: 'recording.mp4',
              mimeType: 'video/mp4',
              source: PickedSource(
                XFile.fromData(Uint8List(3 * filePiece)),
                3 * filePiece,
              ),
            ),
          ]),
        ),
      ],
    );
    await decodePictures(tester);
    final save = chinese ? '儲存' : 'Save';
    if (panel) {
      await tester.tap(find.byTooltip('$save recording.mp4'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(chinese ? '儲存到「下載」' : 'Save to Downloads'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('$save assets.zip'));
      await tester.pumpAndSettle();
    } else {
      final field = find.byKey(const Key('composer-field'));
      await tester.tap(field);
      await tester.enterText(
        field,
        chinese ? '這是重現的錄影。' : 'A recording of it.',
      );
      await tester.tap(find.byTooltip(chinese ? '附加檔案' : 'Attach files'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip(chinese ? '送出' : 'Send'));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 100));
      await decodePictures(tester);
    }
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/$name.png'),
    );
    await disposeApp(tester);
    await tester.pump(const Duration(minutes: 2));
  });
}
