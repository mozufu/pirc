import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

/// The version of what the store writes. A different one found on disk means
/// the data was written by another build of the format: it is dropped, never
/// read. Bump it when the shape of a snapshot changes.
const snapshotFormat = 1;

/// The most the store keeps in total; the least recently used go first.
const snapshotMaxBytes = 20 * 1024 * 1024;

/// The most one entry may take. A bigger answer is not kept (the screen just
/// loads it again next time).
const snapshotMaxEntryBytes = 4 * 1024 * 1024;

/// Whose data an entry is: one Gateway, one account on it. Another account
/// on the same Gateway, or the same account on another Gateway, never sees it.
@immutable
class SnapshotScope {
  const SnapshotScope({required this.gateway, this.account = ''});

  /// The Gateway's address, as the connection spells it.
  final String gateway;

  /// The Gateway's name for the signed-in account; empty while unknown.
  final String account;

  @override
  bool operator ==(Object other) =>
      other is SnapshotScope &&
      other.gateway == gateway &&
      other.account == account;

  @override
  int get hashCode => Object.hash(gateway, account);

  @override
  String toString() => 'SnapshotScope($gateway, $account)';
}

/// A value whose JSON is already bytes, such as an answer as it arrived. The
/// store puts them in place as they are.
@immutable
class EncodedSnapshot {
  const EncodedSnapshot(this.json);
  final Uint8List json;
}

/// Entries past this size are decoded away from the UI thread where the
/// platform has another one.
const _decodeApartFrom = 256 * 1024;

final _jsonBytes = JsonUtf8Encoder();
final _bytesJson = utf8.decoder.fuse(json.decoder);

Object? _decode(Uint8List bytes) => _bytesJson.convert(bytes);

/// What a read finds: the saved JSON and when it was saved.
@immutable
class Snapshot {
  const Snapshot({
    required this.key,
    required this.savedAt,
    required this.data,
  });

  final String key;
  final DateTime savedAt;

  /// The decoded JSON value that was written.
  final Object? data;
}

/// What a backend knows about an entry without reading it.
@immutable
class SnapshotInfo {
  const SnapshotInfo({
    required this.id,
    required this.bytes,
    required this.usedAt,
  });

  final String id;
  final int bytes;

  /// Milliseconds since the epoch of the last read or write.
  final int usedAt;
}

/// Where the entries live: files on Android and macOS, IndexedDB on the Web,
/// memory for a shared computer and for tests. The ids are
/// `gateway/account/name`, made of letters and digits; the store does every
/// rule (size, order of eviction, format), the backend only keeps bytes.
abstract interface class SnapshotBackend {
  /// Every entry, without its content.
  Future<List<SnapshotInfo>> list();

  Future<Uint8List?> read(String id);

  Future<void> write(String id, Uint8List bytes, {required int usedAt});

  Future<void> touch(String id, int usedAt);

  Future<void> delete(Iterable<String> ids);

  /// Removes everything, the format marker included.
  Future<void> clear();

  /// The marker the store wrote last (`null` on an empty backend).
  Future<String?> readMarker();

  Future<void> writeMarker(String marker);
}

/// A [SnapshotBackend] that keeps everything in memory: a shared computer
/// (nothing is left on the device) and tests.
class MemorySnapshotBackend implements SnapshotBackend {
  final _bytes = <String, Uint8List>{};
  final _used = <String, int>{};
  String? _marker;

  @override
  Future<List<SnapshotInfo>> list() async => [
    for (final entry in _bytes.entries)
      SnapshotInfo(
        id: entry.key,
        bytes: entry.value.length,
        usedAt: _used[entry.key] ?? 0,
      ),
  ];

  @override
  Future<Uint8List?> read(String id) async => _bytes[id];

  @override
  Future<void> write(String id, Uint8List bytes, {required int usedAt}) async {
    _bytes[id] = bytes;
    _used[id] = usedAt;
  }

  @override
  Future<void> touch(String id, int usedAt) async {
    if (_bytes.containsKey(id)) _used[id] = usedAt;
  }

  @override
  Future<void> delete(Iterable<String> ids) async {
    for (final id in ids) {
      _bytes.remove(id);
      _used.remove(id);
    }
  }

  @override
  Future<void> clear() async {
    _bytes.clear();
    _used.clear();
    _marker = null;
  }

  @override
  Future<String?> readMarker() async => _marker;

  @override
  Future<void> writeMarker(String marker) async => _marker = marker;
}

/// Saved answers of the Gateway, keyed by Gateway, account and a name the
/// caller picks (`threads`, `thread:<id>`). The content is whatever JSON the
/// caller gives; the store bounds the total size, drops the least recently
/// used first, and drops everything written by another [format] or app
/// version.
///
/// Every operation runs in turn, so a read sees every earlier write. A failing
/// backend never reaches the caller: a read finds nothing and a write is
/// lost, because the snapshots only make the app faster.
class SnapshotStore {
  SnapshotStore(
    SnapshotBackend backend, {
    this.appVersion = '',
    this.maxBytes = snapshotMaxBytes,
    this.maxEntryBytes = snapshotMaxEntryBytes,
    DateTime Function()? clock,
  }) : _backend = backend,
       _clock = clock ?? DateTime.now;

