import 'snapshot_store.dart';

/// Where snapshots outlive the app: nowhere on a platform with neither files
/// nor IndexedDB, so snapshots stay in memory.
Future<SnapshotBackend?> openPersistentSnapshotBackend() async => null;
