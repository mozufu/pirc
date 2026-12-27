import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/cache/snapshot_reads.dart';
import 'package:pirc_app/src/cache/snapshot_store.dart';
import 'package:pirc_app/src/chat/thread_data.dart';
import 'package:pirc_app/src/connection/storage.dart';

import 'support/chat_fixtures.dart';
import 'support/harness.dart';

/// Holds every read until [release] completes.
class _SlowBackend extends MemorySnapshotBackend {
  Completer<void>? release;

  @override
  Future<Uint8List?> read(String id) async {
    await release?.future;
    return super.read(id);
  }
}

void main() {
  appTest('older messages stay when the saved page is read after the '
      'Gateway\'s', (tester) async {
    Map<String, Object?> message(int seq) =>
        messageJson(seq, 'Message $seq', authorId: 'p-butler');
    final fixture = ConversationFixture()
      ..messages = [for (var seq = 51; seq <= 100; seq++) message(seq)]
      ..older[51] = [for (var seq = 1; seq <= 50; seq++) message(seq)];
    final backend = _SlowBackend();
    final first = await pumpApp(
      tester,
      gateway: fixture.install(),
      location: '/chat?open=pot:p-butler',
      width: 1300,
      reduceMotion: true,
      overrides: [persistentSnapshotBackendProvider.overrideWithValue(backend)],
    );
    final prefs = first.read(sharedPreferencesProvider);
    final saved = Saved(
      prefs: {for (final key in prefs.getKeys()) key: prefs.get(key)!},
    );
    await disposeApp(tester);

    backend.release = Completer<void>();
    final container = await pumpApp(
      tester,
      gateway: fixture.install(),
      location: '/chat?open=pot:p-butler',
      width: 1300,
      reduceMotion: true,
      saved: saved,
      // The saved page is still being read: nothing settles before it.
      settle: false,
      overrides: [persistentSnapshotBackendProvider.overrideWithValue(backend)],
    );
    final provider = threadControllerProvider('pot:p-butler');
    final keep = container.listen(provider, (_, _) {});
    addTearDown(keep.close);
    Future<void> turn() async {
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    await turn();
    expect(container.read(provider).messages, hasLength(50));
    await container.read(provider.notifier).loadOlder();
    expect(container.read(provider).messages, hasLength(100));

    backend.release!.complete();
    await tester.pumpAndSettle();
    await container.read(provider.notifier).refresh();
    await tester.pumpAndSettle();
    expect(container.read(provider).messages, hasLength(100));
  });
}
