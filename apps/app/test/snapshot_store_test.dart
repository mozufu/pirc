import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:pirc_app/src/cache/snapshot_backend_io.dart';
import 'package:pirc_app/src/cache/snapshot_store.dart';

const _ana = SnapshotScope(gateway: 'https://one.test/', account: 'ana');
const _bob = SnapshotScope(gateway: 'https://one.test/', account: 'bob');
const _other = SnapshotScope(gateway: 'https://two.test/', account: 'ana');

/// A clock that moves one second at every reading, so "least recently used"
/// is a total order.
DateTime Function() _ticking() {
  var ms = 1000000;
  return () => DateTime.fromMillisecondsSinceEpoch(ms += 1000);
}

/// A JSON value of about [bytes] bytes.
Map<String, Object?> _blob(int bytes) => {'x': 'a' * bytes};

class _Counting extends MemorySnapshotBackend {
  int writes = 0;
  Uint8List? last;

  @override
  Future<void> write(String id, Uint8List bytes, {required int usedAt}) {
    writes++;
    last = bytes;
    return super.write(id, bytes, usedAt: usedAt);
  }

  @override
  Future<void> touch(String id, int usedAt) {
    writes++;
    return super.touch(id, usedAt);
  }
}

void main() {
  group('keys', () {
    test('an entry is found under its Gateway, account and key only', () async {
      final store = SnapshotStore.memory();
      await store.write(_ana, 'threads', {'n': 1});
      await store.write(_ana, 'pots', {'n': 2});

      expect((await store.read(_ana, 'threads'))?.data, {'n': 1});
      expect((await store.read(_ana, 'pots'))?.data, {'n': 2});
      expect(await store.read(_bob, 'threads'), isNull, reason: 'account');
      expect(await store.read(_other, 'threads'), isNull, reason: 'Gateway');
      expect(await store.read(_ana, 'sessions'), isNull, reason: 'key');
    });

    test('a read returns when the entry was saved', () async {
      final store = SnapshotStore.memory(
        clock: () => DateTime.fromMillisecondsSinceEpoch(1700000000000),
      );
      await store.write(_ana, 'threads', [1, 2]);
      final snapshot = await store.read(_ana, 'threads');
      expect(snapshot?.savedAt.millisecondsSinceEpoch, 1700000000000);
      expect(snapshot?.data, [1, 2]);
    });

    test('a write replaces the entry of the same key', () async {
      final store = SnapshotStore.memory();
      await store.write(_ana, 'threads', {'v': 1});
      await store.write(_ana, 'threads', {'v': 2});
      expect((await store.read(_ana, 'threads'))?.data, {'v': 2});
      expect(await store.entryCount(), 1);
    });

    test('the Gateway address and the account name are not in an id', () async {
      final backend = MemorySnapshotBackend();
      final store = SnapshotStore(backend);
      await store.write(_ana, 'threads', 1);
      final ids = [for (final info in await backend.list()) info.id];
      expect(ids, hasLength(1));
      expect(ids.single, isNot(contains('one.test')));
      expect(ids.single, isNot(contains('ana')));
    });
  });

  group('size bound and eviction', () {
    test('the least recently used entries go first', () async {
      final store = SnapshotStore.memory(maxBytes: 800, clock: _ticking());
      await store.write(_ana, 'a', _blob(200));
      await store.write(_ana, 'b', _blob(200));
      await store.write(_ana, 'c', _blob(200));
      // Using "a" makes "b" the oldest.
      expect(await store.read(_ana, 'a'), isNotNull);
      await store.write(_ana, 'd', _blob(200));

      expect(await store.read(_ana, 'b'), isNull);
      expect(await store.read(_ana, 'a'), isNotNull);
      expect(await store.read(_ana, 'c'), isNotNull);
      expect(await store.read(_ana, 'd'), isNotNull);
      expect(await store.totalBytes(), lessThanOrEqualTo(800));
    });

    test('the total never stays above the bound', () async {
      final store = SnapshotStore.memory(maxBytes: 5000, clock: _ticking());
      for (var i = 0; i < 40; i++) {
        await store.write(_ana, 'k$i', _blob(700));
        expect(await store.totalBytes(), lessThanOrEqualTo(5000));
      }
      expect(await store.read(_ana, 'k39'), isNotNull);
    });

    test('the default bound is 20 MB', () {
      expect(snapshotMaxBytes, 20 * 1024 * 1024);
    });

    test(
      'an answer over the entry limit is not kept, nor its old copy',
      () async {
        final store = SnapshotStore.memory(maxEntryBytes: 500);
        await store.write(_ana, 'big', _blob(100));
        expect(await store.read(_ana, 'big'), isNotNull);
        await store.write(_ana, 'big', _blob(600));
        expect(await store.read(_ana, 'big'), isNull);
      },
    );

    test('only the newest entries of a group stay', () async {
      final store = SnapshotStore.memory(clock: _ticking());
      for (var i = 0; i < 5; i++) {
        await store.write(_ana, 'thread:t$i', {'i': i}, keep: 3);
      }
      await store.write(_ana, 'threads', {'list': true}, keep: 3);
      expect(await store.read(_ana, 'thread:t0'), isNull);
      expect(await store.read(_ana, 'thread:t1'), isNull);
      for (final key in ['thread:t2', 'thread:t3', 'thread:t4', 'threads']) {
        expect(await store.read(_ana, key), isNotNull, reason: key);
      }
    });

    test('a thread opened again counts as recently used', () async {
      final store = SnapshotStore.memory(clock: _ticking());
      for (var i = 0; i < 3; i++) {
        await store.write(_ana, 'thread:t$i', {'i': i}, keep: 3);
      }
      await store.read(_ana, 'thread:t0');
      await store.write(_ana, 'thread:t3', {'i': 3}, keep: 3);
      expect(await store.read(_ana, 'thread:t0'), isNotNull);
      expect(await store.read(_ana, 'thread:t1'), isNull);
    });
  });

  group('what reading and saving cost', () {
    test('a read writes nothing until something else is saved', () async {
      final backend = _Counting();
      final store = SnapshotStore(backend, clock: _ticking());
      await store.write(_ana, 'a', {'v': 1});
      await store.write(_ana, 'b', {'v': 2});
      final writes = backend.writes;
      for (var i = 0; i < 5; i++) {
        await store.read(_ana, 'a');
      }
      expect(backend.writes, writes);
      await store.write(_ana, 'c', {'v': 3});
      // The new entry, and the one time of use kept with it.
      expect(backend.writes, writes + 2);
    });

    test('an encoded value is put in as it is', () async {
      final backend = _Counting();
      final store = SnapshotStore(backend);
      // Spaces that writing the value again would not keep.
      const answer = '{ "title" : "caf\u00e9" }';
      await store.write(
        _ana,
        'a',
        EncodedSnapshot(Uint8List.fromList(utf8.encode(answer))),
      );
      expect(utf8.decode(backend.last!), contains(answer));
      expect((await store.read(_ana, 'a'))!.data, {'title': 'café'});
    });

    test('a large entry is read back whole', () async {
      final store = SnapshotStore.memory();
      final data = {'text': 'é' * (200 * 1024)};
      await store.write(_ana, 'a', data);
      expect((await store.read(_ana, 'a'))!.data, data);
    });
  });

  group('format version', () {
    test('a store written by another format is dropped, not read', () async {
      final backend = MemorySnapshotBackend();
      final first = SnapshotStore(backend, appVersion: '1.0.0');
      await first.write(_ana, 'threads', {'v': 1});
      expect(await first.read(_ana, 'threads'), isNotNull);

      // Another format number in the marker, as a later build would leave.
      await backend.writeMarker('${snapshotFormat + 1}|1.0.0');
      final second = SnapshotStore(backend, appVersion: '1.0.0');
      expect(await second.read(_ana, 'threads'), isNull);
      expect(await second.entryCount(), 0);
      expect(await backend.readMarker(), '$snapshotFormat|1.0.0');
    });

    test('an app update drops the snapshots', () async {
      final backend = MemorySnapshotBackend();
      await SnapshotStore(
        backend,
        appVersion: '1.0.0',
      ).write(_ana, 'threads', {'v': 1});
      final updated = SnapshotStore(backend, appVersion: '1.1.0');
      expect(await updated.read(_ana, 'threads'), isNull);
      // And what the updated app writes is kept for its next start.
      await updated.write(_ana, 'threads', {'v': 2});
      final again = SnapshotStore(backend, appVersion: '1.1.0');
      expect((await again.read(_ana, 'threads'))?.data, {'v': 2});
    });

    test('an entry that cannot be read is dropped, not misread', () async {
      final backend = MemorySnapshotBackend();
      final store = SnapshotStore(backend);
      await store.write(_ana, 'threads', {'v': 1});
      final id = (await backend.list()).single.id;
      await backend.write(
        id,
        Uint8List.fromList(utf8.encode('{not json')),
        usedAt: 1,
      );
      final again = SnapshotStore(backend);
      expect(await again.read(_ana, 'threads'), isNull);
      expect(await backend.list(), isEmpty);
    });

    test(
      'a backend that fails leaves the app a store that finds nothing',
      () async {
        final store = SnapshotStore(_BrokenBackend());
        await store.write(_ana, 'threads', {'v': 1});
        expect(await store.read(_ana, 'threads'), isNull);
      },
    );
  });

  test('a store of another version on the same data takes it over', () async {
    final backend = MemorySnapshotBackend();
    final old = SnapshotStore(backend, appVersion: '1');
    const scope = SnapshotScope(gateway: 'https://g.test', account: 'a');
    await old.write(scope, 'sessions', 'old');

    final newer = SnapshotStore(backend, appVersion: '2');
    await newer.write(scope, 'sessions', 'new');
    await old.write(scope, 'sessions', 'stale');
    await old.write(scope, 'pots', 'stale');

    expect((await newer.read(scope, 'sessions'))?.data, 'new');
    expect(await newer.read(scope, 'pots'), isNull);
    expect(await backend.list(), hasLength(1));
  });

  group('clearing', () {
    Future<SnapshotStore> filled() async {
      final store = SnapshotStore.memory();
      for (final scope in [_ana, _bob, _other]) {
        await store.write(scope, 'threads', {'for': scope.account});
        await store.write(scope, 'thread:t1', {'for': scope.account});
      }
      return store;
    }

    test('an account is cleared alone (sign-out, account switch)', () async {
      final store = await filled();
      await store.clearScope(_ana);
      expect(await store.read(_ana, 'threads'), isNull);
      expect(await store.read(_ana, 'thread:t1'), isNull);
      expect(await store.read(_bob, 'threads'), isNotNull);
      expect(await store.read(_other, 'threads'), isNotNull);
    });

    test('a Gateway is cleared with all its accounts (unpair)', () async {
      final store = await filled();
      await store.clearGateway(_ana.gateway);
      expect(await store.read(_ana, 'threads'), isNull);
      expect(await store.read(_bob, 'threads'), isNull);
      expect(await store.read(_other, 'threads'), isNotNull);
    });

    test('everything can be cleared', () async {
      final store = await filled();
      await store.clearAll();
      expect(await store.entryCount(), 0);
      await store.write(_ana, 'threads', 1);
      expect(await store.read(_ana, 'threads'), isNotNull);
    });
  });

  group('files', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('pirc-snap-'));
    tearDown(() => dir.deleteSync(recursive: true));

    final clock = _ticking();
    SnapshotStore open({String appVersion = '1', int? maxBytes}) =>
        SnapshotStore(
          FileSnapshotBackend(Directory(p.join(dir.path, 'snapshots'))),
          appVersion: appVersion,
          maxBytes: maxBytes ?? snapshotMaxBytes,
          clock: clock,
        );

    test('entries survive a restart', () async {
      await open().write(_ana, 'threads', {'v': 1});
      final reopened = open();
      expect((await reopened.read(_ana, 'threads'))?.data, {'v': 1});
      expect(await reopened.read(_bob, 'threads'), isNull);
    });

    test('the order of use survives a restart', () async {
      final first = open(maxBytes: 800);
      await first.write(_ana, 'a', _blob(200));
      await first.write(_ana, 'b', _blob(200));
      await first.read(_ana, 'a');
      await first.flush();
      final second = open(maxBytes: 800);
      await second.write(_ana, 'c', _blob(200));
      await second.write(_ana, 'd', _blob(200));
      expect(await second.read(_ana, 'b'), isNull);
      expect(await second.read(_ana, 'a'), isNotNull);
    });

    test('uses within one second keep their order over a restart', () async {
      final second = DateTime(2026, 1, 1, 12);
      SnapshotStore store() => SnapshotStore(
        FileSnapshotBackend(Directory(p.join(dir.path, 'snapshots'))),
        maxBytes: 800,
        clock: () => second,
      );
      final first = store();
      // Written, then used again, in an order their names do not give.
      await first.write(_ana, 'b', _blob(200));
      await first.write(_ana, 'c', _blob(200));
      await first.write(_ana, 'a', _blob(200));
      await first.read(_ana, 'b');
      await first.flush();
      final again = store();
      await again.write(_ana, 'd', _blob(200));
      await again.write(_ana, 'e', _blob(200));
      expect(await again.read(_ana, 'c'), isNull);
      expect(await again.read(_ana, 'b'), isNotNull);
    });

    test('an app update empties the folder', () async {
      await open().write(_ana, 'threads', {'v': 1});
      final updated = open(appVersion: '2');
      expect(await updated.read(_ana, 'threads'), isNull);
      final files = Directory(p.join(dir.path, 'snapshots'))
          .listSync(recursive: true)
          .whereType<File>()
          .where((file) => file.path.endsWith('.snap'));
      expect(files, isEmpty);
    });

    test('clearing a scope removes its files and the empty folders', () async {
      final store = open();
      await store.write(_ana, 'threads', 1);
      await store.write(_other, 'threads', 1);
      await store.clearGateway(_ana.gateway);
      await store.flush();
      final left = Directory(
        p.join(dir.path, 'snapshots'),
      ).listSync().whereType<Directory>();
      expect(left, hasLength(1), reason: 'only the other Gateway remains');
    });

    test('a half-written file from a crash is not an entry', () async {
      final store = open();
      await store.write(_ana, 'threads', {'v': 1});
      final file = Directory(p.join(dir.path, 'snapshots'))
          .listSync(recursive: true)
          .whereType<File>()
          .firstWhere((f) => f.path.endsWith('.snap'));
      File('${file.path}.tmp').writeAsStringSync('{"k":');
      final reopened = open();
      expect(await reopened.entryCount(), 1);
      expect(File('${file.path}.tmp').existsSync(), isFalse);
    });
  });
}

class _BrokenBackend extends MemorySnapshotBackend {
  @override
  Future<void> write(String id, Uint8List bytes, {required int usedAt}) =>
      throw const FileSystemException('disk full');

  @override
  Future<String?> readMarker() => throw const FileSystemException('no disk');
}
