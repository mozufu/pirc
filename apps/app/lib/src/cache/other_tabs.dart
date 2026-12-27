import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../connection/storage.dart';
import 'other_tabs_stub.dart'
    if (dart.library.js_interop) 'other_tabs_web.dart'
    as platform;
import 'snapshot_reads.dart';

/// The names of the preferences that other tabs of this browser change.
final otherTabChangesProvider = Provider<Stream<String?>>(
  (ref) => platform.otherTabChanges(),
);

/// Follows two choices made in another tab: "This is a shared computer", and
/// the end of the sign-in. Both decide what this browser may keep, so a tab
/// that was already open stops keeping it too, and deletes what it wrote after
/// the other tab had cleaned up.
final otherTabsProvider = Provider<void>((ref) {
  final changes = ref.watch(otherTabChangesProvider).listen((name) async {
    if (name != null &&
        name != PrefKeys.sharedComputer &&
        name != snapshotIdentityKey) {
      return;
    }
    await ref.read(sharedPreferencesProvider).reload();
    if (!ref.mounted) return;
    ref.read(sharedComputerProvider.notifier).follow();
    if (ref.read(sharedComputerProvider)) {
      // The store is made again at once, which deletes what is on the device.
      ref.read(snapshotStoreProvider);
      return;
    }
    await ref.read(snapshotIdentityProvider.notifier).follow();
  });
  ref.onDispose(changes.cancel);
});