  /// A store that keeps nothing beyond this run.
  SnapshotStore.memory({
    String appVersion = '',
    int maxBytes = snapshotMaxBytes,
    int maxEntryBytes = snapshotMaxEntryBytes,
    DateTime Function()? clock,
  }) : this(
         MemorySnapshotBackend(),
         appVersion: appVersion,
         maxBytes: maxBytes,
         maxEntryBytes: maxEntryBytes,
         clock: clock,
       );

  final SnapshotBackend _backend;
  final DateTime Function() _clock;

  /// Part of the marker: a data from another app version is not read.
  final String appVersion;
  final int maxBytes;
  final int maxEntryBytes;

  final _index = <String, SnapshotInfo>{};

  /// Entries read since the last write, whose time of use is not yet kept.
  final _read = <String>{};
  Future<void> _turn = Future<void>.value();
  Future<void>? _opened;
  bool _closed = false;

  /// The latest time of use given out. A file keeps whole seconds only, so
  /// each use takes the next free second: what was used within one second is
  /// still in order after a restart.
  int _lastUse = 0;

  int _nextUse() => _lastUse = math.max(
    _clock().millisecondsSinceEpoch ~/ 1000 * 1000,
    _lastUse + 1000,
  );

  String get _marker => '$snapshotFormat|$appVersion';

  /// Runs [action] after everything asked before it, and after the store is
  /// opened. Errors of the backend end here.
  Future<T?> _run<T>(Future<T?> Function() action) {
    final result = _turn.then<T?>((_) async {
      if (_closed) return null;
      try {
        await (_opened ??= _open());
        return await action();
      } on Object catch (error) {
        // An opening that failed is tried again by the next call.
        if (_index.isEmpty) _opened = null;
        if (kDebugMode) debugPrint('snapshot store: $error');
        return null;
      }
    });
    _turn = result.then<void>((_) {});
    return result;
  }

  Future<void> _open() async {
    final marker = await _backend.readMarker();
    if (marker != _marker) {
      await _backend.clear();
      await _backend.writeMarker(_marker);
    }
    _index
      ..clear()
      ..addEntries([
        for (final info in await _backend.list()) MapEntry(info.id, info),
      ]);
    for (final info in _index.values) {
      _lastUse = math.max(_lastUse, info.usedAt);
    }
  }

  /// Waits until everything asked so far is done.
  Future<void> flush() => _run<void>(_keepUses);

  /// Reading writes nothing: when entries were used goes to the backend with
  /// the next change.
  Future<void> _keepUses() async {
    final ids = _read.toList();
    _read.clear();
    for (final id in ids) {
      final info = _index[id];
      if (info != null) await _backend.touch(id, info.usedAt);
    }
  }

  /// The ID prefix of [scope]: hashes only, so neither the Gateway address nor
  /// the account name appears in a file name.
  static String _prefix(SnapshotScope scope) =>
      '${_hash(scope.gateway)}/${_hash(scope.account)}';

  /// [scope] as one short text that names neither the Gateway nor the account.
  static String owner(SnapshotScope scope) =>
      _hash('${scope.gateway}\n${scope.account}');

  static String _hash(String text) =>
      sha256.convert(utf8.encode(text)).toString().substring(0, 16);

  /// `thread` for `thread:abc`: the part of the key that groups entries.
  static String _group(String key) {
    final colon = key.indexOf(':');
    final head = colon < 0 ? key : key.substring(0, colon);
    final clean = head.replaceAll(RegExp('[^A-Za-z0-9]'), '');
    return clean.isEmpty ? 'k' : clean;
  }

  static String _id(SnapshotScope scope, String key) =>
      '${_prefix(scope)}/${_group(key)}.${_hash(key)}';

  /// The entry [key] of [scope], or null when there is none (or it cannot be
  /// read). Counts as a use.
  Future<Snapshot?> read(SnapshotScope scope, String key) => _run<Snapshot>(
    () async {
      final id = _id(scope, key);
      if (!_index.containsKey(id)) return null;
      final bytes = await _backend.read(id);
      if (bytes == null) {
        _index.remove(id);
        return null;
      }
      final Object? record;
      try {
        record = bytes.length > _decodeApartFrom && !kIsWeb
            ? await compute(_decode, bytes)
            : _decode(bytes);
      } on FormatException {
        _index.remove(id);
        await _backend.delete([id]);
        return null;
      }
      if (record is! Map || record['k'] != key || record['t'] is! int) {
        _index.remove(id);
        await _backend.delete([id]);
        return null;
      }
      final info = _index[id]!;
      _index[id] = SnapshotInfo(id: id, bytes: info.bytes, usedAt: _nextUse());
      _read.add(id);
      return Snapshot(
        key: key,
        savedAt: DateTime.fromMillisecondsSinceEpoch(record['t'] as int),
        data: record['d'],
      );
    },
  );

