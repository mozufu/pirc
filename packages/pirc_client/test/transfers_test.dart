import 'dart:convert';
import 'dart:typed_data';

import 'package:pirc_client/pirc_client.dart';
import 'package:test/test.dart';

import 'support/fakes.dart';

const _piece = 1000;
const _now = [Duration.zero, Duration.zero, Duration.zero];

Uint8List _content(int length) =>
    Uint8List.fromList(List.generate(length, (at) => at % 251));

ApiResponse _json(int status, Object? body) =>
    ApiResponse(status, utf8.encode(jsonEncode(body)));

/// A host that keeps one file, with the breaks a test asks for.
class _Host {
  _Host(this.size);
  final int size;
  final kept = BytesBuilder();
  final offsets = <int>[];
  int begun = 0;
  bool removed = false;

  /// What happens to the next pieces: null takes it.
  final next = <Object?>[];

  ApiResponse _state() => _json(200, {
    'transfer': {
      'id': 'file-1',
      'byteSize': size,
      'received': kept.length,
      'pieceBytes': _piece,
      if (kept.length == size) 'upload': {'id': 'upload-1'},
    },
  });

  Future<ApiResponse> answer(ApiRequest request) async {
    if (request.method == 'DELETE') {
      removed = true;
      return const ApiResponse(204, []);
    }
    if (request.method == 'POST') {
      begun++;
      return _state();
    }
    final offset = int.parse(request.query['offset']!);
    offsets.add(offset);
    final event = next.isEmpty ? null : next.removeAt(0);
    if (event == 'lost') throw const TransportException('gone');
    if (event == 'damaged') {
      kept.clear();
      return _json(409, {
        'error': {'code': 'transfer_damaged', 'message': 'again'},
      });
    }
    if (event is ApiResponse) return event;
    if (offset != kept.length) {
      return _json(409, {
        'error': {
          'code': 'transfer_offset',
          'message': 'next',
          'details': {'received': kept.length},
        },
      });
    }
    kept.add(request.bytes!);
    request.onProgress?.call(request.bytes!.length, request.bytes!.length);
    if (event == 'answer lost') throw const TransportException('gone');
    return _state();
  }
}

Future<String> _send(
  _Host host,
  List<int> bytes, {
  UploadProgress? onProgress,
  TransferCancel? cancel,
}) => TransfersApi(ApiClient(FakeTransport(onSend: host.answer)), waits: _now)
    .send(
      's1',
      id: 'file-1',
      name: 'disk.img',
      mimeType: 'application/octet-stream',
      sha256: 'a' * 64,
      source: BytesSource(bytes),
      onProgress: onProgress,
      cancel: cancel,
    );

