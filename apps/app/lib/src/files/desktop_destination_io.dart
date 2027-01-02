import 'dart:io';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:pirc_client/pirc_client.dart';

import '../platform/files.dart';
import 'file_destinations.dart';

FileDestinations? desktopDestinations() => DesktopDestinations();

/// The save panel of the system. What arrives waits in the app's own folder
/// and takes the chosen place once it is complete, so a save that breaks off
/// never ruins a file that was there.
class DesktopDestinations implements FileDestinations {
  DesktopDestinations({this.choose = _panel, Directory? waiting})
    : waiting = waiting ?? Directory.systemTemp;

  /// Asks for the place; returns its path, or null when the user cancelled.
  final Future<String?> Function(String name) choose;
  final Directory waiting;

  static Future<String?> _panel(String name) async =>
      (await getSaveLocation(suggestedName: name))?.path;

  @override
  List<SavePlace> get places => const [SavePlace.document];

  @override
  Future<FileSink?> open(
    SavePlace place, {
    required String name,
    required String mimeType,
  }) async {
    final path = await choose(name);
    if (path == null) return null;
    final part = File('${waiting.path}/pirc-save-${randomId()}');
    return _DesktopSink(path, part, await part.open(mode: FileMode.write));
  }
}

class _DesktopSink implements FileSink {
  _DesktopSink(this.path, this.part, this.output);
  final String path;
  final File part;
  final RandomAccessFile output;

  @override
  Future<void> write(Uint8List bytes) => output.writeFrom(bytes);

  @override
  Future<String> finish() async {
    await output.close();
    await part.copy(path);
    await part.delete();
    return path.split(Platform.pathSeparator).last;
  }

  @override
  Future<void> discard() async {
    try {
      await output.close();
    } on FileSystemException {
      // Closed already.
    }
    try {
      await part.delete();
    } on FileSystemException {
      // Gone already.
    }
  }
}
