import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../connection/connection.dart';
import '../connection/data.dart';
import '../conversation_card_layout.dart';
import '../diagnostics/shown_error.dart';
import 'not_sent.dart';
import 'refusal.dart';
import 'session_controller.dart';

/// The first message of [sessionId] that its agent has not taken, or null.
/// Any device of the account may send or discard it.
final firstMessageProvider = FutureProvider.autoDispose
    .family<Preparation?, String>((ref, sessionId) async {
      final api = ref.watch(apiProvider);
      if (api == null) return null;
      try {
        final reply = await api.get(
          '/api/conversation-submissions/session/'
          '${Uri.encodeComponent(sessionId)}',
        );
        return reply is Map ? Preparation.fromJson(reply['preparation']) : null;
      } on ApiError catch (error) {
        if (error.status == 404) return null;
        rethrow;
      }
    });

/// The message a conversation was created for, while it was not sent: its
/// text, what became of it, "Send again" and "Discard". Without it the
/// conversation would be blank and would refuse everything.
class FirstMessageCard extends ConsumerStatefulWidget {
  const FirstMessageCard({super.key, required this.sessionId});
  final String sessionId;

  @override
  ConsumerState<FirstMessageCard> createState() => _FirstMessageCardState();
}

class _FirstMessageCardState extends ConsumerState<FirstMessageCard> {
  bool _busy = false;
  String? _error;
  String? _errorId;

  /// The retry that has no answer yet: it stays the same retry.
  String? _retryId;

  void _read() => ref.invalidate(firstMessageProvider(widget.sessionId));

  Future<void> _run(Future<void> Function(FirstSendClient client) act) async {
    final api = ref.read(apiProvider);
    if (api == null || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await act(FirstSendClient(api));
    } on PircException catch (error) {
      if (!mounted) return;
      if (!ref.read(connectionProvider.notifier).report(error) && mounted) {
        setState(() {
          _error = error is ApiError ? error.code : error.message;
          _errorId = shownRequestId(error);
        });
      }
    }
    if (!mounted) return;
    _read();
    setState(() => _busy = false);
  }

  Future<bool> _confirmTakeover(String name) async {
    if (!mounted) return false;
    final l10n = AppLocalizations.of(context);
    return showPircConfirmSheet(
      context,
      title: l10n.takeoverConfirm(name.isEmpty ? l10n.anotherDevice : name),
      cancelLabel: l10n.cancel,
      confirmLabel: l10n.send,
    );
  }

  Future<void> _sendAgain(Preparation found) => _run((client) async {
    final session = ref.read(
      sessionControllerProvider(widget.sessionId).notifier,
    );
    var current = found;
    if (current.state == 'accepted') {
      current = await client.materialize(current.operationId);
    }
    if (!mounted) return;
    final previous = current.messageAdmission?.commandId;
    Future<void> post(ControlLease lease) async {
      if (current.state == 'admission_failed' && previous != null) {
        await client.retry(
          current.operationId,
          retryId: _retryId ??= randomId(),
          previousCommandId: previous,
          lease: lease,
        );
        _retryId = null;
      } else {
        await client.dispatch(current.operationId, lease);
      }
    }

    final lease = await _lease(session);
    if (lease == null || !mounted) return;
    try {
      await post(lease);
    } on LostControl {
      if (!mounted) return;
      session.dropControl();
      final again = await _lease(session);
      if (again == null || !mounted) return;
      await post(again);
    }
    if (!mounted) return;
    ref.read(notSentProvider.notifier).clear(widget.sessionId);
    await session.reload();
  });

  /// The lease to send under; null, with the reason on the card, without one.
  Future<ControlLease?> _lease(SessionController session) async {
    switch (await session.leaseForSend(confirm: _confirmTakeover)) {
      case LeaseGranted(:final lease):
        return lease;
      case LeaseRefused():
        if (mounted) setState(() => _error = 'lost_control');
      case LeaseDeclined():
    }
    return null;
  }

