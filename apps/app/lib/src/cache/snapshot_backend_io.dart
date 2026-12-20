import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'snapshot_store.dart';

/// Where snapshots are kept on Android and macOS: the app's cache folder,
/// which the system does not back up to the cloud and may empty when space
/// is short (the app then loads from the Gateway as it did before).
Future<SnapshotBackend?> openPersistentSnapshotBackend() async {
  try {
    final base = await getApplicationCacheDirectory();
    return FileSnapshotBackend(Directory(p.join(base.path, 'snapshots')));
  } on Object {
    return null;
  }
}

/// One file per entry: `<root>/<gateway>/<account>/<name>.snap`. The file's
/// modification time is the time of last use. A file is written beside its
/// place and renamed over it, so a reader never sees half of one.
class FileSnapshotBackend implements SnapshotBackend {
  FileSnapshotBackend(this.root);

  final Directory root;

  File _file(String id) => File(p.join(root.path, '$id.snap'));

  File get _markerFile => File(p.join(root.path, 'FORMAT'));

  @override
  Future<List<SnapshotInfo>> list() async {
    final infos = <SnapshotInfo>[];
    if (!await root.exists()) return infos;
    await for (final entity in root.list(recursive: true, followLinks: false)) {
      if (entity is! File) continue;
      final name = p.relative(entity.path, from: root.path);
      if (name.endsWith('.tmp')) {
        await _ignoring(entity.delete);
        continue;
      }
      if (!name.endsWith('.snap')) continue;
      final stat = await entity.stat();
      infos.add(
        SnapshotInfo(
          id: p.posix.joinAll(p.split(name)).replaceAll(RegExp(r'\.snap$'), ''),
          bytes: stat.size,
          usedAt: stat.modified.millisecondsSinceEpoch,
        ),
      );
    }
    return infos;
  }

  @override
  Future<Uint8List?> read(String id) async {
    final file = _file(id);
    try {
      return await file.readAsBytes();
    } on FileSystemException {
      return null;
    }
  }

  @override
  Future<void> write(String id, Uint8List bytes, {required int usedAt}) async {
    final file = _file(id);
    await file.parent.create(recursive: true);
    final temp = File('${file.path}.tmp');
    await temp.writeAsBytes(bytes, flush: true);
    await temp.rename(file.path);
    await file.setLastModified(DateTime.fromMillisecondsSinceEpoch(usedAt));
  }

  @override
  Future<void> touch(String id, int usedAt) async {
    await _ignoring(
      () => _file(
        id,
      ).setLastModified(DateTime.fromMillisecondsSinceEpoch(usedAt)),
    );
  }

  @override
  Future<void> delete(Iterable<String> ids) async {
    for (final id in ids) {
      final file = _file(id);
      await _ignoring(file.delete);
      // An account's or Gateway's folder goes with its last entry.
      for (var dir = file.parent; dir.path != root.path; dir = dir.parent) {
        try {
          if (await dir.list().isEmpty) {
            await dir.delete();
          } else {
            break;
          }
        } on FileSystemException {
          break;
        }
      }
    }
  }

  @override
  Future<void> clear() async {
    try {
      if (await root.exists()) await root.delete(recursive: true);
    } on FileSystemException {
      // Whatever stays is read as nothing: the marker is gone.
    }
  }

  @override
  Future<String?> readMarker() async {
    try {
      return await _markerFile.readAsString();
    } on FileSystemException {
      return null;
    }
  }

  @override
  Future<void> writeMarker(String marker) async {
    await root.create(recursive: true);
    await _markerFile.writeAsString(marker, flush: true);
  }

  static Future<void> _ignoring(Future<Object?> Function() action) async {
    try {
      await action();
    } on FileSystemException {
      // Already gone, or not ours to touch: nothing to do.
    }
  }
}
