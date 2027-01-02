import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../cache/snapshot_reads.dart';
import '../diagnostics/shown_error.dart';
import '../known_text.dart';
import '../connection/data.dart';
import '../conversation_card_layout.dart';
import '../format.dart';
import '../work/composer/model_sheet.dart';
import '../work/questions.dart';
import '../work/work_data.dart';
import '../work/work_list_screen.dart';
import '../work/work_side.dart';
import 'chat_data.dart';
import 'decision_sheet.dart';
import 'effect_sheet.dart';
import 'thread_data.dart';
import 'work_card_state.dart';

/// The card of a system message, by `card.kind`. Each reads its item and
/// shows its current state; a decided one is a single line. [threadPots]
/// are the thread's pots (the loop guard pauses them with the initiator).
class ThreadCardView extends StatelessWidget {
  const ThreadCardView({
    super.key,
    required this.card,
    this.threadPots = const [],
    this.body = '',
    this.animateWork = false,
    this.waiting = false,
  });

  final ThreadCard card;
  final List<String> threadPots;

  /// The conversation shows its saved page: a card that asks for a decision
  /// waits for the Gateway's page and says so.
  final bool waiting;

  /// Passes the list's new-message flag to a work card only.
  final bool animateWork;

  /// The message's text: shown for a card this app does not know.
  final String body;

  @override
  Widget build(BuildContext context) => switch (card) {
    ModelApprovalCard(:final approvalId) => ApprovalCardView(
      id: approvalId,
      waiting: waiting,
    ),
    BudgetRequestCard(:final requestId) => BudgetCardView(
      id: requestId,
      waiting: waiting,
    ),
    final WorkSessionCard work => WorkCardView(
      card: work,
      animate: animateWork,
    ),
    HandoverCard(:final handoverId) => HandoverCardView(
      id: handoverId,
      waiting: waiting,
    ),
    LoopGuardCard(:final rootId) => LoopGuardCardView(
      rootId: rootId,
      threadPots: threadPots,
      waiting: waiting,
    ),
    EffectApprovalCard(:final approvalId) => EffectApprovalCardView(
      id: approvalId,
      waiting: waiting,
    ),
    PotQuestionCard(:final sessionId, :final interaction) => PotQuestionView(
      sessionId: sessionId,
      interaction: interaction,
      waiting: waiting,
    ),
    final NoticeCard notice => ThreadNotice(text: body, notice: notice),
    UnknownCard(:final kind) => ThreadNotice(
      text: body.isNotEmpty
          ? body
          : AppLocalizations.of(context).cardUnknown(kind),
    ),
  };
}

PotSummary? potById(WidgetRef ref, String? id) {
  if (id == null) return null;
  for (final pot in ref.watch(potsProvider).value ?? const <PotSummary>[]) {
    if (pot.id == id) return pot;
  }
  return null;
}

/// `c-btn.small` on top of an E sheet button style: 36 high, 14 px.
ButtonStyle _small(BuildContext context, ButtonStyle style) => style.copyWith(
  minimumSize: const WidgetStatePropertyAll(Size(0, 36)),
  padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 14)),
  textStyle: WidgetStatePropertyAll(
    Theme.of(context).textTheme.labelLarge?.copyWith(
      fontSize: PircType.buttonSmall.size,
      fontWeight: FontWeight.w500,
    ),
  ),
);

/// `c-btn.primary.small`: the accent fill.
ButtonStyle _primary(BuildContext context) {
  final colors = PircColorTokens.of(context);
  return _small(
    context,
    inkButtonStyle(context).copyWith(
      backgroundColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.disabled)
            ? colors['accent.default'].withValues(alpha: 0.5)
            : colors['accent.default'],
      ),
      foregroundColor: WidgetStatePropertyAll(colors['accent.on']),
    ),
  );
}

/// A small button of a card.
class _Button extends StatelessWidget {
  const _Button(this.label, this.kind, this.onPressed);

  final String label;

