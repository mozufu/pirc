import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../composer/composer_drafts.dart';
import '../connection/connection.dart';
import '../connection/connection_screens.dart' show reasonText;
import '../connection/hints.dart';
import '../platform/network_hint.dart';
import '../work/composer/attachments.dart';
import 'chat_files.dart';

/// Whether the app believes before sending that it is offline: the Gateway is
/// not being heard, or the device reports no network. These are hints, so a
/// send that uses this to skip the transport must make no call at all: then
/// the message provably never left, and Retry is safe. The hints never
/// downgrade a transport failure after a request was actually attempted.
bool knownOfflineBeforeSend(WidgetRef ref) =>
    ref.read(appConnectionStateProvider) != AppConnectionState.online ||
    !ref.read(deviceOnlineProvider);

/// Whether [error] leaves delivery unknown. Once a send was attempted, every
/// transport failure (including timeout and a stale offline hint) and every
/// proxy/Gateway 5xx may have saved the message. An explicit 4xx refusal means
/// the Gateway did not save it.
bool sendOutcomeUnknown(Object error) {
  if (error is TransportException) return true;
  if (error is ApiError) return error.status >= 500;
  return false;
}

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

/// The ComposerDrafts extra holding an [UncertainDraft] for a chat draft.
const sendUncertainKey = 'send-uncertain';

/// The ComposerDrafts extra holding the attempt currently on its way.
const sendPendingKey = 'send-pending';

/// A send whose POST is still in flight for an exact account/draft/targets,
/// so reopening the conversation cannot start a second POST for it.
@immutable
class PendingSend {
  const PendingSend({
    required this.token,
    required this.version,
    required this.body,
    this.files = const [],
    this.mentions = const [],
    this.all = false,
  });

  final String token;
  final ComposerDraftVersion version;
  final String body;

  /// The IDs of its files.
  final List<String> files;
  final List<String> mentions;
  final bool all;
}

/// A sent message whose answer was lost, kept with the exact account epoch and
/// draft version it was sent from so that sending an unchanged draft again
/// cannot duplicate it, while a newer draft or another account stays separate.
@immutable
class UncertainDraft {
  const UncertainDraft({
    required this.version,
    required this.body,
    this.files = const [],
    this.mentions = const [],
    this.all = false,
  });

  final ComposerDraftVersion version;
  final String body;

  /// The IDs of its files.
  final List<String> files;
  final List<String> mentions;
  final bool all;
}

/// "Not sure it arrived" with Check status and Send again, for a message whose
/// send answer was lost after it may have reached the Gateway. The draft
/// stays; checking only reads the conversation again. Send again is the user's
/// own decision, after a look at the conversation, that it did not arrive.
class SendUncertainNote extends StatelessWidget {
  const SendUncertainNote({
    super.key,
    required this.checking,
    required this.onCheck,
    required this.onSendAgain,
  });

  final bool checking;
  final VoidCallback onCheck;
  final VoidCallback onSendAgain;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return PircStatusBanner(
      key: const ValueKey('send-uncertain'),
      kind: PircStatusBannerKind.warning,
      icon: const Icon(LucideIcons.circleHelp),
      message: l10n.notSureArrived,
      detail: l10n.sendUncertainDetail,
      liveRegion: true,
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      actions: [
        TextButton(
          key: const ValueKey('send-uncertain-check'),
          onPressed: checking ? null : onCheck,
          child: Text(l10n.checkStatus),
        ),
        TextButton(
          key: const ValueKey('send-uncertain-send-again'),
          onPressed: checking ? null : onSendAgain,
          child: Text(l10n.sendAgain),
        ),
      ],
    );
  }
}

/// Posts a held message once, whether or not its screen is open, and clears
/// its draft; null when the draft is another one now. An answer that is lost
/// is recorded with the draft, so that it is not posted again.
Future<PostedMessage?> postHeld(
  ApiClient api, {
  required ComposerDrafts drafts,
  required String key,
  required String threadId,
  required String body,
  required ComposerDraftVersion version,
  List<String> mentions = const [],
  bool all = false,
  ComposerDraftVersion? targetsVersion,
  ChatFilesController? uploads,
  List<PendingAttachment> files = const [],
}) async {
  if (drafts.textVersion(key) != version) return null;
  final token = randomId();
  final fileIds = [for (final file in files) file.id];
  // Nothing was posted while the files are on their way.
  var posting = false;
  drafts.setExtra(
    key,
    sendPendingKey,
    PendingSend(
      token: token,
      version: version,
      body: body,
      files: fileIds,
      mentions: mentions,
      all: all,
    ),
  );
  try {
    await uploads?.send(api, threadId, files);
    posting = true;
    final posted = await ThreadsApi(
      api,
    ).post(threadId, body, mentions: mentions, all: all, fileIds: fileIds);
    drafts.clearTextIfVersion(key, version);
    uploads?.sent(fileIds);
    if (targetsVersion != null) {
      drafts.clearExtraIfVersion(key, 'targets', targetsVersion);
    }
    return posted;
  } on TransferCancelled {
    return null;
  } on PircException catch (error) {
    if (posting &&
        sendOutcomeUnknown(error) &&
        drafts.textVersion(key) == version) {
      drafts.setExtra(
        key,
        sendUncertainKey,
        UncertainDraft(
          version: version,
          body: body,
          files: fileIds,
          mentions: mentions,
          all: all,
        ),
      );
    }
    rethrow;
  } finally {
    final pending = drafts.extra(key, sendPendingKey);
    if (pending is PendingSend && pending.token == token) {
      drafts.setExtra(key, sendPendingKey, null);
    }
  }
}
