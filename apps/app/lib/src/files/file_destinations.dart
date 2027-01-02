import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../platform/files.dart';
import 'desktop_destination_stub.dart'
    if (dart.library.io) 'desktop_destination_io.dart';

/// A file that arrives in parts.
abstract interface class FileSink {
  Future<void> write(Uint8List bytes);

  /// The file is complete; returns its name, or null when the system shows
  /// what became of it.
  Future<String?> finish();

  /// Leaves nothing behind.
  Future<void> discard();
}

/// The places a file can be saved to on this device.
abstract interface class FileDestinations {
  /// What the user may choose from; one needs no choice.
  List<SavePlace> get places;

  /// Null when the user cancelled.
  Future<FileSink?> open(
    SavePlace place, {
    required String name,
    required String mimeType,
  });
}

/// Android and macOS. Null on the Web, where the browser saves files itself.
final fileDestinationsProvider = Provider<FileDestinations?>((ref) {
  final files = ref.watch(filesPlatformProvider);
  if (files != null) return PhoneDestinations(files);
  return kIsWeb ? null : desktopDestinations();
});

/// Downloads, a chosen place and other apps, through the files channel.
class PhoneDestinations implements FileDestinations {
  const PhoneDestinations(this.files);
  final FilesPlatform files;

  @override
  List<SavePlace> get places => SavePlace.values;

  @override
  Future<FileSink?> open(
    SavePlace place, {
    required String name,
    required String mimeType,
  }) async {
    final save = await files.openSave(place, name: name, mimeType: mimeType);
    return save == null ? null : _PhoneSink(files, save);
  }
}

class _PhoneSink implements FileSink {
  _PhoneSink(this.files, this.save);
  final FilesPlatform files;
  final int save;

  @override
  Future<void> write(Uint8List bytes) async {
    for (
      var start = 0;
      start < bytes.length;
      start += FilesPlatform.partBytes
    ) {
      final end = start + FilesPlatform.partBytes;
      await files.writeSave(
        save,
        Uint8List.sublistView(
          bytes,
          start,
          end < bytes.length ? end : bytes.length,
        ),
      );
    }
  }

  @override
  Future<String?> finish() => files.finishSave(save);

  @override
  Future<void> discard() async {
    try {
      await files.discardSave(save);
    } on FilesFailure {
      // Gone already.
    }
  }
}
