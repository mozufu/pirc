import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_app/src/files/desktop_destination_io.dart';
import 'package:pirc_app/src/files/file_destinations.dart';
import 'package:pirc_app/src/files/saves.dart';
import 'package:pirc_app/src/files/shared_files.dart';
import 'package:pirc_app/src/platform/files.dart';
import 'package:pirc_app/src/platform/web_page.dart';
import 'package:pirc_app/src/work/sent_files.dart';
import 'package:pirc_client/pirc_client.dart';

import 'support/file_host.dart';
import 'support/harness.dart';
import 'support/pictures.dart';
import 'support/session_fixture.dart';

const _upload = 'upload_0a1b2c3d-0000-4000-8000-00000000abcd';
final _bytes = Uint8List.fromList(
  List.generate(3 * filePiece + 7, (at) => at % 249),
);

/// A 1 x 1 picture.
const _png =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk'
    'YPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==';

Future<(FixtureSession, FakeFileHost, ProviderContainer)> _open(
  WidgetTester tester, {
  FakeFilesPlatform? files,
  bool supported = true,
  bool panel = true,
  List overrides = const [],
  void Function(FixtureSession session)? change,
}) async {
  final s = FixtureSession('joined-mid-stream.json');
  change?.call(s);
  final gateway = s.install();
  s.gateway = gateway;
  if (supported) {
    gateway.capabilities = capabilitiesJson(largeFiles: 100 * 1024 * 1024);
  }
  gateway.json['GET /api/sessions/s2/files'] = (request) => {
    'path': request.query['path'] ?? '',
    'entries': request.query['path'] == null
        ? [
            {'name': 'lib', 'kind': 'dir'},
            {'name': 'link', 'kind': 'symlink'},
            {'name': 'data.bin', 'kind': 'file', 'size': _bytes.length},
          ]
        : [
            {'name': 'main.dart', 'kind': 'file', 'size': 20},
          ],
    'truncated': false,
  };
  final host = FakeFileHost(gateway)
    ..files['data.bin'] = _bytes
    ..sent[_upload] = _bytes;
  final container = await pumpApp(
    tester,
    gateway: gateway,
    location: panel ? '/work?open=s2&side=panel:files' : '/work?open=s2',
    reduceMotion: true,
    files: files,
    overrides: overrides.cast(),
  );
  await tester.pumpAndSettle();
  return (s, host, container);
}

Future<void> _choose(WidgetTester tester, String name, String place) async {
  await tester.tap(find.byTooltip('Save $name').last);
  await tester.pumpAndSettle();
  await tester.tap(find.text(place));
  await tester.pump();
}

