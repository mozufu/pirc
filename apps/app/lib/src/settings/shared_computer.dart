import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../cache/snapshot_reads.dart';
import '../connection/connection.dart' show isWebProvider;
import '../notifications/web_push_controller.dart';

/// "This is a shared computer, do not keep data on this device": the Web
/// build then keeps the lists and conversations it shows in memory only.
/// Without it they are saved in the browser (IndexedDB) so the next visit
/// shows them at once, until the user signs out. Choosing it also ends this
/// browser's Web Push (`webPushProvider` follows the choice).
class SharedComputerTile extends ConsumerWidget {
  const SharedComputerTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // A native build always keeps its saved answers; only the Web build asks.
    if (!ref.watch(isWebProvider)) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final shared = ref.watch(sharedComputerProvider);
    final stillListed = ref.watch(
      webPushProvider.select((push) => push.stillListed),
    );
    final row = GroupedSwitchRow(
      key: const ValueKey('shared-computer'),
      title: l10n.sharedComputerTitle,
      subtitle: l10n.sharedComputerNote,
      wrapSubtitle: true,
      value: shared,
      onChanged: (value) {
        ref.read(sharedComputerProvider.notifier).select(value);
        // The store is made again at once: on a shared computer that deletes
        // what the device already holds, not at the next read.
        ref.read(snapshotStoreProvider);
      },
    );
    if (!shared || !stillListed) return row;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        row,
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: PircInlineNotice(
            key: const ValueKey('shared-computer-still-listed'),
            tone: PircInlineNoticeTone.warning,
            text: l10n.pushWebStillListed,
          ),
        ),
      ],
    );
  }
}
