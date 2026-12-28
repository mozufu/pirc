import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import 'snapshot_store.dart';

/// Where snapshots are kept on the Web build: one IndexedDB database of this
/// origin. null where the browser has none (or refuses it, as a private
/// window may), so the app then keeps its snapshots in memory.
Future<SnapshotBackend?> openPersistentSnapshotBackend() async {
  try {
    final backend = IndexedDbSnapshotBackend();
    await backend.ready;
    return backend;
  } on Object {
    return null;
  }
}

/// What the `index` store holds for an entry.
extension type _IndexRecord._(JSObject _) implements JSObject {
  external factory _IndexRecord({int bytes, int usedAt});

  external int get bytes;
  external int get usedAt;
}

/// Three object stores in one database: `bodies` (id to bytes), `index` (id to
/// size and time of last use, so listing never reads a body) and `meta` (the
/// format marker).
class IndexedDbSnapshotBackend implements SnapshotBackend {
  IndexedDbSnapshotBackend({this.name = 'pirc-snapshots'}) {
    ready = _open();
  }

  final String name;
  late final Future<void> ready;
  web.IDBDatabase? _database;

  static const _bodies = 'bodies';
  static const _index = 'index';
  static const _meta = 'meta';

  Future<void> _open() {
    final done = Completer<void>();
    final request = web.window.indexedDB.open(name, 1);
    request.onupgradeneeded = ((web.Event _) {
      final db = request.result as web.IDBDatabase;
      db.createObjectStore(_bodies);
      db.createObjectStore(_index);
      db.createObjectStore(_meta);
    }).toJS;
    request.onsuccess = ((web.Event _) {
      final db = request.result as web.IDBDatabase;
      // A tab of a newer build upgrades the database: it waits for every
      // other connection to close, and this one has nothing more to save.
      db.onversionchange = ((web.Event _) => db.close()).toJS;
      _database = db;
      done.complete();
    }).toJS;
    request.onerror = ((web.Event _) {
      done.completeError(StateError('IndexedDB: ${request.error?.message}'));
    }).toJS;
    return done.future;
  }

  /// Runs [body] in one transaction over [stores] and completes with what it
  /// returns once the transaction is committed.
  Future<T> _transaction<T>(
    List<String> stores,
    bool write,
    void Function(web.IDBTransaction tx, void Function(T) result) body,
  ) async {
    await ready;
    final tx = _database!.transaction(
      [for (final store in stores) store.toJS].toJS,
      write ? 'readwrite' : 'readonly',
    );
    final done = Completer<T>();
    T? value;
    tx.oncomplete = ((web.Event _) {
      if (!done.isCompleted) done.complete(value as T);
    }).toJS;
    tx.onerror = ((web.Event _) {
      if (!done.isCompleted) {
        done.completeError(StateError('IndexedDB: ${tx.error?.message}'));
      }
    }).toJS;
    tx.onabort = ((web.Event _) {
      if (!done.isCompleted) {
        done.completeError(
          StateError('IndexedDB aborted: ${tx.error?.message}'),
        );
      }
    }).toJS;
    body(tx, (result) => value = result);
    return done.future;
  }

  /// Calls [then] with a request's result when it succeeds.
  static void _onResult(
    web.IDBRequest request,
    void Function(JSAny? result) then,
  ) {
    request.onsuccess = ((web.Event _) => then(request.result)).toJS;
  }

  @override
  Future<List<SnapshotInfo>> list() =>
      _transaction<List<SnapshotInfo>>(const [_index], false, (tx, result) {
        final store = tx.objectStore(_index);
        final keys = store.getAllKeys();
        final values = store.getAll();
        List<Object?>? ids;
        _onResult(keys, (keysResult) {
          ids = (keysResult as JSArray<JSAny?>).toDart
              .map((key) => (key as JSString).toDart)
              .toList();
        });
        _onResult(values, (valuesResult) {
          final records = (valuesResult as JSArray<JSAny?>).toDart;
          final names = ids ?? const [];
          result([
            for (var i = 0; i < records.length && i < names.length; i++)
              SnapshotInfo(
                id: names[i]! as String,
                bytes: (records[i]! as _IndexRecord).bytes,
                usedAt: (records[i]! as _IndexRecord).usedAt,
              ),
          ]);
        });
      });

  @override
  Future<Uint8List?> read(String id) =>
      _transaction<Uint8List?>(const [_bodies], false, (tx, result) {
        _onResult(tx.objectStore(_bodies).get(id.toJS), (value) {
          result(value == null ? null : (value as JSUint8Array).toDart);
        });
      });

  @override
  Future<void> write(String id, Uint8List bytes, {required int usedAt}) =>
      _transaction<void>(const [_bodies, _index], true, (tx, result) {
        tx.objectStore(_bodies).put(bytes.toJS, id.toJS);
        tx
            .objectStore(_index)
            .put(_IndexRecord(bytes: bytes.length, usedAt: usedAt), id.toJS);
      });

  @override
  Future<void> touch(String id, int usedAt) =>
      _transaction<void>(const [_index], true, (tx, result) {
        final store = tx.objectStore(_index);
        _onResult(store.get(id.toJS), (value) {
          if (value == null) return;
          final bytes = (value as _IndexRecord).bytes;
          store.put(_IndexRecord(bytes: bytes, usedAt: usedAt), id.toJS);
        });
      });

  @override
  Future<void> delete(Iterable<String> ids) =>
      _transaction<void>(const [_bodies, _index], true, (tx, result) {
        for (final id in ids) {
          tx.objectStore(_bodies).delete(id.toJS);
          tx.objectStore(_index).delete(id.toJS);
        }
      });

  @override
  Future<void> clear() =>
      _transaction<void>(const [_bodies, _index, _meta], true, (tx, result) {
        tx.objectStore(_bodies).clear();
        tx.objectStore(_index).clear();
        tx.objectStore(_meta).clear();
      });

  @override
  Future<String?> readMarker() =>
      _transaction<String?>(const [_meta], false, (tx, result) {
        _onResult(tx.objectStore(_meta).get('marker'.toJS), (value) {
          result(value == null ? null : (value as JSString).toDart);
        });
      });

  @override
  Future<void> writeMarker(String marker) =>
      _transaction<void>(const [_meta], true, (tx, result) {
        tx.objectStore(_meta).put(marker.toJS, 'marker'.toJS);
      });
}
