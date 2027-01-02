/// Golden images of files in Chat: what the user and the pot sent, below the
/// words, and the message box with files while one is on its way.
library;

import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/work/composer/attachments.dart';

import 'chat_files.dart';
import 'chat_fixtures.dart';
import 'fonts.dart';
import 'harness.dart';
import 'pictures.dart';
import 'work_fixtures.dart';

void chatFilesGoldens({required bool chinese}) {
  for (final width in goldenWidths) {
    for (final dark in [false, true]) {
      _golden(chinese: chinese, width: width, dark: dark);
    }
  }
}

void _golden({
  required bool chinese,
  required double width,
  required bool dark,
}) {
  final name =
      'chat_files_${chinese ? 'zh' : 'en'}_${width.round()}'
      '_${dark ? 'dark' : 'light'}';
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
    final fixture = ConversationFixture();
    final gateway = fixture.install(
      FakeGateway(capabilities: capabilitiesJson(chatFiles: true)),
    );
    final files = FakeChatFiles(gateway, fixture);
    Map<String, Object?> picture(String id, int width, int height) =>
        files.file(
          id,
          '$id.png',
          pngBytes(width, height),
          mimeType: 'image/png',
          width: width,
          height: height,
        );
    Map<String, Object?> document(String id, String name, int size) => {
      ...files.file(id, name, Uint8List(1), mimeType: mimeTypeOf(name)),
      'byteSize': size,
    };
    fixture.messages = [
      {
        ...messageJson(
          1,
          chinese ? '照這份規格做，配色像這張。' : 'Follow this, in colours like these.',
          authorKind: 'user',
          createdAt: at(8, 58),
        ),
        'files': [
          picture('colours', 360, 220),
          document(
            'spec',
            chinese
                ? '首頁改版規格與素材清單第三版.pdf'
                : 'home-page-specification-third-edition.pdf',
            2411724,
          ),
        ],
      },
      {
        ...messageJson(
          2,
          chinese ? '三個版本都好了，原始檔也在。' : 'Three versions, and the sources.',
          authorId: 'p-butler',
        ),
        'files': [
          picture('one', 300, 300),
          picture('two', 300, 300),
          picture('three', 300, 300),
          document('sources', 'sources.zip', 18 * 1024 * 1024),
          {
            ...document('draft', chinese ? '初稿.zip' : 'draft.zip', 9),
            'deleted': true,
          },
        ],
      },
      {
        ...messageJson(3, 'notes.txt', authorKind: 'user', createdAt: at(9, 5)),
        'onlyFiles': true,
        'files': [document('notes', 'notes.txt', 1290)],
      },
    ];
    files.lostPieces.addAll([for (var i = 2; i < 20; i++) i]);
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
      location: '/chat?open=pot:p-butler',
      reduceMotion: true,
      overrides: [
        clockProvider.overrideWithValue(() => fixedNow),
        filePickerProvider.overrideWithValue(
          () async => AttachmentPick([
            pickedFile('next', 'recording.mp4', Uint8List(3 * 1024 * 1024)),
            pickedFile('shot', 'shot.png', pngBytes(200, 200)),
          ]),
        ),
      ],
    );
    await decodePictures(tester);
    await tester.tap(find.byKey(const ValueKey('thread-attach')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('thread-send')));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    await decodePictures(tester);
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/$name.png'),
    );
    await disposeApp(tester);
    await tester.pump(const Duration(minutes: 2));
  });
}
