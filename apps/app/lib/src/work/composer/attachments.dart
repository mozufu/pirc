import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pirc_client/pirc_client.dart';

import '../../composer/composer_drafts.dart';
import '../../composer/picture_edit.dart';
import '../../platform/files.dart';

/// How much of a file has been sent, in percent. An empty file is complete.
int uploadPercent(int sent, int total) =>
    total <= 0 ? 100 : sent * 100 ~/ total;

/// A large file as the user picked it: read a part at a time, never held
/// whole.
class PickedSource implements SendSource {
  PickedSource(this.file, this.length, {this.path});

  final XFile file;

  @override
  final int length;

  /// The app's own copy, which goes when nothing needs it any more.
  final String? path;

  @override
  Future<List<int>> read(int start, int end) async {
    try {
      final bytes = BytesBuilder(copy: false);
      await for (final part in file.openRead(start, end)) {
        bytes.add(part);
      }
      if (bytes.length == end - start) return bytes.takeBytes();
    } on Object {
      // Gone, or the browser may not read it any more.
    }
    throw localRefusal(
      'picked_file_changed',
      'The file on this device changed or is gone; add it again',
    );
  }

  static const _part = 256 * 1024;

  /// Its SHA-256, read once.
  late final Future<String> digest = _digest();

  Future<String> _digest() async {
    final result = _Digest();
    final input = sha256.startChunkedConversion(result);
    for (var start = 0; start < length; start += _part) {
      input.add(await read(start, math.min(start + _part, length)));
      // Lets the screen draw between two parts.
      await Future<void>.delayed(Duration.zero);
    }
    input.close();
    return result.value.toString();
  }
}

class _Digest implements Sink<Digest> {
  late Digest value;

  @override
  void add(Digest data) => value = data;

  @override
  void close() {}
}

/// For a file whose content is somewhere else.
final emptyBytes = Uint8List(0);

/// A file the user picked, not uploaded yet.
@immutable
class PendingAttachment {
  const PendingAttachment({
    required this.id,
    required this.name,
    required this.mimeType,
    required this.bytes,
    this.uploadId,
    this.original,
  }) : source = null;

  /// A file too large to hold in memory.
  PendingAttachment.large({
    required this.id,
    required this.name,
    required this.mimeType,
    required PickedSource this.source,
  }) : bytes = Uint8List(0),
       uploadId = null,
       original = null;

  final String id;
  final String name;
  final String mimeType;

  /// Empty for a large file, which is read from its [source].
  final Uint8List bytes;
  final PickedSource? source;

  int get byteSize => source?.length ?? bytes.length;

  SendSource get content => source ?? BytesSource(bytes);

  /// Already on the node (it came back with a message that was not sent):
  /// there are no [bytes] and nothing to upload.
  final String? uploadId;

  /// The picture this one was made from. It stays on this device, until the
  /// message is sent.
  final PictureOriginal? original;

  /// This picture with [edited] done to it. It is a file of its own: it has a
  /// new [id], so a copy that was already stored is not sent in its place.
  PendingAttachment withEdit(EditedPicture edited) {
    final from =
        original ??
        PictureOriginal(
          name: name,
          mimeType: mimeType,
          bytes: bytes,
          edit: PictureEdit.none,
        );
    final file = edited.file;
    if (file == null) return _restored(from);
    return PendingAttachment(
      id: randomId(),
      name: pictureFileName(from.name, file.mimeType),
      mimeType: file.mimeType,
      bytes: file.bytes,
      original: PictureOriginal(
        name: from.name,
        mimeType: from.mimeType,
        bytes: from.bytes,
        edit: edited.edit,
      ),
    );
  }

  /// The picture as it was picked.
  PendingAttachment restored() => _restored(original!);

  static PendingAttachment _restored(PictureOriginal from) => PendingAttachment(
    id: randomId(),
    name: from.name,
    mimeType: from.mimeType,
    bytes: from.bytes,
  );

  /// As a first-send declaration (with its SHA-256), of a file in memory.
  SubmissionAttachment get declaration =>
      _declared(sha256.convert(bytes).toString());

  /// The same of any file; a large one is read for it first.
  Future<SubmissionAttachment> declare() async {
    final source = this.source;
    return source == null ? declaration : _declared(await source.digest);
  }

  SubmissionAttachment _declared(String sha256) => SubmissionAttachment(
    id: id,
    name: name,
    mimeType: mimeType,
    byteSize: byteSize,
    sha256: sha256,
  );
}