void main() {
  test('a file goes piece by piece and says how far it is', () async {
    final bytes = _content(2500);
    final host = _Host(2500);
    final seen = <int>[];
    expect(
      await _send(
        host,
        bytes,
        onProgress: (sent, total) {
          expect(total, 2500);
          seen.add(sent);
        },
      ),
      'upload-1',
    );
    expect(host.kept.toBytes(), bytes);
    expect(host.offsets, [0, 1000, 2000]);
    expect(seen, [1000, 2000, 2500, 2500]);
  });

  test('a file for Chat goes the same way, to the Gateway', () async {
    final bytes = _content(2500);
    final kept = BytesBuilder();
    final asked = <String>[];
    ApiResponse state() => _json(200, {
      'file': {
        'id': 'file-1',
        'byteSize': 2500,
        'received': kept.length,
        'pieceBytes': _piece,
        'ready': kept.length == 2500,
      },
    });
    final api = TransfersApi(
      ApiClient(
        FakeTransport(
          onSend: (request) async {
            asked.add('${request.method} ${request.path}');
            if (request.method == 'POST') {
              expect((request.json! as Map)['fileId'], 'file-1');
            } else {
              kept.add(request.bytes!);
            }
            return state();
          },
        ),
      ),
      waits: _now,
    );
    Future<String> send() => api.sendToThread(
      't 1',
      id: 'file-1',
      name: 'plan.pdf',
      mimeType: 'application/pdf',
      sha256: 'a' * 64,
      source: BytesSource(bytes),
    );
    expect(await send(), 'file-1');
    expect(kept.toBytes(), bytes);
    expect(asked, [
      'POST /api/threads/t%201/files',
      for (var i = 0; i < 3; i++) 'PUT /api/threads/t%201/files/file-1',
    ]);
    // It is there: nothing is sent again.
    asked.clear();
    await send();
    expect(asked, hasLength(1));
  });

  test('it goes on where the host is after a break', () async {
    final bytes = _content(3000);
    final host = _Host(3000)..next.addAll([null, 'lost', 'answer lost']);
    expect(await _send(host, bytes), 'upload-1');
    expect(host.kept.toBytes(), bytes);
    // The second piece was lost; then only its answer, so the host names the
    // place of the third.
    expect(host.offsets, [0, 1000, 1000, 1000, 2000]);
  });

  test('a later try goes on, and a file that is there is not sent', () async {
    final bytes = _content(2000);
    final host = _Host(2000)
      ..next.addAll([null, for (var i = 0; i < 4; i++) 'lost']);
    await expectLater(_send(host, bytes), throwsA(isA<TransportException>()));
    host.offsets.clear();
    expect(await _send(host, bytes), 'upload-1');
    expect(host.offsets, [1000]);
    host.offsets.clear();
    expect(await _send(host, bytes), 'upload-1');
    expect(host.offsets, isEmpty);
  });

  test('a damaged file is sent again once', () async {
    final bytes = _content(1500);
    final host = _Host(1500)..next.addAll([null, 'damaged']);
    expect(await _send(host, bytes), 'upload-1');
    expect(host.offsets, [0, 1000, 0, 1000]);
    final bad = _Host(1500)..next.addAll([null, 'damaged', null, 'damaged']);
    await expectLater(
      _send(bad, bytes),
      throwsA(
        isA<ApiError>().having((e) => e.code, 'code', 'transfer_damaged'),
      ),
    );
  });

  test('a refusal ends it, and Cancel removes what is there', () async {
    final full = _Host(1500)
      ..next.add(
        _json(507, {
          'error': {'code': 'no_space', 'message': 'full'},
        }),
      );
    await expectLater(
      _send(full, _content(1500)),
      throwsA(isA<ApiError>().having((e) => e.code, 'code', 'no_space')),
    );
    expect(full.offsets, [0]);

    final host = _Host(3000);
    final cancel = TransferCancel();
    await expectLater(
      _send(
        host,
        _content(3000),
        cancel: cancel,
        onProgress: (_, _) => cancel.cancel(),
      ),
      throwsA(isA<TransferCancelled>()),
    );
    await pumpEventQueue();
    expect(host.removed, isTrue);
    expect(host.offsets, [0]);
  });

  group('download', () {
    late List<int> file;
    late String tag;
    late List<String> ranges;
    final breaks = <int>{};

    Future<ApiResponse> answer(ApiRequest request) async {
      expect(request.query, {'path': 'out/a b.bin'});
      ranges.add(request.headers['Range']!);
      if (breaks.contains(ranges.length)) {
        throw const TransportException('gone');
      }
      final match = RegExp(r'^bytes=(\d+)-(\d+)$').firstMatch(ranges.last)!;
      final from = int.parse(match[1]!);
      final to = int.parse(match[2]!) + 1;
      if (from >= file.length) {
        return ApiResponse(
          416,
          const [],
          headers: {'content-range': 'bytes */${file.length}'},
        );
      }
      final end = to < file.length ? to : file.length;
      return ApiResponse(
        206,
        file.sublist(from, end),
        headers: {
          'etag': tag,
          'content-range': 'bytes $from-${end - 1}/${file.length}',
        },
      );
    }

    TransfersApi api() =>
        TransfersApi(ApiClient(FakeTransport(onSend: answer)), waits: _now);
    final target = TransfersApi.workspaceFile('s1', 'out/a b.bin');

    setUp(() {
      file = _content(5 * 1024 * 1024);
      tag = '"one"';
      ranges = [];
      breaks.clear();
    });

    Future<List<int>> read({void Function(int, int)? onProgress}) async {
      final out = BytesBuilder();
      final size = await api().download(
        target,
        write: (bytes) async => out.add(bytes),
        onProgress: onProgress,
      );
      expect(size, out.length);
      return out.toBytes();
    }

    test('goes on after a break and joins one file', () async {
      breaks.add(2);
      final seen = <int>[];
      expect(
        await read(onProgress: (received, total) => seen.add(received)),
        file,
      );
      expect(seen.last, file.length);
      expect(ranges[1].split('-').first, ranges[2].split('-').first);
    });

    test('a host that is away is told at once', () async {
      breaks.add(1);
      await expectLater(read(), throwsA(isA<TransportException>()));
      expect(ranges, hasLength(1));
    });

    test('never joins two states of a file', () async {
      await expectLater(
        read(onProgress: (_, _) => tag = '"two"'),
        throwsA(isA<ApiError>().having((e) => e.code, 'code', 'file_changed')),
      );
    });

    test('an empty file is a file', () async {
      file = [];
      expect(await read(), isEmpty);
    });
  });

  test('a folder is waited for, and a refusal says why', () async {
    var asked = 0;
    final seen = <(int, int)>[];
    Object? archive(int done, {bool ready = false}) => {
      'archive': {
        'id': 'archive-1',
        'name': 'site.zip',
        'totalBytes': 10,
        'doneBytes': done,
        'ready': ready,
        'leftOut': 2,
      },
    };
    final api = TransfersApi(
      ApiClient(
        FakeTransport(
          onSend: (request) async {
            if (request.method == 'POST') {
              expect(request.json, {'path': 'site'});
              return _json(200, archive(0));
            }
            expect(request.path, '/api/sessions/s1/archives/archive-1');
            return _json(200, archive(5 * ++asked, ready: asked == 2));
          },
        ),
      ),
    );
    final made = await api.folder(
      's1',
      'site',
      every: Duration.zero,
      onProgress: (done, total) => seen.add((done, total)),
    );
    expect((made.name, made.leftOut), ('site.zip', 2));
    expect(seen, [(0, 10), (5, 10)]);
  });
}
