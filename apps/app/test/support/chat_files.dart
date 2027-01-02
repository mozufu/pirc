import 'dart:typed_data';

import 'package:pirc_app/src/work/composer/attachments.dart';
import 'package:pirc_client/pirc_client.dart';

import 'chat_fixtures.dart';
import 'harness.dart';
import 'work_fixtures.dart';

/// The Gateway's part of files in Chat, for `t-butler` of a
/// [ConversationFixture]: it takes them in pieces, puts them on the messages
/// that name them and gives them to read.
class FakeChatFiles {
  FakeChatFiles(FakeGateway gateway, this.fixture, {this.thread = 't-butler'}) {
    gateway.json.remove('POST /api/threads/$thread/messages');
    gateway.routes.insert(0, _answer);
  }

  final ConversationFixture fixture;
  final String thread;

  final contents = <String, Uint8List>{};
  final known = <String, Map<String, Object?>>{};
  final received = <String, BytesBuilder>{};
  final sent = <String>{};
  final removed = <String>[];
  final reads = <String>[];
  final posts = <Map<String, Object?>>[];

  /// Pieces lost on the way, counted over all of them.
  final lostPieces = <int>{};
  int pieces = 0;

  /// The next message is saved, and its answer lost.
  bool losesAnswer = false;

  /// Reads of a picture fail while set.
  bool away = false;

  /// A file the Gateway has already, as [messageJson] shows it.
  Map<String, Object?> file(
    String id,
    String name,
    Uint8List bytes, {
    String mimeType = 'application/octet-stream',
    int? width,
    int? height,
  }) {
    contents[id] = bytes;
    sent.add(id);
    return known[id] = {
      'id': id,
      'name': name,
      'mimeType': mimeType,
      'byteSize': bytes.length,
      'width': ?width,
      'height': ?height,
    };
  }

  ApiResponse _state(String id) {
    final size = known[id]!['byteSize']! as int;
    final there = contents[id]?.length ?? received[id]!.length;
    return reply(200, {
      'file': {
        'id': id,
        'byteSize': size,
        'received': there,
        'pieceBytes': 1024 * 1024,
        'ready': contents.containsKey(id),
      },
    });
  }

  ApiResponse? _answer(ApiRequest request) {
    final base = '/api/threads/$thread/';
    if (!request.path.startsWith(base)) return null;
    switch (request.path.substring(base.length).split('/')) {
      case ['files']:
        final body = (request.json! as Map).cast<String, Object?>();
        final id = body['fileId']! as String;
        if (sent.contains(id)) {
          return apiError(409, 'file_exists', 'Another file has this ID');
        }
        known[id] = {
          'id': id,
          'name': body['name'],
          'mimeType': body['mimeType'],
          'byteSize': body['byteSize'],
        };
        received.putIfAbsent(id, BytesBuilder.new);
        return _state(id);
      case ['files', final id] when request.method == 'DELETE':
        removed.add(id);
        received.remove(id);
        return const ApiResponse(204, []);
      case ['files', final id]:
        pieces++;
        if (lostPieces.contains(pieces)) {
          throw const TransportException('The connection broke');
        }
        final kept = received[id]!..add(request.bytes!);
        request.onProgress?.call(request.bytes!.length, request.bytes!.length);
        if (kept.length == known[id]!['byteSize']) {
          contents[id] = kept.toBytes();
        }
        return _state(id);
      case ['files', final id, 'content']:
        reads.add(id);
        if (away) return apiError(503, 'unavailable', 'Away');
        return _part(request, contents[id]!);
      case ['messages'] when request.method == 'POST':
        final body = (request.json! as Map).cast<String, Object?>();
        posts.add(body);
        final ids = (body['fileIds'] as List? ?? const []).cast<String>();
        sent.addAll(ids);
        final words = body['body']! as String;
        final message = {
          ...messageJson(
            (fixture.messages.last['seq']! as int) + 1,
            words.isEmpty
                ? [for (final id in ids) known[id]!['name']].join(', ')
                : words,
            authorKind: 'user',
            threadId: thread,
            createdAt: at(10, 59),
          ),
          if (ids.isNotEmpty) 'files': [for (final id in ids) known[id]],
          if (words.isEmpty) 'onlyFiles': true,
        };
        fixture.messages.add(message);
        if (losesAnswer) {
          losesAnswer = false;
          throw const TransportException('The connection broke');
        }
        return reply(200, {
          'message': message,
          'woken': ['p-butler'],
          'refused': <Object?>[],
        });
    }
    return null;
  }

  ApiResponse _part(ApiRequest request, Uint8List file) {
    final match = RegExp(
      r'^bytes=(\d+)-(\d+)$',
    ).firstMatch(request.headers['Range']!)!;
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

/// A picked file that fits in memory.
PendingAttachment pickedFile(String id, String name, Uint8List bytes) =>
    PendingAttachment(
      id: id,
      name: name,
      mimeType: mimeTypeOf(name),
      bytes: bytes,
    );
