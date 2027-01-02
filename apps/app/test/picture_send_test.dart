// An edited picture in the message box: what is shown, what can be brought
// back and what is sent.
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/composer/composer_drafts.dart';
import 'package:pirc_app/src/composer/picture_edit.dart';
import 'package:pirc_app/src/work/composer/attachments.dart';
import 'package:pirc_app/src/work/composer/composer_controller.dart';
import 'package:pirc_app/src/work/new_conversation/new_conversation_screen.dart';

import 'support/harness.dart';
import 'support/pictures.dart';
import 'support/session_fixture.dart';
import 'support/work_fixtures.dart';

final _viewer = find.byKey(const ValueKey('image-viewer'));
final _original = pngBytes(300, 200);

/// A GIF of two frames.
final _moving = Uint8List.fromList([
  ...'GIF89a'.codeUnits, 1, 0, 1, 0, 0x80, 0, 0, //
  0, 0, 0, 255, 255, 255, //
  for (var i = 0; i < 2; i++) ...[
    0x21, 0xF9, 4, 0, 10, 0, 0, 0, //
    0x2C, 0, 0, 0, 0, 1, 0, 1, 0, 0, 2, 2, 0x44, 1, 0, //
  ],
  0x3B,
]);

PendingAttachment _file(String id, String mimeType, Uint8List bytes) =>
    PendingAttachment(id: id, name: id, mimeType: mimeType, bytes: bytes);

Future<(ProviderContainer, FakeGateway)> _open(
  WidgetTester tester, {
  bool work = true,
  List<PendingAttachment>? files,
}) async {
  final session = FixtureSession('joined-mid-stream.json')..lease = null;
  (session.snapshot['session']! as Map)['binding'] = {
    'nodeId': 'n1',
    'workspaceId': 'w1',
  };
  final gateway = work
      ? WorkFixture().install(session.install())
      : WorkFixture().install();
  gateway.json['GET /api/models'] = (_) => {'models': <Object?>[]};
  final container = await pumpApp(
    tester,
    gateway: gateway,
    width: 375,
    height: 812,
    location: work ? '/work?open=s2' : '/work?open=new',
    overrides: [
      filePickerProvider.overrideWithValue(
        () async => AttachmentPick(
          files ?? [_file('photo.png', 'image/png', _original)],
        ),
      ),
    ],
    reduceMotion: true,
  );
  await tester.enterText(
    find.byKey(Key(work ? 'composer-field' : 'new-conversation-field')),
    'Look at this',
  );
  await tester.tap(find.byTooltip('Attach files'));
  await decodePictures(tester);
  return (container, gateway);
}

Future<void> _openViewer(WidgetTester tester, String id) async {
  final tile = find.byKey(ValueKey('attachment-$id'));
  await tester.ensureVisible(tile);
  await tester.tapAt(tester.getRect(tile).centerLeft + const Offset(12, 0));
  await decodePictures(tester);
  expect(_viewer, findsOneWidget);
}

/// Turns the picture on the screen to the right.
Future<void> _turn(WidgetTester tester) async {
  await tester.tap(find.byTooltip('Edit'));
  await decodePictures(tester);
  await tester.tap(find.byKey(const ValueKey('picture-rotate')));
  await tester.pump();
  await tester.tap(find.byKey(const ValueKey('picture-done')));
  await decodePictures(tester);
  expect(find.byKey(const ValueKey('picture-editor')), findsNothing);
}

Future<(int, int)> _size(WidgetTester tester, List<int> bytes) async =>
    (await tester.runAsync(() async {
      final codec = await ui.instantiateImageCodec(Uint8List.fromList(bytes));
      final image = (await codec.getNextFrame()).image;
      final size = (image.width, image.height);
      image.dispose();
      return size;
    }))!;

Future<void> _send(WidgetTester tester) async {
  await tester.tap(find.byTooltip('Send'));
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  await tester.pumpAndSettle();
}

