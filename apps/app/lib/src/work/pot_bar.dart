import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../chat/chat_data.dart';
import '../chat/chat_list_screen.dart';
import '../chat/effect_sheet.dart';
import '../chat/thread_cards.dart';
import '../cache/snapshot_reads.dart';
import '../connection/connection.dart';
import '../connection/data.dart';
import '../diagnostics/shown_error.dart';
import 'timeline.dart';
import 'work_data.dart';

/// Why a take-over did not finish.
@immutable
class PotTakeOverFailure {
  const PotTakeOverFailure({
    required this.message,
    required this.unknown,
    this.requestId,
  });
  final String message;
  final String? requestId;
  final bool unknown;
}

/// Takes the work over: the pot sends no more instructions to it. A second
/// device's `409 taken_over` is success. Returns a failure for the bar to
/// show in place; null when it succeeded or fatal routing took over.
Future<PotTakeOverFailure?> takeOverWork(
  BuildContext context,
  WidgetRef ref,
  PotWork work,
) async {
  final l10n = AppLocalizations.of(context);
  final api = ref.read(apiProvider);
  if (api == null) return null;
  PotTakeOverFailure? failure;
  try {
    await PotsApi(api).takeOver(work.id);
  } on TakenOver {
    // Another device took it over first: the result is the same.
  } on PircException catch (error) {
    if (!context.mounted) return null;
    final routed = ref.read(connectionProvider.notifier).report(error);
    if (!context.mounted) return null;
    if (routed) {
      ref.invalidate(potWorksProvider);
      return null;
    }
    final unknown = error is TransportException;
    failure = PotTakeOverFailure(
      message: unknown
          ? l10n.takeOverUnknown
          : l10n.actionFailed(error.message),
      unknown: unknown,
      requestId: shownRequestId(error),
    );
  }
  if (context.mounted) ref.invalidate(potWorksProvider);
  return failure;
}

/// While a pot coordinates the work (E36): a low-contrast compact row with
/// the pot's avatar, who coordinates, what stays possible, and 接管 (Take
/// over). Questions, approvals and errors stay the dominant content. After a
/// take-over, from this device or another: a quiet plain row with a link.
/// The avatar and the coordinating text link back to the pot's conversation
/// while the pot is known; an unknown or deleted pot keeps a clear fallback
/// without a broken layout.
class PotBar extends ConsumerStatefulWidget {
  const PotBar({super.key, required this.sessionId});
  final String sessionId;

  @override
  ConsumerState<PotBar> createState() => _PotBarState();
}

class _PotBarState extends ConsumerState<PotBar> {
  PotTakeOverFailure? _failure;
  PotWork? _lastWork;
  bool _takingOver = false;
  bool _checking = false;

  Future<void> _takeOver(PotWork work) async {
    if (!mounted || _takingOver || _checking || (_failure?.unknown ?? false)) {
      return;
    }
    setState(() {
      _takingOver = true;
      _failure = null;
    });
    final failure = await takeOverWork(context, ref, work);
    if (!mounted) return;
    setState(() {
      _takingOver = false;
      if (failure != null) _failure = failure;
    });
  }

