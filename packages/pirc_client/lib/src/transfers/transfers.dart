/// Files of a conversation in pieces, up and down (P91): a break costs one
/// piece at most, and neither side holds a large file whole.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:meta/meta.dart' show immutable;

import '../api/sessions_api.dart';
import '../api/threads_api.dart';
import '../../pirc_client.dart' show clientHeaderValue;
import '../api_client.dart';
import '../errors.dart';
import '../json.dart';
import '../transport/policy.dart';
import '../transport/transport.dart';

/// Where a browser saves [file] from by itself. It cannot send the client
/// header, so the address says which client asks.
Uri downloadUri(Uri base, (String, Map<String, String>) file) => requestUri(
  base,
  ApiRequest(
    'GET',
    file.$1,
    query: {...file.$2, 'client': clientHeaderValue()},
  ),
);

/// What is sent: read a part at a time.
abstract interface class SendSource {
  int get length;

  /// The bytes from [start] up to [end].
  Future<List<int>> read(int start, int end);
}

/// Bytes the app already holds.
class BytesSource implements SendSource {
  const BytesSource(this.bytes);
  final List<int> bytes;

  @override
  int get length => bytes.length;

  @override
  Future<List<int>> read(int start, int end) async => bytes.sublist(start, end);
}

/// Ends a transfer that is under way.
class TransferCancel {
  final _asked = Completer<void>();

  bool get cancelled => _asked.isCompleted;

  void cancel() {
    if (!cancelled) _asked.complete();
  }

  /// Throws [TransferCancelled] once [cancel] was called.
  void check() {
    if (cancelled) throw const TransferCancelled();
  }

  /// [work], unless the transfer is cancelled first.
  Future<T> orCancelled<T>(Future<T> work) {
    unawaited(work.then<void>((_) {}, onError: (_) {}));
    return Future.any([
      work,
      _asked.future.then<T>((_) => throw const TransferCancelled()),
    ]);
  }
}

class TransferCancelled implements Exception {
  const TransferCancelled();
}

/// Whether [error] is a break that a transfer may go on after: no answer, or a
/// host that is away for a moment.
bool isTransferBreak(Object error) =>
    (error is TransportException && error is! EventSocketRefused) ||
    (error is ApiError && const {502, 503, 504}.contains(error.status));

/// How long to wait after each break in a row before going on. After the last
/// one the transfer ends with the error; a piece that arrives starts anew. A
/// transfer that never began ends at once, so that a host that is away is told
/// right then.
const transferWaits = [
  Duration(seconds: 1),
  Duration(seconds: 2),
  Duration(seconds: 4),
  Duration(seconds: 8),
  Duration(seconds: 15),
  Duration(seconds: 30),
];

/// Runs [step] until it answers true, and again after a break once it moved.
Future<void> _untilDone(
  Future<bool> Function(void Function() moved) step, {
  required List<Duration> waits,
  required TransferCancel? cancel,
  bool begun = false,
}) async {
  var breaks = 0;
  while (true) {
    cancel?.check();
    try {
      final next = step(() {
        breaks = 0;
        begun = true;
      });
      if (await (cancel?.orCancelled(next) ?? next)) return;
    } on Object catch (error) {
      if (!begun || !isTransferBreak(error) || breaks >= waits.length) {
        rethrow;
      }
      final wait = Future<void>.delayed(waits[breaks++]);
      await (cancel?.orCancelled(wait) ?? wait);
    }
  }
}

/// Sends [source] in pieces of [pieceBytes] from [from] on. [put] sends one
/// and answers what the receiver said, or how much of the file it has.
Future<T> sendPieces<T extends Object>({
  required SendSource source,
  required int pieceBytes,
  required Future<(int received, T? done)> Function(
    int offset,
    List<int> bytes,
    UploadProgress onProgress,
  )
  put,
  int from = 0,
  UploadProgress? onProgress,
  TransferCancel? cancel,
  List<Duration> waits = transferWaits,
}) async {
  final total = source.length;
  var offset = math.min(from, total);
  // A file that arrives damaged is sent again from its start, once.
  var damaged = false;
  T? answer;
  await _untilDone(
    (moved) async {
      final end = math.min(offset + pieceBytes, total);
      final bytes = await source.read(offset, end);
      cancel?.check();
      final at = offset;
      try {
        final (received, done) = await put(at, bytes, (sent, _) {
          if (cancel?.cancelled != true) onProgress?.call(at + sent, total);
        });
        if (done == null && received <= at) {
          throw const ApiError(
            502,
            'invalid_transfer',
            'The Gateway did not take the file',
          );
        }
        answer = done;
        offset = received;
        moved();
      } on ApiError catch (error) {
        final there = number(field(error.details, 'received'));
        if (error.code == 'transfer_offset' &&
            there != null &&
            there <= total &&
            there != offset) {
          // What was sent before the break had arrived, or a part is missing.
          offset = there;
        } else if (error.code == 'transfer_damaged' && !damaged) {
          damaged = true;
          offset = 0;
        } else {
          rethrow;
        }
      }
      return answer != null;
    },
    waits: waits,
    cancel: cancel,
    begun: true,
  );
  onProgress?.call(total, total);
  return answer!;
}

