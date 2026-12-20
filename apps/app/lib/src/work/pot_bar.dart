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
import '../connection/connection.dart';
import '../connection/data.dart';
import 'timeline.dart';
import 'work_data.dart';

/// Takes the work over: the pot sends no more instructions to it. A second
/// device's `409 taken_over` is success.
Future<void> takeOverWork(
  BuildContext context,
  WidgetRef ref,
  PotWork work,
) async {
  final l10n = AppLocalizations.of(context);
  final api = ref.read(apiProvider);
  if (api == null) return;
  try {
    await PotsApi(api).takeOver(work.id);
  } on TakenOver {
    // Another device took it over first: the result is the same.
  } on PircException catch (error) {
    if (ref.read(connectionProvider.notifier).report(error)) return;
    if (context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(l10n.actionFailed(error.message))));
    }
    return;
  }
  ref.invalidate(potWorksProvider);
}

/// While a pot coordinates the work (E36): a low-contrast compact row with
/// the pot's avatar, who coordinates, what stays possible, and 接管 (Take
/// over). Questions, approvals and errors stay the dominant content. After a
/// take-over, from this device or another: a quiet plain row with a link.
/// The avatar and the coordinating text link back to the pot's conversation
/// while the pot is known; an unknown or deleted pot keeps a clear fallback
/// without a broken layout.
class PotBar extends ConsumerWidget {
  const PotBar({super.key, required this.sessionId});
  final String sessionId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final text = Theme.of(context).textTheme;
    final work = ref.watch(potWorkOfSessionProvider(sessionId));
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
    return Padding(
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
                onPressed: () => takeOverWork(context, ref, work),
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
