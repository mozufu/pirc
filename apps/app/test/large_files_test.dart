import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/platform/files.dart';
import 'package:pirc_app/src/work/composer/attachments.dart';
import 'package:pirc_client/pirc_client.dart';

import 'support/file_host.dart';
import 'support/first_send.dart';
import 'support/harness.dart';
import 'support/second_tab_session.dart';

final _content = Uint8List.fromList(
  List.generate(3 * filePiece + 500, (at) => at % 251),
);

XFile _file(String name, Uint8List bytes) =>
    XFile.fromData(bytes, name: name, path: name);

PendingAttachment _large({String id = 'large-1'}) => PendingAttachment.large(
  id: id,
  name: 'disk.img',
  mimeType: 'application/octet-stream',
  source: PickedSource(_file('disk.img', _content), _content.length),
);

final _picker = filePickerProvider.overrideWithValue(
  () async => AttachmentPick([_large()]),
);

Future<void> _attach(WidgetTester tester) async {
  await tester.tap(find.byTooltip('Attach files'));
  await tester.pumpAndSettle();
}

void main() {
  const limits = FileLimits(maxBytes: 4, largeBytes: 10);

  test(
    'small files are read, larger ones later, and the rest say why',
    () async {
      final pick = await takeFiles([
        _file('small.txt', Uint8List(4)),
        _file('large.zip', Uint8List(10)),
        _file('huge.zip', Uint8List(11)),
      ], limits);
      expect(
        [for (final f in pick.files) (f.name, f.bytes.length, f.byteSize)],
        [('small.txt', 4, 4), ('large.zip', 0, 10)],
      );
      expect(pick.files.last.mimeType, 'application/zip');
      expect(
        [for (final f in pick.refused) (f.name, f.reason)],
        [('huge.zip', RefusedFile.tooLarge)],
      );
      final many = await takeFiles([
        for (var i = 0; i < 17; i++) _file('$i.txt', Uint8List(1)),
      ], limits);
      expect(many.files, hasLength(16));
      expect(many.refused.single.reason, RefusedFile.tooMany);
    },
  );

  test('a large file is read in parts, also for its hash', () async {
    final declared = await _large().declare();
    expect(declared.byteSize, _content.length);
    expect(declared.sha256, sha256.convert(_content).toString());
    final source = _large().content;
    expect(
      await source.read(filePiece, filePiece + 3),
      _content.sublist(filePiece, filePiece + 3),
    );
  });

  test('a file that got shorter meanwhile is refused', () async {
    final source = PickedSource(_file('a', Uint8List(5)), 9);
    await expectLater(
      source.read(0, 9),
      throwsA(
        isA<ApiError>().having((e) => e.code, 'code', 'picked_file_changed'),
      ),
    );
  });

  ControlledSession session(WidgetTester tester) => ControlledSession(tester)
    ..gateway.capabilities = capabilitiesJson(largeFiles: 100 * 1024 * 1024);

  appTest('a large file goes to the host in pieces and goes on after a break', (
    tester,
  ) async {
    final s = session(tester);
    final host = FakeFileHost(s.gateway)..lostPieces.add(3);
    await s.open(overrides: [_picker]);
    await s.type('Hello');
    await _attach(tester);
    expect(find.text('disk.img'), findsOneWidget);
    await s.press();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Uploading disk.img: 66%'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();

    expect(host.offsets, [
      0,
      filePiece,
      2 * filePiece,
      2 * filePiece,
      3 * filePiece,
    ]);
    expect(host.received['large-1']!.toBytes(), _content);
    expect(
      host.announced['large-1']!['sha256'],
      sha256.convert(_content).toString(),
    );
    expect(s.acceptedTexts, ['Hello']);
    final command =
        s.gateway.requests.lastWhere((r) => r.path.endsWith('/commands')).json!
            as Map;
    expect('$command', contains('upload-of-large-1'));
  });

  appTest('Cancel ends the sending; the message stays a draft', (tester) async {
    final s = session(tester);
    final host = FakeFileHost(s.gateway)..lostPieces.addAll([2, 3, 4, 5]);
    await s.open(overrides: [_picker]);
    await s.type('Hello');
    await _attach(tester);
    await s.press();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.byKey(const ValueKey('upload-cancel')));
    await tester.pumpAndSettle();

    expect(find.textContaining('Uploading'), findsNothing);
    expect(host.removed, ['large-1']);
    expect(s.acceptedTexts, isEmpty);
    expect(find.text('disk.img'), findsOneWidget);
    expect(find.text('Hello'), findsOneWidget);

    host.lostPieces.clear();
    await s.press();
    await tester.pumpAndSettle();
    expect(s.acceptedTexts, ['Hello']);
  });

  appTest('a host that is away says so before anything is sent', (
    tester,
  ) async {
    final s = session(tester);
    final host = FakeFileHost(s.gateway)..away = true;
    await s.open(overrides: [_picker]);
    await s.type('Hello');
    await _attach(tester);
    await s.press();
    await tester.pumpAndSettle();
    expect(find.textContaining('disk.img: Node is offline'), findsOneWidget);
    expect(host.offsets, isEmpty);
    expect(s.acceptedTexts, isEmpty);
  });

  appTest('an older host still takes what fits in one request', (tester) async {
    final s = session(tester);
    FakeFileHost(s.gateway).old = true;
    await s.open(
      overrides: [
        filePickerProvider.overrideWithValue(
          () async => AttachmentPick([
            PendingAttachment(
              id: 'f1',
              name: 'notes.bin',
              mimeType: 'application/octet-stream',
              bytes: Uint8List(2 * filePiece),
            ),
          ]),
        ),
      ],
    );
    await s.type('Hello');
    await _attach(tester);
    await s.press();
    await tester.pumpAndSettle();
    expect(
      s.gateway.requests.where((r) => r.path.endsWith('/uploads')),
      hasLength(1),
    );
    expect(s.acceptedTexts, ['Hello']);
  });

  appTest('the first message of a conversation takes a large file', (
    tester,
  ) async {
    final gateway = FakeGateway(
      capabilities: capabilitiesJson(largeFiles: 100 * 1024 * 1024),
    );
    gateway.json['GET /api/sessions'] = (_) => {'sessions': <Object?>[]};
    final offsets = <int>[];
    final kept = BytesBuilder();
    var broken = false;
    gateway.routes.insert(0, (request) {
      if (!request.path.contains('/attachments/')) return null;
      final offset = int.parse(request.query['offset']!);
      offsets.add(offset);
      if (offsets.length == 2 && !broken) {
        broken = true;
        throw const TransportException('The connection broke');
      }
      kept.add(request.bytes!);
      // The last piece is answered as the whole file is.
      return kept.length == _content.length
          ? null
          : reply(200, {'received': kept.length});
    });
    final submissions = FakeSubmissions(gateway);
    await pumpApp(
      tester,
      gateway: gateway,
      location: '/work?open=new',
      reduceMotion: true,
      overrides: [_picker],
    );
    await pickWorkspace(tester);
    await tester.tap(newConversationField);
    await tester.pumpAndSettle();
    await _attach(tester);
    await tester.enterText(newConversationField, 'Hello');
    await tester.pump();
    await tester.tap(find.byTooltip('Send'));
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    await tester.pumpAndSettle();
    expect(kept.toBytes(), _content);
    expect(offsets, [0, filePiece, filePiece, 2 * filePiece, 3 * filePiece]);
    expect(submissions.delivered, ['Hello']);
  });
}
