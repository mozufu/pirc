import '../cache/snapshot_store.dart';

/// Neither files nor IndexedDB: the record stays in memory.
Future<SnapshotBackend?> openDiagnosticStorage() async => null;

String diagnosticOsVersion() => '';

String diagnosticPlatform() => 'other';