void main() {
  appTest('a file goes to Downloads a part at a time', (tester) async {
    final files = FakeFilesPlatform();
    final (_, host, _) = await _open(tester, files: files);
    await _choose(tester, 'data.bin', 'Save to Downloads');
    await tester.pumpAndSettle();

    final saved = files.saveFiles.single;
    expect(saved.place, SavePlace.downloads);
    expect(saved.bytes.toBytes(), _bytes);
    expect(files.finished, [0]);
    expect(files.discarded, isEmpty);
    expect(host.ranges.length, greaterThan(1));
    expect(find.text('Saved as data.bin'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
  });

  appTest('a break goes on, with how far it is and Cancel', (tester) async {
    final files = FakeFilesPlatform();
    final (_, host, container) = await _open(tester, files: files);
    host.lostParts.add(2);
    await _choose(tester, 'data.bin', 'Save to…');
    await tester.pump(const Duration(milliseconds: 300));
    expect(container.read(savesProvider).values.single.progress, isNotNull);
    expect(find.byTooltip('Cancel saving data.bin'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(files.saveFiles.single.bytes.toBytes(), _bytes);
    expect(files.saveFiles.single.place, SavePlace.document);
    await tester.pump(const Duration(seconds: 3));
  });

  appTest('Cancel leaves nothing behind', (tester) async {
    final files = FakeFilesPlatform();
    final (_, host, container) = await _open(tester, files: files);
    host.lostParts.addAll([2, 3, 4, 5, 6]);
    await _choose(tester, 'data.bin', 'Save to Downloads');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byTooltip('Cancel saving data.bin'));
    await tester.pumpAndSettle();
    expect(files.discarded, [0]);
    expect(files.finished, isEmpty);
    expect(container.read(savesProvider), isEmpty);
    expect(find.byTooltip('Save data.bin'), findsWidgets);
    expect(find.textContaining('Could not save'), findsNothing);
    // The wait after the break runs out.
    await tester.pump(const Duration(seconds: 30));
  });

  appTest('a host that is away, and a full phone, say so', (tester) async {
    final files = FakeFilesPlatform();
    final (_, host, _) = await _open(tester, files: files);
    host.away = true;
    await _choose(tester, 'data.bin', 'Save to Downloads');
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Could not save data.bin: Node is offline'),
      findsOneWidget,
    );
    expect(files.discarded, [0]);
    await tester.pump(const Duration(seconds: 7));
    await tester.pumpAndSettle();

    host.away = false;
    files.full = true;
    await _choose(tester, 'data.bin', 'Save to Downloads');
    await tester.pumpAndSettle();
    expect(find.textContaining('may have no room'), findsOneWidget);
    expect(files.discarded, [0, 1]);
    await tester.pump(const Duration(seconds: 7));
  });

  appTest('a place the user gives up at is no failure', (tester) async {
    final files = FakeFilesPlatform()..cancelledPlaces.add(SavePlace.document);
    final (_, host, _) = await _open(tester, files: files);
    await _choose(tester, 'data.bin', 'Save to…');
    await tester.pumpAndSettle();
    expect(host.ranges, isEmpty);
    expect(find.textContaining('Could not save'), findsNothing);
  });

  appTest('a folder is shared as the zip its host makes', (tester) async {
    final files = FakeFilesPlatform();
    final (_, host, _) = await _open(tester, files: files);
    host
      ..zip = Uint8List.fromList([1, 2, 3])
      ..zipSteps = 2;
    await _choose(tester, 'lib.zip', 'Share');
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    await tester.pumpAndSettle();
    final shared = files.saveFiles.single;
    expect((shared.place, shared.name), (SavePlace.share, 'lib.zip'));
    expect(shared.mimeType, 'application/zip');
    expect(shared.bytes.toBytes(), [1, 2, 3]);
    expect(host.endedZips, ['zip-1']);
    expect(find.textContaining('Saved as'), findsNothing);
  });

  appTest('the open folder and the open file have Save in the path bar', (
    tester,
  ) async {
    await _open(tester, files: FakeFilesPlatform());
    final bar = find.byKey(const ValueKey('files-save'));
    expect(
      find.descendant(of: bar, matching: find.byIcon(LucideIcons.download)),
      findsOneWidget,
    );
    await tester.tap(find.text('lib'));
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: bar, matching: find.byTooltip('Save lib.zip')),
      findsOneWidget,
    );
    // Nothing is saved of a link.
    expect(find.byTooltip('Save link'), findsNothing);
  });

  appTest('a Gateway before the feature offers nothing', (tester) async {
    await _open(tester, files: FakeFilesPlatform(), supported: false);
    expect(find.text('data.bin'), findsOneWidget);
    expect(find.byIcon(LucideIcons.download), findsNothing);
  });

  appTest('a browser saves the file itself once the host has answered', (
    tester,
  ) async {
    final page = FakeWebPage();
    final (_, host, _) = await _open(
      tester,
      overrides: [
        fileDestinationsProvider.overrideWithValue(null),
        webPageProvider.overrideWithValue(page),
      ],
    );
    await tester.tap(find.byTooltip('Save data.bin'));
    await tester.pumpAndSettle();
    expect(host.ranges, ['bytes=0-0']);
    final (address, name) = page.downloads.single;
    expect(name, 'data.bin');
    expect(address.path, '/api/sessions/s2/files/download');
    expect(address.queryParameters, {
      'path': 'data.bin',
      'client': clientHeaderValue(),
    });

    host.away = true;
    await tester.tap(find.byTooltip('Save data.bin'));
    await tester.pumpAndSettle();
    expect(page.downloads, hasLength(1));
    expect(find.textContaining('Node is offline'), findsOneWidget);
    await tester.pump(const Duration(seconds: 7));
  });

  group('the save panel of a Mac', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('save-files'));
    tearDown(() => dir.deleteSync(recursive: true));

    test('a file takes its place once it is complete', () async {
      final place = File('${dir.path}/notes.txt')..writeAsStringSync('before');
      final waiting = Directory('${dir.path}/waiting')..createSync();
      final destinations = DesktopDestinations(
        choose: (name) async => place.path,
        waiting: waiting,
      );
      final broken = await destinations.open(
        SavePlace.document,
        name: 'notes.txt',
        mimeType: 'text/plain',
      );
      await broken!.write(utf8.encode('half'));
      await broken.discard();
      expect(place.readAsStringSync(), 'before');

      final sink = await destinations.open(
        SavePlace.document,
        name: 'notes.txt',
        mimeType: 'text/plain',
      );
      await sink!.write(utf8.encode('af'));
      await sink.write(utf8.encode('ter'));
      expect(place.readAsStringSync(), 'before');
      expect(await sink.finish(), 'notes.txt');
      expect(place.readAsStringSync(), 'after');
      expect(waiting.listSync(), isEmpty);
    });

    test('nothing is made when the user gives up', () async {
      final destinations = DesktopDestinations(
        choose: (_) async => null,
        waiting: dir,
      );
      expect(
        await destinations.open(
          SavePlace.document,
          name: 'a',
          mimeType: 'text/plain',
        ),
        isNull,
      );
      expect(dir.listSync(), isEmpty);
    });
  });

  test('the note about files is not what the user wrote', () {
    const note = 'Attached file(s) available to read from the workspace:';
    expect(
      sentFilesOf('Look\n\n$note\n- .pirc/uploads/$_upload-a b-c.txt'),
      isA<(String, List<SentFile>)>()
          .having((r) => r.$1, 'text', 'Look')
          .having((r) => r.$2, 'files', [const SentFile(_upload, 'a b-c.txt')]),
    );
    expect(sentFilesOf('\n\n$note\n- /home/a/.pirc/uploads/$_upload-x\n').$2, [
      const SentFile(_upload, 'x'),
    ]);
    for (final text in [
      'Look',
      '$note\n- something else',
      '\n\n$note\n- .pirc/uploads/$_upload-a\nand more',
    ]) {
      expect(sentFilesOf(text).$1, text);
      expect(sentFilesOf(text).$2, isEmpty);
    }
  });

  appTest('a message shows its files and pictures, each with Save', (
    tester,
  ) async {
    final files = FakeFilesPlatform();
    await _open(
      tester,
      files: files,
      panel: false,
      change: (s) => s.snapshot['history'] = [
        {
          'id': 'h1',
          'role': 'user',
          'content': [
            {
              'type': 'text',
              'text':
                  'Look at this\n\nAttached file(s) available to read from '
                  'the workspace:\n- .pirc/uploads/$_upload-report.pdf',
            },
            {'type': 'image', 'mimeType': 'image/png', 'data': _png},
          ],
        },
      ],
    );
    expect(find.textContaining('Attached file'), findsNothing);
    expect(find.text('report.pdf'), findsOneWidget);
    await _choose(tester, 'report.pdf', 'Save to Downloads');
    await tester.pumpAndSettle();
    expect(files.saveFiles.single.name, 'report.pdf');
    expect(files.saveFiles.single.bytes.toBytes(), _bytes);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();

    await tester.tap(find.byType(Image).last);
    await tester.pumpAndSettle();
    await _choose(tester, 'image.png', 'Save to Downloads');
    await tester.pumpAndSettle();
    expect(files.saveFiles.last.name, 'image.png');
    expect(files.saveFiles.last.bytes.toBytes(), base64Decode(_png));
    await tester.pump(const Duration(seconds: 3));
  });

  appTest('what an agent hands over stands below its steps, with Save', (
    tester,
  ) async {
    final files = FakeFilesPlatform();
    Map<String, Object?> call(String id) => {
      'type': 'toolCall',
      'id': id,
      'name': 'send_file',
      'arguments': {'path': 'out/$id'},
    };
    Map<String, Object?> result(
      String id,
      Map<String, Object?>? file, {
      bool failed = false,
    }) => {
      'role': 'toolResult',
      'toolCallId': id,
      'toolName': 'send_file',
      'content': [
        {'type': 'text', 'text': failed ? 'No such file' : 'Sent'},
      ],
      'details': {'file': ?file},
      'isError': failed,
      'timestamp': 1700,
    };
    final (_, host, _) = await _open(
      tester,
      files: files,
      panel: false,
      change: (s) => s.snapshot['history'] = [
        {
          'role': 'assistant',
          'content': [
            {'type': 'text', 'text': 'Here they are'},
            call('report'),
            call('photo'),
            call('missing'),
          ],
          'timestamp': 1600,
          'stopReason': 'toolUse',
        },
        result('report', {
          'uploadId': _upload,
          'name': 'report.pdf',
          'mimeType': 'application/pdf',
          'byteSize': _bytes.length,
        }),
        result('photo', {
          'uploadId': 'upload_photo',
          'name': 'photo.png',
          'mimeType': 'image/png',
          'byteSize': 70,
          'width': 90,
          'height': 60,
        }),
        result('missing', null, failed: true),
      ],
    );
    host.sent['upload_photo'] = pngBytes(90, 60);
    await decodePictures(tester);
    expect(find.byType(FileCard), findsOneWidget);
    expect(find.text('report.pdf'), findsOneWidget);
    expect(find.byKey(const ValueKey('shared-picture')), findsOneWidget);
    await _choose(tester, 'report.pdf', 'Save to Downloads');
    await tester.pumpAndSettle();
    expect(files.saveFiles.single.bytes.toBytes(), _bytes);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
  });
}
