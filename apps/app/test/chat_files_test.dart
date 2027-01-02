import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/chat/chat_files.dart';
import 'package:pirc_app/src/composer/composer_drafts.dart';
import 'package:pirc_app/src/files/save_button.dart';
import 'package:pirc_app/src/files/saves.dart';
import 'package:pirc_app/src/files/shared_files.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/work/composer/attachments.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/chat_files.dart';
import 'support/chat_fixtures.dart';
import 'support/harness.dart';
import 'support/pictures.dart';
import 'support/work_fixtures.dart';

final _field = find.byKey(const ValueKey('thread-composer-field'));
final _send = find.byKey(const ValueKey('thread-send'));
final _clip = find.byKey(const ValueKey('thread-attach'));

final _report = Uint8List.fromList(
  List.generate(2 * 1024 * 1024 + 9, (at) => at % 251),
);

/// Opens Butler's conversation on a device of its own; [picks] are given one
/// after another.
Future<(FakeChatFiles, ProviderContainer)> _open(
  WidgetTester tester, {
  ConversationFixture? fixture,
  FakeGateway? on,
  FakeChatFiles? seed,
  List<List<PendingAttachment>> picks = const [],
}) async {
  final chat = fixture ?? ConversationFixture();
  final gateway = chat.install(
    on ?? FakeGateway(capabilities: capabilitiesJson(chatFiles: true)),
  );
  final files = seed ?? FakeChatFiles(gateway, chat);
  gateway.json.remove('POST /api/threads/t-butler/messages');
  final left = [...picks];
  final container = await pumpApp(
    tester,
    gateway: gateway,
    width: 375,
    height: 1600,
    location: '/chat?open=pot:p-butler',
    reduceMotion: true,
    overrides: [
      clockProvider.overrideWithValue(() => fixedNow),
      filePickerProvider.overrideWithValue(
        () async => AttachmentPick(left.removeAt(0)),
      ),
    ],
  );
  return (files, container);
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Bubble _last(WidgetTester tester) => tester
    .widgetList<Bubble>(find.byType(Bubble))
    .where((bubble) => bubble.mine)
    .reduce(
      (a, b) =>
          tester.getTopLeft(find.byWidget(a)).dy >
              tester.getTopLeft(find.byWidget(b)).dy
          ? a
          : b,
    );

void main() {
  appTest('a message goes with its files, which arrive in pieces first', (
    tester,
  ) async {
    final (files, _) = await _open(
      tester,
      picks: [
        [
          pickedFile('file-report', 'report.pdf', _report),
          pickedFile('file-photo', 'sea.png', pngBytes(90, 60)),
        ],
      ],
    );
    await _tap(tester, _clip);
    expect(find.text('report.pdf'), findsOneWidget);
    await tester.enterText(_field, 'Read this');
    await tester.pumpAndSettle();
    await _tap(tester, _send);

    expect(files.contents['file-report'], _report);
    expect(files.posts.single, {
      'body': 'Read this',
      'fileIds': ['file-report', 'file-photo'],
    });
    // The message box is empty again, and the message has its card.
    expect(tester.widget<TextField>(_field).controller!.text, isEmpty);
    expect(find.byTooltip('Remove report.pdf'), findsNothing);
    expect(_last(tester).text, 'Read this');
    expect(find.widgetWithText(FileCard, 'report.pdf'), findsOneWidget);
    expect(find.text('2.0 MB'), findsOneWidget);
    expect(find.byTooltip('Save report.pdf'), findsOneWidget);
  });

  appTest('files alone make a message, without their names as its words', (
    tester,
  ) async {
    final (files, _) = await _open(
      tester,
      picks: [
        [pickedFile('file-notes', 'notes.txt', Uint8List(3))],
      ],
    );
    expect(tester.widget<IconButton>(_send).onPressed, isNull);
    await _tap(tester, _clip);
    expect(tester.widget<IconButton>(_send).onPressed, isNotNull);
    await _tap(tester, _send);
    expect(files.posts.single['body'], '');
    expect(find.widgetWithText(FileCard, 'notes.txt'), findsOneWidget);
    expect(find.text('notes.txt'), findsOneWidget);
  });

  appTest('another device shows the files and opens the pictures', (
    tester,
  ) async {
    final fixture = ConversationFixture();
    final gateway = FakeGateway(
      capabilities: capabilitiesJson(chatFiles: true),
    );
    final seed = FakeChatFiles(gateway, fixture);
    final photo = pngBytes(120, 80);
    fixture.messages = [
      {
        ...messageJson(1, 'Both are done', authorId: 'p-butler'),
        'files': [
          seed.file('file-a', 'a.png', photo, width: 120, height: 80),
          seed.file('file-b', 'b.png', photo, width: 120, height: 80),
          seed.file('file-c', 'plan.pdf', _report, mimeType: 'application/pdf'),
          {
            'id': 'file-d',
            'name': 'old.zip',
            'mimeType': 'application/zip',
            'byteSize': 9,
            'deleted': true,
          },
        ],
      },
    ];
    await _open(tester, fixture: fixture, on: gateway, seed: seed);
    await decodePictures(tester);

    expect(find.byKey(const ValueKey('shared-album')), findsOneWidget);
    expect(find.text('plan.pdf'), findsOneWidget);
    // One that was deleted keeps its name and cannot be saved.
    expect(find.text('File deleted'), findsOneWidget);
    expect(find.byTooltip('Save old.zip'), findsNothing);
    expect(find.byTooltip('Save plan.pdf'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('b.png'));
    await decodePictures(tester);
    expect(find.byKey(const ValueKey('image-viewer')), findsOneWidget);
    expect(find.text('2 / 2'), findsOneWidget);
    expect(find.byKey(const ValueKey('viewer-save')), findsOneWidget);
    expect(
      tester
          .widget<SaveButton>(find.byKey(const ValueKey('viewer-save')))
          .item
          .key,
      const SaveItem.chat('t-butler', 'file-b', name: 'b.png').key,
    );
  });

  appTest('a picture that cannot be read now can be tried again', (
    tester,
  ) async {
    final fixture = ConversationFixture();
    final gateway = FakeGateway(
      capabilities: capabilitiesJson(chatFiles: true),
    );
    final seed = FakeChatFiles(gateway, fixture)..away = true;
    fixture.messages = [
      {
        ...messageJson(1, 'a.png', authorId: 'p-butler'),
        'onlyFiles': true,
        'files': [
          seed.file('file-a', 'a.png', pngBytes(60, 40), width: 60, height: 40),
        ],
      },
    ];
    await _open(tester, fixture: fixture, on: gateway, seed: seed);
    await tester.pumpAndSettle();
    await _tap(tester, find.byKey(const ValueKey('shared-picture')));
    expect(find.byKey(const ValueKey('picture-retry')), findsOneWidget);
    seed.away = false;
    await tester.tap(find.byKey(const ValueKey('picture-retry')));
    await decodePictures(tester);
    expect(find.byKey(const ValueKey('picture-retry')), findsNothing);
  });

  appTest('Cancel keeps the message and its files; sending again goes on', (
    tester,
  ) async {
    final (files, _) = await _open(
      tester,
      picks: [
        [pickedFile('file-report', 'report.pdf', _report)],
      ],
    );
    files.lostPieces.addAll([2, 3, 4, 5]);
    await _tap(tester, _clip);
    await tester.enterText(_field, 'Read this');
    await tester.pumpAndSettle();
    await tester.tap(_send);
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.textContaining('Uploading report.pdf'), findsOneWidget);
    await _tap(tester, find.byKey(const ValueKey('upload-cancel')));

    expect(find.textContaining('Uploading'), findsNothing);
    expect(files.removed, ['file-report']);
    expect(files.posts, isEmpty);
    expect(find.text('report.pdf'), findsOneWidget);
    expect(find.text('Read this'), findsOneWidget);

    files.lostPieces.clear();
    await _tap(tester, _send);
    expect(files.posts.single['fileIds'], ['file-report']);
    // The waits after the breaks run out.
    await tester.pump(const Duration(seconds: 30));
  });

  appTest('a message whose answer was lost is not sent twice with its files', (
    tester,
  ) async {
    final (files, _) = await _open(
      tester,
      picks: [
        [pickedFile('file-notes', 'notes.txt', Uint8List(3))],
        [pickedFile('file-more', 'more.txt', Uint8List(3))],
      ],
    );
    files.losesAnswer = true;
    await _tap(tester, _clip);
    await _tap(tester, _send);
    final note = find.byKey(const ValueKey('send-uncertain'));
    expect(note, findsOneWidget);
    await _tap(tester, _send);
    expect(files.posts, hasLength(1));
    // With another file it is another message.
    await _tap(tester, _clip);
    expect(note, findsNothing);
  });

  appTest('at most sixteen files go with one message', (tester) async {
    final (_, container) = await _open(
      tester,
      picks: [
        [
          for (var i = 0; i < 15; i++)
            pickedFile('id-$i', '$i.txt', Uint8List(1)),
        ],
        [
          pickedFile('id-15', '15.txt', Uint8List(1)),
          pickedFile('id-16', 'last.txt', Uint8List(1)),
        ],
      ],
    );
    await _tap(tester, _clip);
    await _tap(tester, _clip);
    expect(
      container.read(composerDraftsProvider).attachmentIds('pot:pot:p-butler'),
      hasLength(16),
    );
    expect(
      find.byKey(const ValueKey('composer-attachment-notice')),
      findsOneWidget,
    );
    expect(find.textContaining('last.txt'), findsOneWidget);
  });

  appTest('a message that was not sent comes back with its files', (
    tester,
  ) async {
    final (files, container) = await _open(tester);
    final controller = container.read(
      chatFilesProvider('pot:pot:p-butler').notifier,
    );
    controller.putBack(const [
      SharedFile(id: 'file-back', name: 'back.pdf', byteSize: 7),
      SharedFile(id: 'file-gone', name: 'gone.pdf', deleted: true),
    ]);
    await tester.pumpAndSettle();
    expect(find.text('back.pdf'), findsOneWidget);
    expect(find.text('gone.pdf'), findsNothing);
    files.known['file-back'] = {
      'id': 'file-back',
      'name': 'back.pdf',
      'mimeType': 'application/pdf',
      'byteSize': 7,
    };
    await _tap(tester, _send);
    // The Gateway still had it: nothing was sent again.
    expect(files.pieces, 0);
    expect(files.posts.single['fileIds'], ['file-back']);
  });

  appTest('a Gateway before files in Chat shows no paper clip', (tester) async {
    await _open(tester, on: FakeGateway());
    expect(_field, findsOneWidget);
    expect(_clip, findsNothing);
  });
}