/// A folder the host makes a zip of.
@immutable
class FolderArchive {
  const FolderArchive({
    required this.id,
    required this.name,
    required this.totalBytes,
    required this.doneBytes,
    required this.ready,
    this.leftOut = 0,
  });

  factory FolderArchive.fromJson(Object? json) => FolderArchive(
    id: text(field(json, 'id')) ?? '',
    name: text(field(json, 'name')) ?? 'folder.zip',
    totalBytes: number(field(json, 'totalBytes')) ?? 0,
    doneBytes: number(field(json, 'doneBytes')) ?? 0,
    ready: field(json, 'ready') == true,
    leftOut: number(field(json, 'leftOut')) ?? 0,
  );

  final String id;
  final String name;
  final int totalBytes;
  final int doneBytes;
  final bool ready;

  /// Links, and what the host may not read.
  final int leftOut;
}

/// Files of a conversation: of Work to and from its host, of Chat to and from
/// the Gateway.
class TransfersApi {
  const TransfersApi(this.api, {this.waits = transferWaits});

  final ApiClient api;
  final List<Duration> waits;

  /// Sends a file to the host of a Work conversation under [id], which names
  /// it after a break and in a later try too; returns the upload ID for a
  /// command's `uploadIds`.
  Future<String> send(
    String sessionId, {
    required String id,
    required String name,
    required String mimeType,
    required String sha256,
    required SendSource source,
    UploadProgress? onProgress,
    TransferCancel? cancel,
  }) => _send(
    '${SessionsApi.path(sessionId)}/transfers',
    field: 'transfer',
    idField: 'transferId',
    done: (transfer) => text(field(field(transfer, 'upload'), 'id')),
    id: id,
    name: name,
    mimeType: mimeType,
    sha256: sha256,
    source: source,
    onProgress: onProgress,
    cancel: cancel,
  );

  /// Sends a file into the conversation [threadId] of Chat, in the same way;
  /// returns [id], for a message's `fileIds`.
  Future<String> sendToThread(
    String threadId, {
    required String id,
    required String name,
    required String mimeType,
    required String sha256,
    required SendSource source,
    UploadProgress? onProgress,
    TransferCancel? cancel,
  }) => _send(
    '${ThreadsApi.path(threadId)}/files',
    field: 'file',
    idField: 'fileId',
    done: (file) => field(file, 'ready') == true ? id : null,
    id: id,
    name: name,
    mimeType: mimeType,
    sha256: sha256,
    source: source,
    onProgress: onProgress,
    cancel: cancel,
  );

  Future<String> _send(
    String base, {
    required String field,
    required String idField,
    required String? Function(Object? transfer) done,
    required String id,
    required String name,
    required String mimeType,
    required String sha256,
    required SendSource source,
    required UploadProgress? onProgress,
    required TransferCancel? cancel,
  }) async {
    final path = '$base/${Uri.encodeComponent(id)}';
    try {
      final asked = api.post(base, {
        idField: id,
        'name': name,
        'mimeType': mimeType,
        'byteSize': source.length,
        'sha256': sha256,
      });
      final transfer = object(
        await (cancel?.orCancelled(asked) ?? asked),
      )?[field];
      if (done(transfer) case final known?) return known;
      return await sendPieces<String>(
        source: source,
        pieceBytes: number(object(transfer)?['pieceBytes']) ?? 1024 * 1024,
        from: number(object(transfer)?['received']) ?? 0,
        onProgress: onProgress,
        cancel: cancel,
        waits: waits,
        put: (offset, bytes, onProgress) async {
          final answer = object(
            await api.json(
              ApiRequest(
                'PUT',
                path,
                query: {'offset': '$offset'},
                bytes: bytes,
                contentType: 'application/octet-stream',
                onProgress: onProgress,
              ),
            ),
          )?[field];
          return (number(object(answer)?['received']) ?? 0, done(answer));
        },
      );
    } on TransferCancelled {
      unawaited(api.delete(path).then<void>((_) {}, onError: (_) {}));
      rethrow;
    }
  }

  /// Where a file of the workspace is read from.
  static (String, Map<String, String>) workspaceFile(
    String sessionId,
    String path,
  ) => ('${SessionsApi.path(sessionId)}/files/download', {'path': path});

