import 'package:web/web.dart' as web;

import '../cache/snapshot_backend_web.dart';
import '../cache/snapshot_store.dart';

/// Where the record is kept on the Web build: an IndexedDB database of its
/// own, so that clearing saved answers and the record stay apart. null where
/// the browser refuses it.
Future<SnapshotBackend?> openDiagnosticStorage() async {
  try {
    final backend = IndexedDbSnapshotBackend(name: 'pirc-diagnostics');
    await backend.ready;
    return backend;
  } on Object {
    return null;
  }
}

/// The browser names the system in its user agent; there is no other source.
String diagnosticOsVersion() => web.window.navigator.userAgent;

String diagnosticPlatform() => 'web';
