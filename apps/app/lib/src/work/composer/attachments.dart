import 'package:crypto/crypto.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pirc_client/pirc_client.dart';

import '../../composer/picture_edit.dart';
import '../../platform/files.dart';

/// How much of a file has been sent, in percent. An empty file is complete.
int uploadPercent(int sent, int total) =>
    total <= 0 ? 100 : sent * 100 ~/ total;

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
  });

  final String id;
  final String name;
  final String mimeType;
  final Uint8List bytes;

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

  /// As a first-send declaration (with its SHA-256).
  SubmissionAttachment get declaration => SubmissionAttachment(
    id: id,
    name: name,
    mimeType: mimeType,
    byteSize: bytes.length,
    sha256: sha256.convert(bytes).toString(),
  );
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
      PendingAttachment(
        id: randomId(),
        name: file.name,
        mimeType: file.mimeType,
        bytes: file.bytes,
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
  if (files != null) return () async => AttachmentPick.from(await files.pick());
  return () async {
    final files = await openFiles();
    return AttachmentPick([
      for (final file in files)
        PendingAttachment(
          id: randomId(),
          name: file.name,
          mimeType: file.mimeType ?? _mimeFor(file.name),
          bytes: await file.readAsBytes(),
        ),
    ]);
  };
});

String _mimeFor(String name) {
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
      }[extension] ??
      'application/octet-stream';
}
