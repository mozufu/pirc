import 'dart:async';

import 'package:file_selector/file_selector.dart' show XFile;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pirc_client/pirc_client.dart';

import '../cache/snapshot_reads.dart';
import '../connection/connection.dart';
import '../connection/data.dart';
import '../diagnostics/shown_error.dart';
import '../platform/files.dart';
import '../platform/web_page.dart';
import '../work/composer/attachments.dart';
import 'file_destinations.dart';

/// Something that can be saved on this device (P91).
@immutable
class SaveItem {
  /// The file at [path] in the folder of a conversation.
  SaveItem.file(String this.sessionId, String this.path)
    : key = 'file:$sessionId:$path',
      name = path.split('/').last,
      upload = null,
      thread = null,
      bytes = null,
      folder = false;

  /// The folder at [path], as a zip; empty for the whole folder, which is
  /// then called [name].
  SaveItem.folder(String this.sessionId, String this.path, {String? name})
    : key = 'folder:$sessionId:$path',
      name = '${name ?? path.split('/').last}.zip',
      upload = null,
      thread = null,
      bytes = null,
      folder = true;

  /// A file that was sent in a conversation.
  const SaveItem.sent(
    String this.sessionId,
    String this.upload, {
    required this.name,
  }) : key = 'sent:$sessionId:$upload',
       path = null,
       thread = null,
       bytes = null,
       folder = false;

  /// A file of a conversation of Chat.
  const SaveItem.chat(
    String this.thread,
    String this.upload, {
    required this.name,
  }) : key = 'chat:$thread:$upload',
       sessionId = null,
       path = null,
       bytes = null,
       folder = false;

  /// What the app already holds, such as a picture on screen.
  const SaveItem.bytes({
    required this.key,
    required this.name,
    required Uint8List this.bytes,
  }) : sessionId = null,
       path = null,
       upload = null,
       thread = null,
       folder = false;

  final String key;
  final String name;
  final String? sessionId;
  final String? path;
  final String? upload;
  final String? thread;
  final Uint8List? bytes;
  final bool folder;

  String get mimeType => mimeTypeOf(name);
}

/// A save under way.
@immutable
class SaveJob {
  const SaveJob({this.progress});

  /// From 0 to 1; null before that is known.
  final double? progress;
}

/// How a save ended.
@immutable
class SaveResult {
  /// [name] is null when the system shows the file itself.
  const SaveResult.saved([this.name])
    : cancelled = false,
      error = null,
      errorId = null;
  const SaveResult.cancelled()
    : cancelled = true,
      name = null,
      error = null,
      errorId = null;
  const SaveResult.failed(String this.error, {this.errorId})
    : cancelled = false,
      name = null;

  final bool cancelled;
  final String? name;

  /// Why it was not saved; empty when this device did not take the file.
  final String? error;
  final String? errorId;
}

/// The saves under way, by [SaveItem.key]. They go on while other pages are
/// open and end with the sign-in.
final savesProvider = NotifierProvider<SavesController, Map<String, SaveJob>>(
  SavesController.new,
);

class SavesController extends Notifier<Map<String, SaveJob>> {
  @override
  Map<String, SaveJob> build() {
    ref.listen(snapshotIdentityProvider, (previous, next) {
      if (previous != null && previous != next) _cancelAll();
    });
    ref.onDispose(_cancelAll);
    return const {};
  }

  void _cancelAll() {
    for (final job in _jobs.values) {
      job.cancel();
    }
  }

  final _jobs = <String, TransferCancel>{};

  void cancel(String key) => _jobs[key]?.cancel();

  void _show(String key, TransferCancel cancel, [double? progress]) {
    if (!ref.mounted || cancel.cancelled) return;
    final now = state[key]?.progress;
    // A step of a hundredth is all that can be seen.
    if (now != null &&
        progress != null &&
        (now * 100).floor() == (progress * 100).floor()) {
      return;
    }
    state = {...state, key: SaveJob(progress: progress)};
  }

