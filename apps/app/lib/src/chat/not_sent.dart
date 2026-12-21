import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../connection/connection_screens.dart' show reasonText;
import '../connection/data.dart';
import '../platform/network_hint.dart';

/// Whether [error] means the message never reached the Gateway: there was no
/// connection, or no answer. (A refusal by the Gateway is another case: it
/// says why in its own words.)
bool notReachedGateway(Object error) =>
    error is NotConnected || error is TransportException;

/// "Not sent · No internet connection" with Retry, above a composer that
/// kept its draft. Nothing is queued: the message goes out only when the user
/// taps Retry (or Send), and the reason is the real situation: no network on
/// the device, or a network with the Gateway not answering. The device's
/// report is a hint for the words only; Retry is never held back by it.
class NotSentNote extends ConsumerWidget {
  const NotSentNote({super.key, required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final reason = reasonText(l10n, ref.watch(offlineReasonProvider));
    return Padding(
      key: const ValueKey('not-sent'),
      padding: const EdgeInsets.fromLTRB(24, 0, 12, 4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              l10n.sendNotSentReason(reason),
              style: TextStyle(
                fontSize: PircType.caption.size,
                height: 18 / PircType.caption.size,
                color: colors['status.danger'],
              ),
            ),
          ),
          TextButton(
            key: const ValueKey('not-sent-retry'),
            onPressed: onRetry,
            child: Text(l10n.retry),
          ),
        ],
      ),
    );
  }
}