/// Sends [attachment] to the host of the conversation and returns its upload
/// ID. A Gateway that takes pieces gets one that is larger than a piece that
/// way: it goes on after a break, in this try and in the next.
Future<String> uploadAttachment(
  ApiClient api,
  String sessionId,
  PendingAttachment attachment, {
  required Capabilities? capabilities,
  UploadProgress? onProgress,
  TransferCancel? cancel,
}) async {
  if (capabilities != null &&
      capabilities.takesLargeFiles &&
      attachment.byteSize > capabilities.filePieceBytes) {
    final declared = attachment.declare();
    try {
      return await TransfersApi(api).send(
        sessionId,
        id: attachment.id,
        name: attachment.name,
        mimeType: attachment.mimeType,
        sha256: (await (cancel?.orCancelled(declared) ?? declared)).sha256,
        source: attachment.content,
        onProgress: onProgress,
        cancel: cancel,
      );
    } on ApiError catch (error) {
      // An older host takes what fits in one request.
      if (error.code != 'large_files_unsupported' ||
          attachment.source != null) {
        rethrow;
      }
    }
  }
  final sent = SessionsApi(api).upload(
    sessionId,
    attachment.bytes,
    filename: attachment.name,
    contentType: attachment.mimeType,
    onProgress: onProgress,
  );
  return cancel?.orCancelled(sent) ?? sent;
}

/// The picture an edited one was made from, and the steps that were done.
@immutable
class PictureOriginal {
  const PictureOriginal({
    required this.name,
    required this.mimeType,
    required this.bytes,
    required this.edit,
  });

  final String name;
  final String mimeType;
  final Uint8List bytes;
  final PictureEdit edit;
}

/// [list] with [next] in the place of the file [id]. A file that is gone, such
/// as one that was sent in the meantime, does not come back.
List<PendingAttachment> attachmentsWith(
  List<PendingAttachment> list,
  String id,
  PendingAttachment next,
) => [
  for (final a in list)
    if (a.id == id) next else a,
];

/// What a pick, a paste or a drop gives: the files to add, and the files
/// that were not read (too large, too many or unreadable).
@immutable
class AttachmentPick {
  const AttachmentPick(this.files, {this.refused = const []});

  factory AttachmentPick.from(FilePick pick) => AttachmentPick([
    for (final file in pick.files)
      if (file.bytes case final bytes?)
        PendingAttachment(
          id: randomId(),
          name: file.name,
          mimeType: file.mimeType,
          bytes: bytes,
        )
      else
        PendingAttachment.large(
          id: randomId(),
          name: file.name,
          mimeType: file.mimeType,
          source: PickedSource(XFile(file.path!), file.size, path: file.path),
        ),
  ], refused: pick.refused);

  final List<PendingAttachment> files;
  final List<RefusedFile> refused;
}

/// Picks files: the system picker of the files channel on Android, and
/// `file_selector` on Web and macOS. Throws when the picker cannot open.
/// Tests replace it.
final filePickerProvider = Provider<Future<AttachmentPick> Function()>((ref) {
  final files = ref.watch(filesPlatformProvider);
  if (files != null) {
    return () async => AttachmentPick.from(
      await files.pick(
        large: true,
        keep: [
          for (final a in ref.read(composerDraftsProvider).allAttachments)
            ?a.source?.path,
        ],
      ),
    );
  }
  return () async => takeFiles(await openFiles(), ref.read(fileLimitsProvider));
});

/// [files] as attachments: small ones are read now, larger ones while they
/// are sent.
@visibleForTesting
Future<AttachmentPick> takeFiles(List<XFile> files, FileLimits limits) async {
  final taken = <PendingAttachment>[];
  final refused = <RefusedFile>[];
  for (final (index, file) in files.indexed) {
    if (index >= FilesPlatform.maxFiles) {
      refused.add(RefusedFile(file.name, RefusedFile.tooMany));
      continue;
    }
    try {
      final size = await file.length();
      final mimeType = file.mimeType ?? mimeTypeOf(file.name);
      if (size > limits.most) {
        refused.add(RefusedFile(file.name, RefusedFile.tooLarge));
      } else if (size > limits.maxBytes) {
        taken.add(
          PendingAttachment.large(
            id: randomId(),
            name: file.name,
            mimeType: mimeType,
            source: PickedSource(file, size),
          ),
        );
      } else {
        taken.add(
          PendingAttachment(
            id: randomId(),
            name: file.name,
            mimeType: mimeType,
            bytes: await file.readAsBytes(),
          ),
        );
      }
    } on Object {
      refused.add(RefusedFile(file.name, RefusedFile.unreadable));
    }
  }
  return AttachmentPick(taken, refused: refused);
}

/// The type of a file by its name.
String mimeTypeOf(String name) {
  final extension = name.split('.').last.toLowerCase();
  return const {
        'png': 'image/png',
        'jpg': 'image/jpeg',
        'jpeg': 'image/jpeg',
        'gif': 'image/gif',
        'webp': 'image/webp',
        'pdf': 'application/pdf',
        'txt': 'text/plain',
        'md': 'text/markdown',
        'json': 'application/json',
        'zip': 'application/zip',
      }[extension] ??
      'application/octet-stream';
}