  /// Where a file that was sent in the conversation is read from.
  static (String, Map<String, String>) sentFile(
    String sessionId,
    String upload,
  ) => (
    '${SessionsApi.path(sessionId)}/uploads/'
        '${Uri.encodeComponent(upload)}/content',
    const {},
  );

  /// Where a file of Chat is read from.
  static (String, Map<String, String>) threadFile(
    String threadId,
    String file,
  ) => (
    '${ThreadsApi.path(threadId)}/files/${Uri.encodeComponent(file)}/content',
    const {},
  );

  static (String, Map<String, String>) archiveFile(
    String sessionId,
    String archive,
  ) => (
    '${SessionsApi.path(sessionId)}/archives/'
        '${Uri.encodeComponent(archive)}/content',
    const {},
  );

  /// Has the host make a zip of the folder at [path], and waits for it.
  Future<FolderArchive> folder(
    String sessionId,
    String path, {
    void Function(int done, int total)? onProgress,
    TransferCancel? cancel,
    Duration every = const Duration(seconds: 1),
  }) async {
    final base = '${SessionsApi.path(sessionId)}/archives';
    var archive = FolderArchive.fromJson(
      field(await api.post(base, {'path': path}), 'archive'),
    );
    final at = '$base/${Uri.encodeComponent(archive.id)}';
    try {
      await _untilDone(
        (moved) async {
          if (archive.ready) return true;
          onProgress?.call(archive.doneBytes, archive.totalBytes);
          await Future<void>.delayed(every);
          cancel?.check();
          archive = FolderArchive.fromJson(field(await api.get(at), 'archive'));
          moved();
          return archive.ready;
        },
        waits: waits,
        cancel: cancel,
        begun: true,
      );
      return archive;
    } on TransferCancelled {
      unawaited(endFolder(sessionId, archive.id));
      rethrow;
    }
  }

  /// The zip is no longer needed. Otherwise the host removes it itself later.
  Future<void> endFolder(String sessionId, String archive) => api
      .delete(
        '${SessionsApi.path(sessionId)}/archives/'
        '${Uri.encodeComponent(archive)}',
      )
      .then<void>((_) {}, onError: (_) {});

  /// Asks for the first byte of a file: throws why it cannot be read, before
  /// a browser is sent to it.
  Future<void> probe((String, Map<String, String>) file) async {
    final response = await api.send(_range(file, 0, 0));
    if (response.status != 416) checked(response);
  }

  static ApiRequest _range(
    (String, Map<String, String>) file,
    int from,
    int to,
  ) => ApiRequest(
    'GET',
    file.$1,
    query: file.$2,
    headers: {'Range': 'bytes=$from-$to'},
  );

  static const _least = 256 * 1024;
  static const _most = 8 * 1024 * 1024;

  /// Reads [file] a part at a time and gives each to [write]; returns its
  /// size. It goes on after a break, and throws `file_changed` when the file
  /// is another one by then.
  Future<int> download(
    (String, Map<String, String>) file, {
    required Future<void> Function(List<int> bytes) write,
    void Function(int received, int total)? onProgress,
    TransferCancel? cancel,
  }) async {
    var at = 0;
    var total = 0;
    String? version;
    // A fast connection takes more at once, so that waiting for answers does
    // not decide how long it takes.
    var part = 1024 * 1024;
    await _untilDone(
      (moved) async {
        final watch = Stopwatch()..start();
        final ApiResponse response;
        try {
          response = await api.send(_range(file, at, at + part - 1));
        } on TransportException {
          part = math.max(_least, part ~/ 2);
          rethrow;
        }
        if (response.status == 416 && at == 0) return true;
        checked(response);
        final tag = response.headers['etag'];
        final size = int.tryParse(
          (response.headers['content-range'] ?? '').split('/').last,
        );
        if (response.status != 206 || tag == null || size == null) {
          throw GatewayUnanswered(
            response.status,
            'The answer is not the file',
            requestId: response.requestId,
          );
        }
        if (version != null && tag != version) {
          throw localRefusal(
            'file_changed',
            'The file changed while it was saved; save it again',
          );
        }
        if (response.body.isEmpty) {
          throw const TransportException('The host did not send the rest');
        }
        cancel?.check();
        version = tag;
        total = size;
        await write(response.body);
        at += response.body.length;
        moved();
        onProgress?.call(at, total);
        if (watch.elapsed < const Duration(seconds: 1)) {
          part = math.min(_most, part * 2);
        } else if (watch.elapsed > const Duration(seconds: 8)) {
          part = math.max(_least, part ~/ 2);
        }
        return at >= total;
      },
      waits: waits,
      cancel: cancel,
    );
    return total;
  }
}
