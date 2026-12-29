import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/cache/other_tabs.dart';
import 'package:pirc_app/src/cache/snapshot_reads.dart';
import 'package:pirc_app/src/cache/snapshot_store.dart';
import 'package:pirc_app/src/composer/draft_storage.dart';
import 'package:pirc_app/src/connection/connection.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// What a device keeps for the next visit, and that it ends with the sign-in.
const _alice = SnapshotScope(gateway: 'https://g.test/', account: 'alice');
const _bob = SnapshotScope(gateway: 'https://g.test/', account: 'bob');

/// A backend whose operations wait while [hold] is set.
class _SlowBackend extends MemorySnapshotBackend {
  Completer<void>? hold;

  @override
  Future<String?> readMarker() async {
    await hold?.future;
    return super.readMarker();
  }

  @override
  Future<void> write(String id, Uint8List bytes, {required int usedAt}) async {
    await hold?.future;
    return super.write(id, bytes, usedAt: usedAt);
  }

  @override
  Future<void> delete(Iterable<String> ids) async {
    await hold?.future;
    return super.delete(ids);
  }
}

/// One tab (or one start) of the app over [backend] and the preferences.
Future<ProviderContainer> _tab(
  SnapshotBackend backend, {
  Stream<String?>? changes,
}) async {
  final prefs = await SharedPreferences.getInstance();
  final container = ProviderContainer(
    overrides: [
      isWebProvider.overrideWithValue(true),
      sharedPreferencesProvider.overrideWithValue(prefs),
      persistentSnapshotBackendProvider.overrideWithValue(backend),
      otherTabChangesProvider.overrideWithValue(
        changes ?? const Stream<String?>.empty(),
      ),
    ],
  );
  addTearDown(container.dispose);
  container.listen(otherTabsProvider, (_, _) {});
  return container;
}

SnapshotIdentity _identity(ProviderContainer tab) =>
    tab.read(snapshotIdentityProvider.notifier);

SnapshotStore _store(ProviderContainer tab) => tab.read(snapshotStoreProvider);

