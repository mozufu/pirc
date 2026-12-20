@TestOn('browser')
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/cache/snapshot_backend_web.dart';
import 'package:pirc_app/src/cache/snapshot_store.dart';

// Runs in a browser only; the default (VM) run skips it. The package's
// flutter_test_config.dart needs the VM, so move it aside for the run:
//   mv test/flutter_test_config.dart /tmp/ftc.dart
//   flutter test --platform chrome test/snapshot_backend_web_test.dart
//   mv /tmp/ftc.dart test/flutter_test_config.dart

const _ana = SnapshotScope(gateway: 'https://one.test/', account: 'ana');
const _bob = SnapshotScope(gateway: 'https://one.test/', account: 'bob');

void main() {
  var run = 0;
  late IndexedDbSnapshotBackend backend;

  setUp(() async {
    // A database of its own per test.
    backend = IndexedDbSnapshotBackend(name: 'pirc-test-${run++}');
    await backend.ready;
  });

  test('entries survive reopening the database', () async {
    final first = SnapshotStore(backend, appVersion: '1');
    await first.write(_ana, 'threads', {
      'rows': [1, 2, 3],
    });
    await first.write(_bob, 'threads', {'rows': []});

    final reopened = IndexedDbSnapshotBackend(name: backend.name);
    await reopened.ready;
    final second = SnapshotStore(reopened, appVersion: '1');
    expect((await second.read(_ana, 'threads'))?.data, {
      'rows': [1, 2, 3],
    });
    expect((await second.read(_bob, 'threads'))?.data, {'rows': []});
    expect(await second.read(_ana, 'pots'), isNull);
  });

  test('the size bound evicts the least recently used', () async {
    var ms = 1000000;
    final store = SnapshotStore(
      backend,
      maxBytes: 800,
      clock: () => DateTime.fromMillisecondsSinceEpoch(ms += 1000),
    );
    for (final key in ['a', 'b', 'c']) {
      await store.write(_ana, key, {'x': 'z' * 200});
    }
    await store.read(_ana, 'a');
    await store.write(_ana, 'd', {'x': 'z' * 200});
    expect(await store.read(_ana, 'b'), isNull);
    expect(await store.read(_ana, 'a'), isNotNull);
    expect(await store.totalBytes(), lessThanOrEqualTo(800));
  });

  test('another app version empties the database', () async {
    await SnapshotStore(
      backend,
      appVersion: '1',
    ).write(_ana, 'threads', {'v': 1});
    final updated = SnapshotStore(backend, appVersion: '2');
    expect(await updated.read(_ana, 'threads'), isNull);
    expect(await updated.entryCount(), 0);
  });

  test('clearing a Gateway removes its entries', () async {
    final store = SnapshotStore(backend);
    await store.write(_ana, 'threads', 1);
    await store.write(_bob, 'threads', 2);
    await store.clearGateway(_ana.gateway);
    expect(await store.read(_ana, 'threads'), isNull);
    expect(await store.read(_bob, 'threads'), isNull);
    expect(await store.entryCount(), 0);
  });
}