  /// Saves [item] to [place]; null when it is being saved already.
  Future<SaveResult?> save(SaveItem item, SavePlace place) async {
    if (_jobs.containsKey(item.key)) return null;
    final cancel = _jobs[item.key] = TransferCancel();
    FileSink? sink;
    try {
      final destinations = ref.read(fileDestinationsProvider);
      if (destinations == null) return await _inBrowser(item, cancel);
      sink = await destinations.open(
        place,
        name: item.name,
        mimeType: item.mimeType,
      );
      if (sink == null) return const SaveResult.cancelled();
      _show(item.key, cancel);
      if (item.bytes case final bytes?) {
        await sink.write(bytes);
      } else {
        await _fetch(item, sink, cancel);
      }
      cancel.check();
      final name = await sink.finish();
      sink = null;
      return SaveResult.saved(name);
    } on TransferCancelled {
      return const SaveResult.cancelled();
    } on PircException catch (error) {
      if (ref.mounted) ref.read(connectionProvider.notifier).report(error);
      return SaveResult.failed(error.message, errorId: shownRequestId(error));
    } on Exception {
      // The files channel or the disk of this device.
      return const SaveResult.failed('');
    } finally {
      _jobs.remove(item.key);
      if (ref.mounted) state = {...state}..remove(item.key);
      await sink?.discard();
    }
  }

  ApiClient get _api {
    final api = ref.read(apiProvider);
    if (api == null) {
      throw localRefusal('offline', 'Not connected to the Gateway');
    }
    return api;
  }

  /// The address of [item] and, for a folder, the zip its host made.
  Future<((String, Map<String, String>), FolderArchive?)> _find(
    TransfersApi transfers,
    SaveItem item,
    TransferCancel cancel,
  ) async {
    if (item.thread case final thread?) {
      return (TransfersApi.threadFile(thread, item.upload!), null);
    }
    final session = item.sessionId!;
    if (item.upload case final upload?) {
      return (TransfersApi.sentFile(session, upload), null);
    }
    if (!item.folder) {
      return (TransfersApi.workspaceFile(session, item.path!), null);
    }
    final archive = await transfers.folder(
      session,
      item.path!,
      cancel: cancel,
      onProgress: (done, total) =>
          _show(item.key, cancel, total == 0 ? null : done / total / 2),
    );
    return (TransfersApi.archiveFile(session, archive.id), archive);
  }

  Future<void> _fetch(
    SaveItem item,
    FileSink sink,
    TransferCancel cancel,
  ) async {
    final transfers = TransfersApi(_api);
    final (file, archive) = await _find(transfers, item, cancel);
    await transfers.download(
      file,
      cancel: cancel,
      write: (bytes) =>
          sink.write(bytes is Uint8List ? bytes : Uint8List.fromList(bytes)),
      onProgress: (received, total) {
        final done = total == 0 ? 1.0 : received / total;
        _show(item.key, cancel, archive == null ? done : 0.5 + done / 2);
      },
    );
    if (archive != null) {
      unawaited(transfers.endFolder(item.sessionId!, archive.id));
    }
  }

  /// The browser saves it, and shows how far it is.
  Future<SaveResult> _inBrowser(SaveItem item, TransferCancel cancel) async {
    _show(item.key, cancel);
    if (item.bytes case final bytes?) {
      await XFile.fromData(
        bytes,
        name: item.name,
        mimeType: item.mimeType,
      ).saveTo(item.name);
      return const SaveResult.saved();
    }
    final api = _api;
    final transfers = TransfersApi(api);
    final (file, archive) = await _find(transfers, item, cancel);
    // A browser would save the refusal in place of the file.
    await cancel.orCancelled(transfers.probe(file));
    ref
        .read(webPageProvider)
        ?.download(
          downloadUri(api.transport.config.baseUri, file),
          archive?.name ?? item.name,
        );
    return const SaveResult.saved();
  }
}