  /// Saves [data] (JSON) as [key] of [scope]. With [keep], only the [keep]
  /// most recently used entries of [key]'s group (`thread:` for
  /// `thread:abc`) stay.
  Future<void> write(
    SnapshotScope scope,
    String key,
    Object? data, {
    int? keep,
  }) => _run<void>(() async {
    final now = _clock().millisecondsSinceEpoch;
    final Uint8List bytes;
    try {
      bytes = _record(key, now, data);
    } on Object {
      return;
    }
    if (bytes.length > maxEntryBytes) {
      // A copy from before would be older than the answer just read.
      await _delete([_id(scope, key)]);
      return;
    }
    // Another tab of a newer (or older) build wrote its marker: this one gives
    // way, so that the two never mix what they save.
    final marker = await _backend.readMarker();
    if (marker != null && marker != _marker) {
      _closed = true;
      return;
    }
    final id = _id(scope, key);
    await _keepUses();
    final used = _nextUse();
    await _backend.write(id, bytes, usedAt: used);
    _index[id] = SnapshotInfo(id: id, bytes: bytes.length, usedAt: used);
    if (keep != null) await _limitGroup(scope, key, keep, except: id);
    await _evict(except: id);
  });

  /// The entry as stored, built in one pass.
  static Uint8List _record(String key, int savedAt, Object? data) {
    if (data is! EncodedSnapshot) {
      final bytes = _jsonBytes.convert({'k': key, 't': savedAt, 'd': data});
      return bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
    }
    return (BytesBuilder(copy: false)
          ..add(utf8.encode('{"k":${jsonEncode(key)},"t":$savedAt,"d":'))
          ..add(data.json)
          ..addByte(0x7D))
        .takeBytes();
  }

  Future<void> _limitGroup(
    SnapshotScope scope,
    String key,
    int keep, {
    required String except,
  }) async {
    final prefix = '${_prefix(scope)}/${_group(key)}.';
    final group = [
      for (final info in _index.values)
        if (info.id.startsWith(prefix)) info,
    ]..sort((a, b) => b.usedAt.compareTo(a.usedAt));
    if (group.length <= keep) return;
    await _delete([
      for (final info in group.skip(keep))
        if (info.id != except) info.id,
    ]);
  }

  /// Drops the least recently used entries until the total fits.
  Future<void> _evict({required String except}) async {
    var total = _index.values.fold<int>(0, (sum, info) => sum + info.bytes);
    if (total <= maxBytes) return;
    final oldest = _index.values.where((info) => info.id != except).toList()
      ..sort((a, b) => a.usedAt.compareTo(b.usedAt));
    final drop = <String>[];
    for (final info in oldest) {
      if (total <= maxBytes) break;
      drop.add(info.id);
      total -= info.bytes;
    }
    await _delete(drop);
  }

  Future<void> _delete(Iterable<String> ids) async {
    final list = ids.toList();
    if (list.isEmpty) return;
    for (final id in list) {
      _index.remove(id);
    }
    await _backend.delete(list);
  }

  /// The number of bytes the entries take now.
  Future<int> totalBytes() async =>
      await _run<int>(
        () async => _index.values.fold<int>(0, (sum, info) => sum + info.bytes),
      ) ??
      0;

  /// The keys' entry count, for tests and diagnostics.
  Future<int> entryCount() async =>
      await _run<int>(() async => _index.length) ?? 0;

  /// Forgets one entry.
  Future<void> remove(SnapshotScope scope, String key) =>
      _run<void>(() => _delete([_id(scope, key)]));

  /// Forgets everything of one account on one Gateway.
  Future<void> clearScope(SnapshotScope scope) => _run<void>(() async {
    final prefix = '${_prefix(scope)}/';
    await _delete([
      for (final id in _index.keys)
        if (id.startsWith(prefix)) id,
    ]);
  });

  /// Forgets everything of every account on one Gateway.
  Future<void> clearGateway(String gateway) => _run<void>(() async {
    final prefix = '${_hash(gateway)}/';
    await _delete([
      for (final id in _index.keys)
        if (id.startsWith(prefix)) id,
    ]);
  });

  /// Forgets every account but [scope].
  Future<void> keepOnly(SnapshotScope scope) => _run<void>(() async {
    final prefix = '${_prefix(scope)}/';
    await _delete([
      for (final id in _index.keys)
        if (!id.startsWith(prefix)) id,
    ]);
  });

  /// Forgets everything.
  Future<void> clearAll() => _run<void>(() async {
    _index.clear();
    _read.clear();
    await _backend.clear();
    await _backend.writeMarker(_marker);
  });

  /// Stops the store; later calls do nothing. Completes when an operation that
  /// had already begun is over, so nothing is written after that.
  Future<void> close() {
    unawaited(flush());
    _closed = true;
    return _turn;
  }
}