Future<void> _settle() async {
  for (var i = 0; i < 20; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('a start after an interrupted sign-out finishes the deletion', () async {
    final backend = _SlowBackend();
    final first = await _tab(backend);
    await _identity(first).connected(_alice);
    await _store(first).write(_alice, 'threads', ['kept']);
    expect(await backend.list(), hasLength(1));

    // The tab closes while the deletion waits for the browser.
    backend.hold = Completer<void>();
    unawaited(_identity(first).ended());
    await _settle();
    first.dispose();
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.containsKey(snapshotIdentityKey), isFalse);

    final left = MemorySnapshotBackend();
    final hold = backend.hold!;
    backend.hold = null;
    await left.writeMarker((await backend.readMarker())!);
    await left.write('a/b/threads.1', Uint8List(4), usedAt: 1);
    final second = await _tab(left);
    _store(second);
    await _settle();
    expect(await left.list(), isEmpty);
    expect(prefs.containsKey(PrefKeys.eraseSnapshots), isFalse);
    hold.complete();
  });

  test('answers saved after the shared-computer choice was taken back are '
      'deleted with the sign-in, also after a reload', () async {
    final backend = MemorySnapshotBackend();
    final tab = await _tab(backend);
    await _identity(tab).connected(_alice);
    final shared = tab.read(sharedComputerProvider.notifier);
    shared.select(true);
    _store(tab);
    await _settle();
    shared.select(false);
    await _store(tab).write(_alice, 'threads', ['again']);
    await _settle();
    expect(await backend.list(), hasLength(1));
    tab.dispose();

    final reloaded = await _tab(backend);
    expect(reloaded.read(snapshotIdentityProvider), _alice);
    await _identity(reloaded).ended();
    expect(await backend.list(), isEmpty);
  });

  test('a connection drops what any other account left', () async {
    final backend = MemorySnapshotBackend();
    final first = await _tab(backend);
    await _store(first).write(_bob, 'threads', ['left behind']);
    first.dispose();

    final tab = await _tab(backend);
    await _identity(tab).connected(_alice);
    await _store(tab).write(_alice, 'threads', ['mine']);
    expect(await backend.list(), hasLength(1));
    expect((await _store(tab).read(_alice, 'threads'))!.data, ['mine']);
  });

  test('the shared-computer choice made while the store is opening leaves '
      'nothing', () async {
    final backend = _SlowBackend()..hold = Completer<void>();
    final tab = await _tab(backend);
    await _identity(tab).connected(_alice);
    unawaited(_store(tab).write(_alice, 'capabilities', {'user': 'alice'}));
    await _settle();
    tab.read(sharedComputerProvider.notifier).select(true);
    _store(tab);
    await _settle();
    backend.hold!.complete();
    backend.hold = null;
    await _settle();
    expect(await backend.list(), isEmpty);
  });

  test('a saved answer the screen cannot read is deleted', () async {
    final backend = MemorySnapshotBackend();
    final tab = await _tab(backend);
    await _identity(tab).connected(_alice);
    await _store(tab).write(_alice, 'threads', {'reads': <String, Object?>{}});
    final read = FutureProvider<Object?>(
      (ref) => readSaved<Object>(
        ref,
        'threads',
        (_) async => throw const FormatException(),
      ),
    );
    tab.listen(read, (_, _) {});
    expect(await tab.read(read.future), isNull);
    await _settle();
    expect(await backend.list(), isEmpty);
  });

  test('another account deletes the drafts the browser held', () async {
    final tab = await _tab(MemorySnapshotBackend());
    final prefs = await SharedPreferences.getInstance();
    await _identity(tab).connected(_alice);
    await prefs.setString('draft.new', 'text of alice');
    await _identity(tab).connected(_bob);
    await _identity(tab).connected(_alice);
    expect(prefs.getKeys().where(isStoredDraftKey), isEmpty);
  });

  test(
    'the shared-computer choice deletes the stored drafts at once',
    () async {
      final tab = await _tab(MemorySnapshotBackend());
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('draft.new', 'unsent');
      tab.read(sharedComputerProvider.notifier).select(true);
      await _settle();
      expect(prefs.getKeys().where(isStoredDraftKey), isEmpty);
    },
  );

  group('another tab', () {
    test(
      'that signs in as someone else ends this account\'s answers',
      () async {
        final backend = MemorySnapshotBackend();
        final changes = StreamController<String?>();
        final tab = await _tab(backend, changes: changes.stream);
        await _identity(tab).connected(_alice);
        await _store(tab).write(_alice, 'threads', ['kept']);

        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(
          snapshotIdentityKey,
          jsonEncode({'gateway': _bob.gateway, 'account': _bob.account}),
        );
        changes.add(snapshotIdentityKey);
        await _settle();
        expect(tab.read(snapshotIdentityProvider), isNull);
        expect(await backend.list(), isEmpty);
      },
    );

    test('that chooses the shared computer stops this one too', () async {
      final backend = MemorySnapshotBackend();
      final changes = StreamController<String?>();
      final tab = await _tab(backend, changes: changes.stream);
      await _identity(tab).connected(_alice);
      await _store(tab).write(_alice, 'threads', ['kept']);
      tab.read(draftStorageProvider).write('draft.s1', 'unsent');

      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(PrefKeys.sharedComputer, true);
      changes.add(PrefKeys.sharedComputer);
      await _settle();
      expect(tab.read(sharedComputerProvider), isTrue);
      await _store(tab).write(_alice, 'pots', ['later']);
      tab.read(draftStorageProvider).write('draft.s2', 'later');
      await _settle();
      expect(await backend.list(), isEmpty);
      expect(prefs.getKeys().where(isStoredDraftKey), isEmpty);
      expect(tab.read(snapshotIdentityProvider), _alice);
    });

    test('that signs out ends what this one keeps', () async {
      final backend = MemorySnapshotBackend();
      final changes = StreamController<String?>();
      final tab = await _tab(backend, changes: changes.stream);
      await _identity(tab).connected(_alice);
      await _store(tab).write(_alice, 'threads', ['kept']);
      tab.read(draftStorageProvider).write('draft.s1', 'unsent');

      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(snapshotIdentityKey);
      changes.add(snapshotIdentityKey);
      await _settle();
      expect(tab.read(snapshotIdentityProvider), isNull);
      expect(await backend.list(), isEmpty);
      expect(prefs.getKeys().where(isStoredDraftKey), isEmpty);
    });

    test('that keeps the same account changes nothing', () async {
      final backend = MemorySnapshotBackend();
      final changes = StreamController<String?>();
      final tab = await _tab(backend, changes: changes.stream);
      await _identity(tab).connected(_alice);
      await _store(tab).write(_alice, 'threads', ['kept']);
      changes.add(snapshotIdentityKey);
      await _settle();
      expect(tab.read(snapshotIdentityProvider), _alice);
      expect(await backend.list(), hasLength(1));
    });
  });

  test('stored drafts wait for their own account', () async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('draft.new', 'written by an earlier version');
    switchStoredDrafts(prefs, 'a');
    expect(prefs.getString('draft.new'), 'written by an earlier version');
    switchStoredDrafts(prefs, 'b');
    expect(prefs.getKeys().where(isStoredDraftKey), isEmpty);
    await prefs.setString('draft.new', 'text of b');
    switchStoredDrafts(prefs, 'a');
    expect(prefs.getString('draft.new'), 'written by an earlier version');
    purgeStoredDrafts(prefs);
    expect(prefs.getKeys(), isEmpty);
  });
}