  /// Only reads the work's current state; never takes it over again. The
  /// unknown take-over and its notice stay until the read succeeds.
  Future<void> _checkStatus() async {
    if (!mounted || _checking || _takingOver) return;
    setState(() => _checking = true);
    ref.invalidate(potWorksProvider);
    try {
      await ref.read(potWorksProvider.future);
      if (!mounted) return;
      final stale = ref.read(snapshotStaleProvider(SnapshotKeys.potWorks));
      setState(() {
        _checking = false;
        if (!stale) _failure = null;
      });
    } on Object {
      if (mounted) setState(() => _checking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final text = Theme.of(context).textTheme;
    final works = ref.watch(potWorksProvider);
    final current = ref.watch(potWorkOfSessionProvider(widget.sessionId));
    if (current != null) _lastWork = current;
    final work =
        current ?? ((works.isLoading || works.hasError) ? _lastWork : null);
    if (work == null) return const SizedBox.shrink();
    final pot = potById(ref, work.potId);
    final name = pot?.name.isNotEmpty == true ? pot!.name : l10n.potUnknownName;
    final VoidCallback? openPot = pot == null
        ? null
        : () => context.go(chatLocation(potChatKey(pot.id)));
    Widget link(Widget child) => openPot == null
        ? child
        : Semantics(
            link: true,
            onTapHint: l10n.potBarOpen(name),
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(
                onTap: openPot,
                borderRadius: BorderRadius.circular(PircRadius.md),
                child: child,
              ),
            ),
          );
    if (!work.open) {
      return Padding(
        key: const Key('pot-bar-taken-over'),
        padding: const EdgeInsets.fromLTRB(
          PircSpacing.gutterPhone,
          PircSpacing.stackSm,
          PircSpacing.gutterPhone,
          0,
        ),
        child: link(
          Text(
            l10n.takenOver(name),
            textAlign: TextAlign.center,
            style: text.bodySmall,
          ),
        ),
      );
    }
    // With large text the sentence would fill a small phone and hide what
    // waits below; it then folds to one line. A screen reader still hears it
    // all, and the composer says what stays possible.
    final folded = MediaQuery.textScalerOf(context).scale(100) >= 150;
    final bar = Padding(
      padding: const EdgeInsets.fromLTRB(
        PircSpacing.stackMd,
        PircSpacing.stackSm,
        PircSpacing.stackMd,
        0,
      ),
      child: Container(
        key: const Key('pot-bar'),
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: colors['surface.subtle'],
          borderRadius: BorderRadius.circular(PircRadius.md),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: link(
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    PircSpacing.stackSm,
                    PircSpacing.stackXs,
                    PircSpacing.stackXs,
                    PircSpacing.stackXs,
                  ),
                  child: Row(
                    children: [
                      if (pot != null) ...[
                        KeyedSubtree(
                          key: const Key('pot-bar-avatar'),
                          child: PotAvatar(
                            pot: pot,
                            size: AvatarSize.sm,
                            ring: colors['surface.subtle'],
                          ),
                        ),
                        const SizedBox(width: PircSpacing.stackSm),
                      ],
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          child: Text(
                            l10n.potCoordinates(name),
                            maxLines: folded ? 1 : null,
                            overflow: folded ? TextOverflow.ellipsis : null,
                            style: text.bodySmall?.copyWith(
                              color: colors['text.secondary'],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(width: PircSpacing.stackXs),
            Padding(
              padding: const EdgeInsets.only(right: PircSpacing.stackXs),
              child: TextButton(
                key: const Key('pot-bar-take-over'),
                style: TextButton.styleFrom(
                  foregroundColor: colors['accent.default'],
                  minimumSize: const Size(0, PircSize.touchTargetMin),
                  padding: const EdgeInsets.symmetric(
                    horizontal: PircSpacing.stackSm,
                  ),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed:
                    _takingOver || _checking || (_failure?.unknown ?? false)
                    ? null
                    : () => _takeOver(work),
                child: Text(
                  l10n.takeOver,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ],
        ),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        bar,
        if (_failure != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              PircSpacing.gutterPhone,
              PircSpacing.stackSm,
              PircSpacing.gutterPhone,
              0,
            ),
            child: PircInlineNotice(
              key: const ValueKey('pot-bar-error'),
              tone: _failure!.unknown
                  ? PircInlineNoticeTone.warning
                  : PircInlineNoticeTone.danger,
              text: _failure!.message,
              reference: requestReference(context, _failure!.requestId),
              actionLabel: _failure!.unknown ? l10n.checkStatus : l10n.retry,
              actionKey: const ValueKey('pot-bar-error-action'),
              onAction: _takingOver || _checking
                  ? null
                  : _failure!.unknown
                  ? _checkStatus
                  : () => _takeOver(work),
            ),
          ),
      ],
    );
  }
}

/// A `pot-instruction` message: "From `pot`" above, "Not sent by you" under.
/// The name comes from the message `details`, never from its text.
Widget? potInstructionEntry(BuildContext context, Message message) {
  final pot = message.pot;
  if (message.systemKind != 'pot-instruction' || pot == null) return null;
  final l10n = AppLocalizations.of(context);
  final colors = PircColorTokens.of(context);
  return UserMessage(
    message: message,
    tag: Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        decoration: BoxDecoration(
          color: colors['action.primary'],
          borderRadius: BorderRadius.circular(PircRadius.pill),
        ),
        child: Text(
          l10n.fromPot(pot.potName),
          style: Theme.of(
            context,
          ).textTheme.labelLarge?.copyWith(color: colors['action.onPrimary']),
        ),
      ),
    ),
    source: l10n.notSentByYou,
  );
}

/// A `pot-approval` message: pirc tells this work session how the user
/// answered one of its calls. A system card, never user or pot text; it
/// opens the approval. Its facts come from the message `details`.
Widget? potApprovalEntry(BuildContext context, Message message) {
  final notice = message.potApproval;
  if (message.systemKind != 'pot-approval' || notice == null) return null;
  final l10n = AppLocalizations.of(context);
  final allowed =
      notice.state == 'allowed_once' || notice.state == 'allowed_for';
  final text = switch (notice.state) {
    'allowed_once' || 'allowed_for' => l10n.workApprovalAllowed,
    'denied' => l10n.workApprovalDenied,
    _ => l10n.workApprovalAnswered,
  };
  return Padding(
    key: ValueKey('pot-approval-${notice.effectApprovalId}'),
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
    child: DecidedLine(
      text: '${l10n.workApprovalTag} · $text',
      ok: allowed,
      onTap: () => showEffectApprovalSheet(context, notice.effectApprovalId),
    ),
  );
}