  /// `primary`, `plain` or `ghost`.
  final String kind;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final child = Text(
      label,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      textAlign: TextAlign.center,
    );
    return switch (kind) {
      'ghost' => OutlinedButton(
        style: _small(context, ghostButtonStyle(context)),
        onPressed: onPressed,
        child: child,
      ),
      'plain' => FilledButton(
        style: _small(context, plainButtonStyle(context)),
        onPressed: onPressed,
        child: child,
      ),
      _ => FilledButton(
        style: _primary(context),
        onPressed: onPressed,
        child: child,
      ),
    };
  }
}

/// A card's buttons: the [secondary] one and the [main] one side by side,
/// then the [extra] one across (its label is long). On a narrow card or at a
/// large text scale they stack so every label stays readable.
class _Actions extends StatelessWidget {
  const _Actions({required this.secondary, required this.main, this.extra});

  final Widget secondary;
  final Widget main;
  final Widget? extra;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final scaled = MediaQuery.textScalerOf(
        context,
      ).scale(PircType.buttonSmall.size);
      final stacked = constraints.maxWidth < 240 || scaled > 18;
      if (stacked) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 8,
          children: [secondary, main, ?extra],
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          Row(
            spacing: 8,
            children: [
              Expanded(child: secondary),
              Expanded(child: main),
            ],
          ),
          ?extra,
        ],
      );
    },
  );
}

/// `c-int`: a decision waiting on the user, in the conversation: the title
/// (17/24, 600), the text (13.5 secondary), a meta line and the buttons.
/// The card stays anchored to the message leading edge and capped on wide
/// windows. When [inlineMeta] and [inlineActionLabel] are given, the action
/// sits at the trailing end of the meta line while both fit; a narrow card or
/// a large text scale wraps the meta above the trailing action instead.
class DecisionCard extends StatelessWidget {
  const DecisionCard({
    super.key,
    required this.title,
    this.body,
    this.meta,
    this.inlineMeta,
    this.inlineActionLabel,
    this.onInlineAction,
    this.actions,
    this.error,
    this.note,
    this.onTap,
  });

  final String title;
  final String? body;
  final String? meta;

  /// Short meta text (such as the cost estimate) that may share a row with
  /// the single trailing action.
  final String? inlineMeta;
  final String? inlineActionLabel;
  final VoidCallback? onInlineAction;
  final Widget? actions;
  final ShownError? error;

  /// Why the actions wait (calm text, not an error).
  final String? note;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final elevation = Theme.of(context).extension<PircElevationTokens>();
    final radius = BorderRadius.circular(PircRadius.lg);
    final metaStyle = TextStyle(
      fontSize: PircType.caption.size,
      height: 18 / PircType.caption.size,
      color: colors['text.muted'],
    );
    return ConversationCardFrame(
      child: DecoratedBox(
        key: const ValueKey('decision-card-surface'),
        decoration: BoxDecoration(
          color: colors['surface.layer'],
          borderRadius: radius,
          boxShadow: elevation?.card,
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: radius,
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 10,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 2,
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          fontSize: PircType.titleCard.size,
                          height: 24 / PircType.titleCard.size,
                          fontWeight: FontWeight.w600,
                          color: colors['text.primary'],
                        ),
                      ),
                      if (body != null && body!.isNotEmpty)
                        Text(
                          body!,
                          style: TextStyle(
                            fontSize: PircType.meta.size,
                            height: 1.55,
                            color: colors['text.secondary'],
                          ),
                        ),
                    ],
                  ),
                  if (inlineMeta != null && inlineActionLabel != null)
                    _InlineMetaAction(
                      meta: inlineMeta!,
                      label: inlineActionLabel!,
                      onPressed: onInlineAction,
                      metaStyle: metaStyle,
                    )
                  else if (inlineMeta != null && inlineMeta!.isNotEmpty)
                    Text(inlineMeta!, style: metaStyle),
                  if (meta != null && meta!.isNotEmpty)
                    Text(meta!, style: metaStyle),
                  ?actions,
                  if (note != null)
                    Text(
                      note!,
                      key: const ValueKey('card-waiting'),
                      textAlign: TextAlign.end,
                      style: metaStyle,
                    ),
                  if (error != null)
                    Text(
                      error!.text,
                      style: TextStyle(
                        fontSize: PircType.caption.size,
                        height: 18 / PircType.caption.size,
                        color: colors['status.danger'],
                      ),
                    ),
                  ...requestIdLines(error?.requestId),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Meta text with one trailing button: side by side while they fit, otherwise
