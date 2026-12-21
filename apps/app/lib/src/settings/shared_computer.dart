import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../cache/snapshot_reads.dart';
import '../connection/connection.dart' show isWebProvider;

/// "This is a shared computer, do not keep data on this device": the Web
/// build then keeps the lists and conversations it shows in memory only.
/// Without it they are saved in the browser (IndexedDB) so the next visit
/// shows them at once, until the user signs out.
class SharedComputerTile extends ConsumerWidget {
  const SharedComputerTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // A native build always keeps its saved answers; only the Web build asks.
    if (!ref.watch(isWebProvider)) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    return SwitchListTile(
      key: const ValueKey('shared-computer'),
      title: Text(l10n.sharedComputerTitle),
      subtitle: Text(l10n.sharedComputerNote),
      value: ref.watch(sharedComputerProvider),
      onChanged: (value) {
        PircHaptics.light(context);
        ref.read(sharedComputerProvider.notifier).select(value);
        // The store is made again at once: on a shared computer that deletes
        // what the device already holds, not at the next read.
        ref.read(snapshotStoreProvider);
      },
    );
  }
}