  /// "Check status": the receipt, which never sends.
  Future<void> _check(Preparation found) => _run((client) async {
    await client.receipt(found.operationId);
    if (!mounted) return;
    await ref
        .read(sessionControllerProvider(widget.sessionId).notifier)
        .reload();
  });

  Future<void> _discard() async {
    final l10n = AppLocalizations.of(context);
    final sure = await showPircConfirmSheet(
      context,
      title: l10n.firstDiscardTitle,
      message: l10n.firstDiscardBody,
      cancelLabel: l10n.cancel,
      confirmLabel: l10n.firstDiscard,
      danger: true,
    );
    if (!sure || !mounted) return;
    final router = GoRouter.of(context);
    await _run((client) async {
      await SessionsApi(client.api).delete(widget.sessionId);
      if (!mounted) return;
      ref.read(notSentProvider.notifier).clear(widget.sessionId);
      ref.invalidate(sessionsProvider);
      router.go('/work');
    });
  }

  @override
  Widget build(BuildContext context) {
    final found = ref.watch(firstMessageProvider(widget.sessionId)).value;
    // A new run means the message may have been taken meanwhile.
    ref.listen(
      sessionControllerProvider(
        widget.sessionId,
      ).select((view) => view.state?.run?.id),
      (_, _) => _read(),
    );
    if (found == null || found.state == 'admitted') {
      return const SizedBox.shrink();
    }
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    final colors = PircColorTokens.of(context);
    final message = found.submission?['message'];
    final attachments = found.submission?['attachments'];
    final onWay = found.state == 'sending' || found.state == 'stopping';
    final unknown = found.state == 'outcome_unknown';
    final title = switch (found.state) {
      'sending' || 'stopping' => l10n.firstSending,
      'outcome_unknown' => l10n.notSureArrived,
      'admission_failed' => l10n.firstRefused,
      _ => l10n.firstNotSent,
    };
    final sendable =
        found.state == 'accepted' ||
        found.state == 'ready' ||
        (found.state == 'admission_failed' &&
            (found.messageAdmission?.retryEligible ?? false) &&
            found.messageAdmission?.commandId != null);
    final error = _error;
    return ConversationCardFrame(
      child: Container(
        key: const ValueKey('first-message-card'),
        padding: const EdgeInsets.all(PircSpacing.stackLg),
        decoration: BoxDecoration(
          color: colors['surface.layer'],
          borderRadius: BorderRadius.circular(PircRadius.lg),
          boxShadow: Theme.of(context).extension<PircElevationTokens>()?.card,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: PircSpacing.stackSm,
          children: [
            Text(title, style: text.titleSmall),
            if (message is String && message.isNotEmpty)
              Text(message, maxLines: 6, overflow: TextOverflow.ellipsis),
            if (attachments is List)
              for (final file in attachments)
                if (file is Map && file['name'] is String)
                  Row(
                    spacing: PircSpacing.stackXs,
                    children: [
                      Icon(
                        LucideIcons.paperclip,
                        size: 14,
                        color: colors['text.muted'],
                      ),
                      Flexible(
                        child: Text(
                          file['name'] as String,
                          style: text.bodySmall,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
            if (error != null) ...[
              Text(
                knownRefusal(l10n, error) ?? error,
                style: text.bodySmall?.copyWith(color: colors['status.danger']),
              ),
              ...requestIdLines(_errorId),
            ],
            Wrap(
              alignment: WrapAlignment.end,
              spacing: PircSpacing.stackSm,
              runSpacing: PircSpacing.stackSm,
              children: [
                if (!onWay)
                  TextButton(
                    onPressed: _busy ? null : _discard,
                    child: Text(l10n.firstDiscard),
                  ),
                if (onWay || unknown)
                  OutlinedButton(
                    onPressed: _busy ? null : () => _check(found),
                    child: Text(l10n.checkStatus),
                  ),
                if (sendable)
                  FilledButton(
                    onPressed: _busy ? null : () => _sendAgain(found),
                    child: Text(l10n.sendAgain),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