/// the meta wraps above the button, which stays at the bottom trailing edge.
class _InlineMetaAction extends StatelessWidget {
  const _InlineMetaAction({
    required this.meta,
    required this.label,
    required this.onPressed,
    required this.metaStyle,
  });

  final String meta;
  final String label;
  final VoidCallback? onPressed;
  final TextStyle metaStyle;

  @override
  Widget build(BuildContext context) {
    final labelStyle = Theme.of(context).textTheme.labelLarge?.copyWith(
      fontSize: PircType.buttonSmall.size,
      fontWeight: FontWeight.w500,
    );
    final direction = Directionality.of(context);
    final scaler = MediaQuery.textScalerOf(context);
    double measure(String text, TextStyle? style) {
      final painter = TextPainter(
        text: TextSpan(text: text, style: style),
        textDirection: direction,
        textScaler: scaler,
        maxLines: 1,
      )..layout();
      return painter.width;
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final buttonWidth = measure(label, labelStyle) + 29;
        final fits =
            measure(meta, metaStyle) + 12 + buttonWidth <= constraints.maxWidth;
        final button = _Button(label, 'primary', onPressed);
        if (fits) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(child: Text(meta, style: metaStyle)),
              const SizedBox(width: 12),
              button,
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 8,
          children: [
            Text(meta, style: metaStyle),
            Align(alignment: Alignment.centerRight, child: button),
          ],
        );
      },
    );
  }
}

/// `d-act`: a decided card in one line, with a check when it went ahead.
class DecidedLine extends StatelessWidget {
  const DecidedLine({
    super.key,
    required this.text,
    this.ok = true,
    this.onTap,
  });

