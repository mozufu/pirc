import 'dart:io';
import 'dart:typed_data';

import 'apk_download.dart';

/// A new file [name] in [directory]: created here, never replacing one (a
/// leftover is deleted first), and never outside [directory].
Future<ApkSink> createApkFile(String directory, String name) async {
  if (!isApkName(name)) throw ArgumentError.value(name, 'name');
  final file = File('$directory${Platform.pathSeparator}$name');
  if (await file.exists()) await file.delete();
  return _FileSink(file, await file.open(mode: FileMode.writeOnly));
}

class _FileSink implements ApkSink {
  _FileSink(this._file, this._open);

  final File _file;
  RandomAccessFile? _open;

  @override
  String get path => _file.path;

  @override
  Future<void> write(Uint8List bytes) async => _open!.writeFrom(bytes);

  @override
  Future<void> close() async {
    final open = _open;
    _open = null;
    if (open == null) return;
    await open.flush();
    await open.close();
  }

  @override
  Future<void> discard() async {
    try {
      await close();
    } on Exception {
      // Deleted below anyway.
    }
    try {
      if (await _file.exists()) await _file.delete();
    } on Exception {
      // Kotlin removes what is left when the app starts.
    }
  }
}
