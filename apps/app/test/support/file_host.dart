import 'dart:typed_data';

import 'package:pirc_client/pirc_client.dart';

import 'harness.dart';

const filePiece = 1024 * 1024;

/// A host that takes files in pieces and gives them to save, with the breaks
/// a test asks for.
class FakeFileHost {
  FakeFileHost(FakeGateway gateway, {this.session = 's2'}) {
    gateway.routes.insert(0, _answer);
  }

  final String session;

  /// What arrived, by transfer ID.
  final received = <String, BytesBuilder>{};
  final announced = <String, Map<String, Object?>>{};
  final offsets = <int>[];
  final removed = <String>[];

  /// The host runs a version before the feature.
  bool old = false;
  bool away = false;

  /// The pieces that are lost on the way, counted over all of them.
  final lostPieces = <int>{};
  int pieces = 0;

  /// Called before a piece is taken.
  void Function(int piece)? onPiece;

  /// What can be saved, by path, and the requests for it.
  final files = <String, Uint8List>{};
  final sent = <String, Uint8List>{};
  Uint8List? zip;
  int zipSteps = 1;
  final ranges = <String>[];
  final lostParts = <int>{};
  final endedZips = <String>[];

  ApiResponse _transfer(String id) {
    final size = announced[id]!['byteSize']! as int;
    final there = received[id]!.length;
    return reply(200, {
      'transfer': {
        'id': id,
        'byteSize': size,
        'received': there,
        'pieceBytes': filePiece,
        if (there == size) 'upload': {'id': 'upload-of-$id'},
      },
    });
  }

  ApiResponse? _answer(ApiRequest request) {
    final base = '/api/sessions/$session/';
    if (!request.path.startsWith(base)) return null;
    final rest = request.path.substring(base.length).split('/');
    final ours =
        rest.first == 'transfers' ||
        rest.first == 'archives' ||
        (rest.first == 'files' && rest.last == 'download') ||
        (rest.first == 'uploads' && rest.last == 'content');
    if (!ours) return null;
    if (away) return apiError(503, 'node_offline', 'Node is offline');
    if (old) {
      return apiError(409, 'large_files_unsupported', 'This host is older');
    }
    switch (rest) {
      case ['transfers']:
        final body = (request.json! as Map).cast<String, Object?>();
        final id = body['transferId']! as String;
        announced[id] = body;
        received.putIfAbsent(id, BytesBuilder.new);
        return _transfer(id);
      case ['transfers', final id] when request.method == 'DELETE':
        removed.add(id);
        received.remove(id);
        return const ApiResponse(204, []);
      case ['transfers', final id]:
        final offset = int.parse(request.query['offset']!);
        offsets.add(offset);
        pieces++;
        onPiece?.call(pieces);
        if (lostPieces.contains(pieces)) {
          throw const TransportException('The connection broke');
        }
        final kept = received[id]!;
        if (offset != kept.length) {
          return reply(409, {
            'error': {
              'code': 'transfer_offset',
              'message': 'next',
              'details': {'received': kept.length},
            },
          });
        }
        kept.add(request.bytes!);
        request.onProgress?.call(request.bytes!.length, request.bytes!.length);
        return _transfer(id);
      case ['files', 'download']:
        return _part(request, files[request.query['path']]);
      case ['uploads', final id, 'content']:
        return _part(request, sent[id]);
      case ['archives', _, 'content']:
        return _part(request, zip);
      case ['archives', final id] when request.method == 'DELETE':
        endedZips.add(id);
        return const ApiResponse(204, []);
      case ['archives', ...]:
        final ready = zipSteps-- <= 0;
        return reply(200, {
          'archive': {
            'id': 'zip-1',
            'name': 'lib.zip',
            'totalBytes': 100,
            'doneBytes': ready ? 100 : 50,
            'ready': ready,
            'leftOut': 0,
          },
        });
    }
    return null;
  }

  ApiResponse _part(ApiRequest request, Uint8List? file) {
    if (file == null) return apiError(404, 'not_found', 'File not found');
    final range = request.headers['Range']!;
    ranges.add(range);
    if (lostParts.contains(ranges.length)) {
      throw const TransportException('The connection broke');
    }
    final match = RegExp(r'^bytes=(\d+)-(\d+)$').firstMatch(range)!;
    final from = int.parse(match[1]!);
    if (from >= file.length) return const ApiResponse(416, []);
    final end = (int.parse(match[2]!) + 1).clamp(0, file.length);
    return ApiResponse(
      206,
      Uint8List.sublistView(file, from, end),
      headers: {
        'etag': '"v1"',
        'content-range': 'bytes $from-${end - 1}/${file.length}',
      },
    );
  }
}