  final String text;
  final bool ok;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final radius = BorderRadius.circular(PircRadius.md);
    return ConversationCardFrame(
      child: Material(
        key: const ValueKey('decided-line-surface'),
        color: colors['surface.subtle'],
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(
            color: colors['line.default'],
            width: PircSize.strokeBorder,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          borderRadius: radius,
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 40),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Row(
                spacing: 8,
                children: [
                  SizedBox(
                    width: 16,
                    height: 19,
                    child: Center(
                      child: ExcludeSemantics(
                        child: Icon(
                          ok ? LucideIcons.check : LucideIcons.x,
                          size: 14,
                          color: ok
                              ? colors['text.success']
                              : colors['text.muted'],
                        ),
                      ),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      text,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: PircType.meta.size,
                        height: 19 / PircType.meta.size,
                        color: colors['text.secondary'],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A system message without a card (`e-hand`); names of known pots in
/// bold.
class ThreadNotice extends ConsumerWidget {
  const ThreadNotice({
    super.key,
    required this.text,
    this.notice,
    this.readOnly = false,
  });

  /// The message's body, which holds the notice in English.
  final String text;

  /// The notice as a code with values, when the message has one.
  final NoticeCard? notice;

  /// In a pot's point of view.
  final bool readOnly;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final names = [
      for (final pot in ref.watch(potsProvider).value ?? const <PotSummary>[])
        if (pot.name.isNotEmpty) pot.name,
    ]..sort((a, b) => b.length.compareTo(a.length));
    final l10n = AppLocalizations.of(context);
    final shown =
        switch (notice) {
          final notice? => noticeText(
            l10n,
            notice.code,
            notice.values,
            readOnly: readOnly,
            name: ref
                .watch(potsProvider)
                .value
                ?.where((pot) => pot.id == notice.potId)
                .firstOrNull
                ?.name,
          ),
          null => null,
        } ??
        systemNotice(l10n, text, readOnly: readOnly);
    return HandoffLine(parts: noticeParts(shown, names));
  }
}

/// Under a message still waiting for a pot: why it waits, and the way to
/// take it back. With [onPutBack] it is not waiting any more: a stop came
/// before the pot had it.
class ThreadWaiting extends StatefulWidget {
  const ThreadWaiting({
    super.key,
    required this.text,
    this.onTakeBack,
    this.onPutBack,
  });

  final String text;
  final Future<void> Function()? onTakeBack;

  /// Takes it back into the message box.
  final Future<void> Function()? onPutBack;

  @override
  State<ThreadWaiting> createState() => _ThreadWaitingState();
}

class _ThreadWaitingState extends State<ThreadWaiting> {
  bool _busy = false;

  Future<void> _run(Future<void> Function() action) async {
    final failed = AppLocalizations.of(context).threadTakeBackFailed;
    setState(() => _busy = true);
    try {
      await action();
    } on PircException {
      if (mounted) showPircToast(context, failed);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    Widget button(String label, Future<void> Function() action) => TextButton(
      onPressed: _busy ? null : () => _run(action),
      child: Text(label),
    );
    final putBack = widget.onPutBack;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        HandoffLine(parts: [HandoffPart(widget.text)]),
        if (widget.onTakeBack case final takeBack?)
          Wrap(
            alignment: WrapAlignment.center,
            children: [
              if (putBack != null) button(l10n.notSentPutBack, putBack),
              button(
                putBack == null ? l10n.threadTakeBack : l10n.queueRemove,
                takeBack,
              ),
            ],
          ),
      ],
    );
  }
}

/// [text] cut into plain parts and [names] (bold), trimmed at the cuts.
List<HandoffPart> noticeParts(String text, List<String> names) {
  if (names.isEmpty) return [HandoffPart(text)];
  final pattern = RegExp(names.map(RegExp.escape).join('|'));
  final parts = <HandoffPart>[];
  var at = 0;
  for (final match in pattern.allMatches(text)) {
    final before = text.substring(at, match.start).trim();
    if (before.isNotEmpty) parts.add(HandoffPart(before));
    parts.add(HandoffPart.name(match[0]!));
    at = match.end;
  }
  final rest = text.substring(at).trim();
  if (rest.isNotEmpty) parts.add(HandoffPart(rest));
  return parts.isEmpty ? [HandoffPart(text)] : parts;
}

/// While an item loads, or when it fails (a tap reads it again).
class _ItemState extends StatelessWidget {
  const _ItemState({required this.failed, required this.onRetry});

  final bool failed;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => failed
      ? DecidedLine(
          text: AppLocalizations.of(context).cardFailed,
          ok: false,
          onTap: onRetry,
        )
      : const SizedBox(height: 40);
}

/// `model_approval`: opens the approval sheet (E25).
class ApprovalCardView extends ConsumerWidget {
  const ApprovalCardView({super.key, required this.id, this.waiting = false});
  final String id;
  final bool waiting;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final value = ref.watch(approvalProvider(id));
    final approval = value.value;
    if (approval == null) {
      return _ItemState(
        failed: value.hasError,
        onRetry: () => ref.invalidate(approvalProvider(id)),
      );
    }
    final potName = potById(ref, approval.potId)?.name ?? '';
    final models = ref.watch(modelsProvider).value ?? const <ModelInfo>[];
    final model =
        currentModel(models, approval.provider, approval.model)?.name ??
        approval.model;
    void open() => showApprovalSheet(context, id);
    if (approval.state != 'pending') {
      final answer = switch (approval.state) {
        'denied' => l10n.answeredDenied,
        'used' => l10n.answeredUsed,
        'expired' => l10n.approvalExpired,
        _ => l10n.answeredAllowedOnce,
      };
      return DecidedLine(
        key: ValueKey('card-approval-$id'),
        text: [answer, model, approval.workTitle].join(' · '),
        ok: approval.state == 'allowed_once' || approval.state == 'used',
        onTap: open,
      );
    }
    return DecisionCard(
      key: ValueKey('card-approval-$id'),
      title: l10n.approvalSheetTitle(potName, model),
      body: [
        approval.workTitle,
        if (approval.reason.isNotEmpty) approval.reason,
      ].join(' · '),
      meta: approval.contextTrust == 'external' ? l10n.trustExternalNote : null,
      inlineMeta: approval.remainingMicros == null
          ? l10n.approvalEstimateNoLimit(usd(approval.estimateMicros))
          : l10n.approvalEstimate(
              usd(approval.estimateMicros),
              potName,
              usd(approval.remainingMicros!),
            ),
      inlineActionLabel: l10n.cardReview,
      onInlineAction: waiting ? null : open,
      onTap: waiting ? null : open,
      note: waiting ? l10n.savedStateWaiting : null,
    );
  }
}

/// `effect_approval`: the gate asks before one call; Review opens the sheet
/// with the exact action (and the other cards of its causal root).
class EffectApprovalCardView extends ConsumerWidget {
  const EffectApprovalCardView({
    super.key,
    required this.id,
    this.waiting = false,
  });
  final String id;
  final bool waiting;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final value = ref.watch(effectApprovalProvider(id));
    final approval = value.value;
    if (approval == null) {
      return _ItemState(
        failed: value.hasError,
        onRetry: () => ref.invalidate(effectApprovalProvider(id)),
      );
    }
    void open() => showEffectApprovalSheet(context, id);
    final action = '${approval.op} · ${approval.target}';
    if (!approval.pending) {
      final grant = approval.grant;
      final answer = switch (approval.state) {
        'denied' => l10n.answeredDenied,
        'used' => l10n.answeredUsed,
        'expired' => l10n.approvalExpired,
        'allowed_for' when grant != null => l10n.effectAllowedUntil(
          clockTime(context, grant.expiresAt, now: ref.read(clockProvider)()),
        ),
        _ => l10n.answeredAllowedOnce,
      };
      return DecidedLine(
        key: ValueKey('card-effect-$id'),
        text: [answer, action].join(' · '),
        ok: approval.state != 'denied' && approval.state != 'expired',
        onTap: open,
      );
    }
    return DecisionCard(
      key: ValueKey('card-effect-$id'),
      title: l10n.effectSheetTitle(
        potById(ref, approval.potId)?.name ?? approval.potName ?? '',
      ),
      body: [
        action,
        if ((approval.reason ?? '').isNotEmpty) approval.reason!,
      ].join(' · '),
      meta: [
        effectClassWords(l10n, approval.effectClass),
        if (approval.usesBrowserProfile)
          effectBrowserProfileWords(l10n, approval),
        if (approval.userAsked) l10n.effectUserAsked,
        if (approval.external) l10n.trustExternalNote,
      ].join('\n'),
      onTap: waiting ? null : open,
      note: waiting ? l10n.savedStateWaiting : null,
      actions: Align(
        alignment: Alignment.centerRight,
        child: _Button(l10n.cardReview, 'primary', waiting ? null : open),
      ),
    );
  }
}

/// `budget_request`: Approve / Approve another amount / Deny in the card;
/// another amount opens the sheet on its field.
class BudgetCardView extends ConsumerStatefulWidget {
  const BudgetCardView({super.key, required this.id, this.waiting = false});
  final String id;
  final bool waiting;

  @override
  ConsumerState<BudgetCardView> createState() => _BudgetCardViewState();
}

class _BudgetCardViewState extends ConsumerState<BudgetCardView> {
  bool _busy = false;
  ShownError? _error;

  Future<void> _answer(String answer) async {
    final api = ref.read(apiProvider);
    if (api == null || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await answerBudgetRequest(ref, api, widget.id, answer: answer);
    } on PircException catch (error) {
      if (mounted) setState(() => _error = ShownError.of(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final id = widget.id;
    final value = ref.watch(budgetRequestProvider(id));
    final request = value.value;
    if (request == null) {
      return _ItemState(
        failed: value.hasError,
        onRetry: () => ref.invalidate(budgetRequestProvider(id)),
      );
    }
    final pot = potById(ref, request.potId);
    final money = request.unit == 'money';
    String asked(int? micros, int? tokens) => money
        ? l10n.budgetMoreMoney(usd(micros ?? 0))
        : l10n.budgetMoreTokens(grouped(context, tokens ?? 0));
    if (!request.pending) {
      return DecidedLine(
        key: ValueKey('card-budget-$id'),
        text: switch (request.state) {
          // With nothing to raise there was only Dismiss to press.
          'denied' =>
            '${limitOff(pot?.budgetLeft, money) ? l10n.answeredDismissed : l10n.answeredDenied} · ${asked(request.amountMicros, request.tokens)}',
          'approved_amount' => l10n.answeredApprovedAmount(
            asked(request.approvedAmountMicros, request.approvedTokens),
          ),
          _ =>
            '${l10n.answeredApproved} · ${asked(request.amountMicros, request.tokens)}',
        },
        ok: request.state != 'denied',
        onTap: () => showBudgetRequestSheet(context, id),
      );
    }
    final left = pot?.budgetLeft;
    // With the limit it asks for off an approval has nothing to raise: the
    // request can only be dismissed (denied).
    final off = limitOff(left, money);
    final leftText = money
        ? (left?.moneyMicros == null
              ? null
              : l10n.budgetLeftMoney(usd(left!.moneyMicros!)))
        : (left?.tokens == null
              ? null
              : l10n.budgetLeftTokens(grouped(context, left!.tokens!)));
    final busy = _busy || widget.waiting;
    return DecisionCard(
      key: ValueKey('card-budget-$id'),
      title: l10n.budgetSheetTitle(pot?.name ?? ''),
      body: [
        asked(request.amountMicros, request.tokens),
        if (request.reason.isNotEmpty) request.reason,
      ].join(' · '),
      meta: [
        if (off) limitOffNote(l10n, left!, pot?.name ?? '') else ?leftText,
        if (request.contextTrust == 'external') l10n.trustExternalNote,
      ].join('\n'),
      error: _error,
      note: widget.waiting ? l10n.savedStateWaiting : null,
      actions: off
          ? _Button(
              l10n.budgetDismiss,
              'ghost',
              busy ? null : () => _answer('deny'),
            )
          : _Actions(
              secondary: _Button(
                l10n.deny,
                'ghost',
                busy ? null : () => _answer('deny'),
              ),
              main: _Button(
                l10n.approve,
                'primary',
                busy ? null : () => _answer('approve'),
              ),
              extra: _Button(
                l10n.approveOtherAmount,
                'plain',
                busy
                    ? null
                    : () => showBudgetRequestSheet(
                        context,
                        id,
                        otherAmount: true,
                      ),
              ),
            ),
    );
  }
}

/// Whether the limit a budget request asks to raise ([money]: per month, else
/// tokens per day) is off.
bool limitOff(BudgetLeft? left, bool money) =>
    left != null && (money ? left.moneyMicros : left.tokens) == null;

/// Why there is nothing to approve, for a request whose [limitOff] is true.
String limitOffNote(AppLocalizations l10n, BudgetLeft left, String pot) =>
    left.noLimits
    ? l10n.potNoLimitsApproveNote(pot)
    : l10n.potLimitOffApproveNote(pot);

/// `work`: the work's title and state; opens its conversation (M6).
///
/// The card reads the work (`GET /api/pot-works/{id}`), the session list's
/// live run status, and — only when the run is no longer live and the card is
/// visible — the read-only run facts from the session snapshot. It never
/// opens a live session, marks anything read or sends a work command. A
/// normal run ending is a neutral completion, not proof that its task or
/// tests succeeded.
class WorkCardView extends ConsumerWidget {
  const WorkCardView({super.key, required this.card, this.animate = false});

  final WorkSessionCard card;

  /// True only for a work card message that just arrived in this list; the
  /// card then unfolds once. History, backfill and recycled rows stay static.
  final bool animate;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final workValue = ref.watch(potWorkProvider(card.workId));
    final sessionsValue = ref.watch(sessionsProvider);
    final work = workValue.value;
    Session? session;
    for (final s in sessionsValue.value ?? const <Session>[]) {
      if (s.id == card.sessionId) {
        session = s;
        break;
      }
    }
    void open() {
      final known = session;
      if (known != null) {
        openWorkSession(context, ref, known);
      } else {
        context.go(workLocation(card.sessionId));
      }
    }

    final sessionsResolved = sessionsValue.hasValue || sessionsValue.hasError;
    if (work == null &&
        workValue.hasError &&
        session == null &&
        sessionsResolved) {
      return DecidedLine(
        key: ValueKey('card-work-${card.workId}'),
        text: l10n.cardWorkMissing,
        ok: false,
        onTap: () => ref.invalidate(potWorkProvider(card.workId)),
      );
    }

    final liveStatus = session?.runStatus;
    final needsRun =
        sessionsValue.hasValue &&
        session != null &&
        (liveStatus == null || liveStatus.isEmpty);
    final AsyncValue<WorkRunFacts>? runValue = needsRun
        ? ref.watch(workRunFactsProvider(card.sessionId))
        : null;
    final runLookup = WorkRunLookup.of(runValue, needed: needsRun);
    final run = runLookup.facts;
    final waitingForRun = runLookup.loading;
    final loading =
        (workValue.isLoading && work == null) ||
        (sessionsValue.isLoading && !sessionsResolved);
    final runChecksSupported = ref.watch(
      knownCapabilitiesProvider.select(
        (capabilities) => capabilities?.supportsRunChecks ?? false,
      ),
    );
    final state = resolveWorkCardState(
      liveStatus: liveStatus,
      run: run,
      waitingForRun: waitingForRun,
      loading: loading,
      runChecksSupported: runChecksSupported,
    );

    final display = resolveWorkCardDisplay(state, l10n);
    final roundIdentity = display.roundIdentity;
    final identity = roundIdentity == null
        ? card.workId
        : '${card.workId}|$roundIdentity';
    final danger = colors['status.danger'];
    final secondary = colors['text.secondary'];
    final statusColor = display.statusColor == null
        ? null
        : colors[display.statusColor!];
    final detailColor = switch (display.detailTone) {
      WorkCardDetailTone.danger => danger,
      WorkCardDetailTone.primary => colors['text.primary'],
      WorkCardDetailTone.secondary => secondary,
    };

    final coordinator = work == null
        ? null
        : work.state == 'taken_over'
        ? l10n.cardWorkTakenOver
        : l10n.cardWorkCoordinatedBy(potById(ref, work.potId)?.name ?? '');
    final lead = [?coordinator, ?session?.nodeId].join(' · ');
    final canQuery = state.canQuery && !loading;
    void query() {
      if (!canQuery) return;
      ref.invalidate(potWorkProvider(card.workId));
      ref.invalidate(sessionsProvider);
      if (needsRun) ref.invalidate(workRunFactsProvider(card.sessionId));
    }

    return WorkCard(
      key: ValueKey('card-work-${card.workId}'),
      identity: identity,
      title:
          work?.title ??
          (session == null ? '' : sessionTitle(l10n, session.name)),
      meta: lead,
      status: display.resultStatus,
      statusLabel: display.statusLabel,
      statusColor: statusColor,
      detail: display.detail,
      detailColor: detailColor,
      onTap: open,
      actionLabel: canQuery ? l10n.cardWorkCheckAgain : null,
      onAction: canQuery ? query : null,
      actionBusy: canQuery && (runValue?.isLoading ?? false),
      animateIn: animate,
    );
  }
}

/// `handover`: a pot's proposal; opens the handover (E14, step 8).
class HandoverCardView extends ConsumerWidget {
  const HandoverCardView({super.key, required this.id, this.waiting = false});
  final String id;
  final bool waiting;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final value = ref.watch(handoverProvider(id));
    final handover = value.value;
    if (handover == null) {
      return _ItemState(
        failed: value.hasError,
        onRetry: () => ref.invalidate(handoverProvider(id)),
      );
    }
    void open() => context.go(chatLocation(handoverKey(id)));
    if (handover.state != 'proposed') {
      final applied = handover.state == 'applied';
      return DecidedLine(
        key: ValueKey('card-handover-$id'),
        text: applied ? l10n.cardHandoverApplied : l10n.cardHandoverRejected,
        ok: applied,
        onTap: open,
      );
    }
    final to = switch (handover.to.kind) {
      'user' => l10n.chatAuthorYou,
      _ => potById(ref, handover.to.potId)?.name ?? handover.toName ?? '',
    };
    return DecisionCard(
      key: ValueKey('card-handover-$id'),
      title: l10n.cardHandoverTitle(
        potById(ref, handover.fromPotId)?.name ?? '',
      ),
      body: handover.reason,
      meta: [
        [
          l10n.cardHandoverTo(to),
          ...[for (final entry in handover.items) entry.item.label],
        ].join(' · '),
        if (handover.contextTrust == 'external') l10n.trustExternalNote,
      ].join('\n'),
      onTap: waiting ? null : open,
      note: waiting ? l10n.savedStateWaiting : null,
      actions: Align(
        alignment: Alignment.centerRight,
        child: _Button(l10n.cardReview, 'primary', waiting ? null : open),
      ),
    );
  }
}

/// `loop_guard`: the loop guard suspended a chain. Resume or stop the
/// causal root, or pause the pots involved: the root's initiator and the
/// thread's pots (the API names no others).
class LoopGuardCardView extends ConsumerStatefulWidget {
  const LoopGuardCardView({
    super.key,
    required this.rootId,
    this.threadPots = const [],
    this.waiting = false,
  });

  final String rootId;
  final List<String> threadPots;
  final bool waiting;

  @override
  ConsumerState<LoopGuardCardView> createState() => _LoopGuardCardViewState();
}

class _LoopGuardCardViewState extends ConsumerState<LoopGuardCardView> {
  bool _busy = false;
  ShownError? _error;

  Future<void> _run(Future<void> Function(ApiClient api) action) async {
    final api = ref.read(apiProvider);
    if (api == null || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action(api);
    } on PircException catch (error) {
      if (mounted) setState(() => _error = ShownError.of(error));
    } finally {
      if (mounted) {
        ref.invalidate(causalRootProvider(widget.rootId));
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _stop() async {
    final l10n = AppLocalizations.of(context);
    final stop = await showPircConfirmSheet(
      context,
      title: l10n.cardLoopStop,
      message: l10n.cardLoopStopConfirm,
      cancelLabel: l10n.cancel,
      confirmLabel: l10n.cardLoopStop,
      confirmKey: const ValueKey('confirm-stop-chain'),
      danger: true,
    );
    if (!stop) return;
    await _run((api) async => DecisionsApi(api).stopCausalRoot(widget.rootId));
  }

  Future<void> _pause(List<String> pots) => _run((api) async {
    final client = PotsApi(api);
    try {
      for (final id in pots) {
        // The summary has no revision: read the pot for it.
        final pot = await client.read(id);
        await client.pause(id, revision: pot.revision);
      }
    } finally {
      if (mounted) ref.invalidate(potsProvider);
    }
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final id = widget.rootId;
    final value = ref.watch(causalRootProvider(id));
    final root = value.value;
    if (root == null) {
      return _ItemState(
        failed: value.hasError,
        onRetry: () => ref.invalidate(causalRootProvider(id)),
      );
    }
    if (!root.suspended) {
      final stopped = root.state == 'stopped';
      return DecidedLine(
        key: ValueKey('card-loop-$id'),
        text: stopped ? l10n.cardLoopStopped : l10n.cardLoopResumed,
        ok: !stopped,
      );
    }
    final involved = <String>{
      if (root.initiatorPot.isNotEmpty) root.initiatorPot,
      ...widget.threadPots,
    };
    final active = [
      for (final potId in involved)
        if (potById(ref, potId)?.state == 'active') potId,
    ];
    final allPaused = involved.isNotEmpty && active.isEmpty;
    final busy = _busy || widget.waiting;
    return DecisionCard(
      key: ValueKey('card-loop-$id'),
      title: l10n.cardLoopTitle,
      body: l10n.cardLoopBody(
        potById(ref, root.initiatorPot)?.name ?? '',
        root.wakesSinceProgress,
        root.messagesSinceProgress,
      ),
      meta: [
        if (root.lastProgressAt > 0)
          l10n.cardLoopLastProgress(
            clockTime(
              context,
              root.lastProgressAt,
              now: ref.read(clockProvider)(),
            ),
          ),
        if (allPaused) l10n.cardLoopPotsPaused,
      ].join(' · '),
      error: _error,
      note: widget.waiting ? l10n.savedStateWaiting : null,
      actions: _Actions(
        secondary: _Button(l10n.cardLoopStop, 'ghost', busy ? null : _stop),
        main: _Button(
          l10n.cardLoopResume,
          'primary',
          busy
              ? null
              : () =>
                    _run((api) async => DecisionsApi(api).resumeCausalRoot(id)),
        ),
        extra: active.isEmpty
            ? null
            : _Button(
                l10n.cardLoopPause,
                'plain',
                busy ? null : () => _pause(active),
              ),
      ),
    );
  }
}
