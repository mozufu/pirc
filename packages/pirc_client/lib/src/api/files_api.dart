import 'package:meta/meta.dart';

import '../api_client.dart';
import '../json.dart';
import '../models/shared_file.dart';

/// The kinds of files a list can be narrowed to.
enum FileKind { image, video, audio, other }

enum FileOrder { newest, largest }

/// A file that was sent, and where: in Chat ([threadId]) or in Work
/// ([sessionId]).
@immutable
class ListedFile {
  const ListedFile({
    required this.file,
    required this.createdAt,
    this.threadId,
    this.messageId,
    this.sessionId,
    this.sessionName,
  });

  /// Null for what names no file or no place.
  static ListedFile? fromJson(Object? json) {
    final file = SharedFile.fromJson(json);
    final thread = text(field(json, 'threadId'));
    final session = text(field(json, 'sessionId'));
    if (file == null || (thread == null && session == null)) return null;
    return ListedFile(
      file: file,
      createdAt: number(field(json, 'createdAt')) ?? 0,
      threadId: thread,
      messageId: text(field(json, 'messageId')),
      sessionId: session,
      sessionName: str(field(json, 'sessionName')),
    );
  }

  final SharedFile file;

  /// Epoch ms.
  final int createdAt;
  final String? threadId;
  final String? messageId;
  final String? sessionId;
  final String? sessionName;
}

/// A conversation of Chat and what its files take.
@immutable
class ChatFilesOf {
  const ChatFilesOf({
    required this.threadId,
    required this.files,
    required this.bytes,
  });

  final String threadId;
  final int files;
  final int bytes;
}

/// One page of a list of files.
@immutable
class ListedFiles {
  const ListedFiles({required this.files, this.next, this.chats = const []});

  factory ListedFiles.fromJson(Object? json) => ListedFiles(
    files: [
      for (final file in array(field(json, 'files')) ?? const [])
        ?ListedFile.fromJson(file),
    ],
    next: text(field(json, 'next')),
    chats: [
      for (final chat in array(field(json, 'chats')) ?? const [])
        if (text(field(chat, 'threadId')) case final id?)
          ChatFilesOf(
            threadId: id,
            files: number(field(chat, 'files')) ?? 0,
            bytes: number(field(chat, 'bytes')) ?? 0,
          ),
    ],
  );

  final List<ListedFile> files;

  /// Asks for the page after this one; null on the last.
  final String? next;

  /// On the first page of Chat: the conversations that have files, the one
  /// that takes the most first.
  final List<ChatFilesOf> chats;
}

/// How much the files of Chat take, and may take.
@immutable
class FileSpace {
  const FileSpace({
    required this.usedBytes,
    required this.maxBytes,
    this.trashBytes = 0,
    this.level = 0,
  });

  factory FileSpace.fromJson(Object? json) => FileSpace(
    usedBytes: number(field(json, 'usedBytes')) ?? 0,
    maxBytes: number(field(json, 'maxBytes')) ?? 0,
    trashBytes: number(field(json, 'trashBytes')) ?? 0,
    level: number(field(json, 'level')) ?? 0,
  );

  final int usedBytes;
  final int maxBytes;

  /// Of [usedBytes], those of conversations in the trash, which no list shows.
  final int trashBytes;

  /// 80 or 95 once that many percent are used, else 0.
  final int level;
}

/// Every file (P91), of a Gateway with `features.filesPage`.
class FilesApi {
  const FilesApi(this.api);
  final ApiClient api;

  Future<FileSpace> space() async =>
      FileSpace.fromJson(await api.get('/api/chat-files/space'));

  Future<FileSpace> setSpace(int maxBytes) async => FileSpace.fromJson(
    await api.put('/api/chat-files', {'maxBytes': maxBytes}),
  );

  Map<String, String> _query(
    String search,
    FileKind? kind,
    FileOrder order,
    String? after,
  ) => {
    if (search.trim().isNotEmpty) 'search': search.trim(),
    'kind': ?kind?.name,
    if (order != FileOrder.newest) 'order': order.name,
    'after': ?after,
  };

  /// The files of Chat, or of [thread] alone.
  Future<ListedFiles> ofChat({
    String? thread,
    String search = '',
    FileKind? kind,
    FileOrder order = FileOrder.newest,
    String? after,
  }) async => ListedFiles.fromJson(
    await api.get(
      '/api/chat-files',
      query: {..._query(search, kind, order, after), 'in': ?thread},
    ),
  );

  /// The files that were sent in Work on [node]. A page can hold fewer than
  /// there are after it, or none.
  Future<ListedFiles> ofHost(
    String node, {
    String search = '',
    FileKind? kind,
    FileOrder order = FileOrder.newest,
    String? after,
  }) async => ListedFiles.fromJson(
    await api.get(
      '/api/nodes/${Uri.encodeComponent(node)}/files',
      query: _query(search, kind, order, after),
    ),
  );

  /// Removes the content of a file of Chat; its message keeps the name.
  Future<void> delete(String id) =>
      api.delete('/api/chat-files/${Uri.encodeComponent(id)}');
}
