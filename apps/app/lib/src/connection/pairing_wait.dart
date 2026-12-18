import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import 'connection.dart';
import 'pairing_widgets.dart';

/// The state of a pairing whose token is already saved while the connection
/// is still connecting or offline. The router keeps `/pair` up until the
/// connection is really online, so this shows meaningful feedback and, when
/// offline, retries the saved credentials through the connection controller.
/// It never starts a second pairing request or asks for the link again.
class PairingSavedConnection extends ConsumerWidget {
  const PairingSavedConnection({
    super.key,
    required this.statusKey,
    required this.retryKey,
  });

  final Key statusKey;
  final Key retryKey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final phase = ref.watch(
      connectionProvider.select((status) => status.phase),
    );
    final offline = phase == ConnectionPhase.offline;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PairingFeedback(
          key: statusKey,
          tone: offline ? PairingFeedbackTone.danger : PairingFeedbackTone.info,
          icon: offline ? LucideIcons.circleX : LucideIcons.loader,
          text: offline ? l10n.pairUnreachable : l10n.pairChecking,
        ),
        if (offline) ...[
          const SizedBox(height: PircSpacing.stackLg),
          FilledButton.icon(
            key: retryKey,
            onPressed: () => ref.read(connectionProvider.notifier).retryNow(),
            icon: const Icon(LucideIcons.refreshCw),
            label: Text(l10n.retry),
          ),
        ],
      ],
    );
  }
}
