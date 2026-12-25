import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../cache/snapshot_backend_io.dart';
import '../cache/snapshot_store.dart';

/// Where the record is kept on Android and macOS: its own folder beside the
/// saved answers, in the app's cache folder, which is not backed up. The
/// system may empty it when space is short.
Future<SnapshotBackend?> openDiagnosticStorage() async {
  try {
    final base = await getApplicationCacheDirectory();
    return FileSnapshotBackend(Directory(p.join(base.path, 'diagnostics')));
  } on Object {
    return null;
  }
}

String diagnosticOsVersion() => Platform.operatingSystemVersion;

String diagnosticPlatform() => Platform.operatingSystem;