void main() {
  test('an edited picture keeps the one it was made from', () {
    final picked = PendingAttachment(
      id: 'a',
      name: 'photo.webp',
      mimeType: 'image/webp',
      bytes: Uint8List.fromList([1]),
    );
    final edit = PictureEdit.none.turned();
    final first = picked.withEdit((
      edit: edit,
      file: (bytes: Uint8List.fromList([2]), mimeType: 'image/jpeg'),
    ));
    expect(first.id, isNot('a'));
    expect((first.name, first.mimeType), ('photo.jpg', 'image/jpeg'));
    final second = first.withEdit((
      edit: edit.turned(),
      file: (bytes: Uint8List.fromList([3]), mimeType: 'image/png'),
    ));
    expect(second.name, 'photo.png');
    expect(second.original!.bytes, [1], reason: 'never the edited one');
    expect(second.original!.edit, edit.turned());
    for (final back in [
      second.restored(),
      second.withEdit((edit: PictureEdit.none, file: null)),
    ]) {
      expect((back.name, back.mimeType), ('photo.webp', 'image/webp'));
      expect(back.bytes, [1]);
      expect(back.original, isNull);
    }
  });

  appTest('only the edited picture is uploaded', (tester) async {
    final (container, gateway) = await _open(tester);
    gateway.json['POST /api/sessions/s2/uploads'] = (_) => {
      'upload': {'id': 'u1'},
    };
    gateway.json['POST /api/sessions/s2/commands'] = (request) => reply(202, {
      'command': {
        'id': (request.json! as Map)['commandId'],
        'sessionId': 's2',
        'status': 'accepted',
      },
    });
    await _openViewer(tester, 'photo.png');
    await _turn(tester);
    expect(_viewer, findsOneWidget, reason: 'back where it was opened');
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();

    final waiting = container.read(composerProvider('s2')).attachments.single;
    expect(waiting.original!.bytes, _original);
    await _send(tester);
    final upload = gateway.sent('POST', '/api/sessions/s2/uploads').single;
    expect(upload.bytes, waiting.bytes);
    expect(await _size(tester, upload.bytes!), (200, 300));
    expect(upload.contentType, 'image/png');
    expect(container.read(composerProvider('s2')).attachments, isEmpty);
  });

  appTest('the original comes back, and the steps are kept until then', (
    tester,
  ) async {
    final (container, _) = await _open(tester);
    PendingAttachment waiting() =>
        container.read(composerProvider('s2')).attachments.single;
    await _openViewer(tester, 'photo.png');
    expect(find.byTooltip('Restore original'), findsNothing);
    await _turn(tester);
    // Edited again, it goes on from the original and its steps.
    await _turn(tester);
    expect(waiting().original!.edit.turns, 2);
    expect(await _size(tester, waiting().bytes), (300, 200));

    await tester.tap(find.byTooltip('Restore original'));
    await decodePictures(tester);
    expect(waiting().original, isNull);
    expect(waiting().bytes, same(_original), reason: 'sent unchanged');
    expect(waiting().name, 'photo.png');
    expect(find.byTooltip('Restore original'), findsNothing);
    expect(find.byTooltip('Edit'), findsOneWidget);
  });

  appTest('an edit that is left changes nothing', (tester) async {
    final (container, _) = await _open(tester);
    await _openViewer(tester, 'photo.png');
    await tester.tap(find.byTooltip('Edit'));
    await decodePictures(tester);
    await tester.tap(find.byKey(const ValueKey('picture-cancel')));
    await tester.pumpAndSettle();
    final waiting = container.read(composerProvider('s2')).attachments.single;
    expect(waiting.id, 'photo.png');
    expect(waiting.bytes, same(_original));
  });

  appTest('a failed send keeps both pictures, and the next one sends the '
      'edited one again', (tester) async {
    final (container, gateway) = await _open(tester);
    PendingAttachment waiting() =>
        container.read(composerProvider('s2')).attachments.single;
    var fails = true;
    gateway.json['POST /api/sessions/s2/uploads'] = (_) => fails
        ? reply(503, {
            'error': {'code': 'unavailable', 'message': 'Not now.'},
          })
        : {
            'upload': {'id': 'u1'},
          };
    gateway.json['POST /api/sessions/s2/commands'] = (request) => reply(202, {
      'command': {
        'id': (request.json! as Map)['commandId'],
        'sessionId': 's2',
        'status': 'accepted',
      },
    });
    await _openViewer(tester, 'photo.png');
    await _turn(tester);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    final edited = waiting();
    await _send(tester);
    expect(waiting(), same(edited));
    expect(waiting().original!.bytes, _original);

    fails = false;
    await _send(tester);
    final uploads = gateway.sent('POST', '/api/sessions/s2/uploads');
    expect(uploads, hasLength(2));
    for (final upload in uploads) {
      expect(upload.bytes, edited.bytes);
    }
    expect(container.read(composerProvider('s2')).attachments, isEmpty);
  });

  appTest('a picture that was stored before it was edited is stored again', (
    tester,
  ) async {
    final (_, gateway) = await _open(tester);
    var uploads = 0;
    gateway.json['POST /api/sessions/s2/uploads'] = (_) => {
      'upload': {'id': 'u${++uploads}'},
    };
    var refused = true;
    gateway.json['POST /api/sessions/s2/commands'] = (request) => refused
        ? reply(409, {
            'error': {'code': 'conflict', 'message': 'Not now.'},
          })
        : reply(202, {
            'command': {
              'id': (request.json! as Map)['commandId'],
              'sessionId': 's2',
              'status': 'accepted',
            },
          });
    await _send(tester);
    expect(uploads, 1);
    refused = false;
    await _openViewer(tester, 'photo.png');
    await _turn(tester);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    await _send(tester);
    expect(uploads, 2);
    final body =
        gateway.sent('POST', '/api/sessions/s2/commands').last.json! as Map;
    expect((body['payload'] as Map)['uploadIds'], ['u2']);
  });

  appTest('a picture that moves has no "Edit"', (tester) async {
    await _open(
      tester,
      files: [
        _file('moving.gif', 'image/gif', _moving),
        _file('photo.png', 'image/png', _original),
      ],
    );
    await _openViewer(tester, 'photo.png');
    expect(find.byTooltip('Edit'), findsOneWidget);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    await _openViewer(tester, 'moving.gif');
    expect(find.byTooltip('Edit'), findsNothing);
    expect(find.byTooltip('Remove'), findsOneWidget);
  });

  appTest('a new conversation keeps the edited picture in its draft', (
    tester,
  ) async {
    final (container, _) = await _open(
      tester,
      work: false,
      files: [
        _file('first.png', 'image/png', _original),
        _file('second.png', 'image/png', _original),
      ],
    );
    await _openViewer(tester, 'first.png');
    await _turn(tester);
    final files = container
        .read(composerDraftsProvider)
        .attachments(newConversationKey)!;
    expect(files.map((file) => file.name), ['first.png', 'second.png']);
    expect(files.first.original!.bytes, _original);
    expect(files.last.original, isNull);
    expect(await _size(tester, files.first.bytes), (200, 300));
  });
}
