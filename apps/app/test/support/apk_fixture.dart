/// Stand-ins for the app's own update (P70): a file in memory and APK bytes.
library;

import 'dart:typed_data';

import 'package:pirc_app/src/updates/apk_download.dart';

/// [length] bytes that stand in for an APK.
Uint8List testApk(int length) =>
    Uint8List.fromList([for (var i = 0; i < length; i++) (i * 7) % 251]);

/// The file a download is written to, kept in memory.
class MemorySink implements ApkSink {
  MemorySink([this.path = '/cache/updates/pirc.apk']);

  @override
  final String path;

  final bytes = BytesBuilder();
  var closed = false;
  var discarded = false;

  @override
  Future<void> write(Uint8List data) async {
    if (closed || discarded) throw StateError('written after it ended');
    bytes.add(data);
  }

  @override
  Future<void> close() async => closed = true;

  @override
  Future<void> discard() async => discarded = true;
}
