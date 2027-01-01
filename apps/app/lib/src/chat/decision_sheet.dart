import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../connection/data.dart';
import '../connection/hints.dart';
import '../diagnostics/shown_error.dart';
import '../format.dart';
import '../work/composer/model_sheet.dart';
import '../work/work_data.dart';
import 'chat_list_screen.dart';
import 'pot_form.dart' show providerLabel;
import 'thread_cards.dart' show limitOff, limitOffNote;

/// One model approval, read again on `approvals_changed` (a second device
/// may answer it while the sheet is open).
final approvalProvider = FutureProvider.autoDispose
    .family<ModelApproval, String>((ref, id) {
      watchHint(ref, 'approvals_changed');
      return DecisionsApi(requireApi(ref)).approval(id);
    });

/// One budget request, read again on `budget_requests_changed`.
final budgetRequestProvider = FutureProvider.autoDispose
    .family<BudgetRequest, String>((ref, id) {
      watchHint(ref, 'budget_requests_changed');
      return DecisionsApi(requireApi(ref)).budgetRequest(id);
    });

/// The model approval sheet (E25–E26).
Future<void> showApprovalSheet(BuildContext context, String approvalId) =>
    showDecisionSheet(context, _ApprovalSheet(id: approvalId));

/// The budget request sheet: the same layout with Approve / Approve
/// another amount / Deny. [otherAmount] opens it on the amount field (the
/// card's "Approve another amount").
Future<void> showBudgetRequestSheet(
  BuildContext context,
  String requestId, {
  bool otherAmount = false,
}) => showDecisionSheet(
  context,
  _BudgetSheet(id: requestId, otherAmount: otherAmount),
);

/// Sends [answer] (`approve`, `approve_amount` with [amount] in the
/// request's unit, or `deny`) for budget request [id], then reads the
/// request again. Returns false when it was already answered (409, on
/// another device): the request read again shows that answer. Other
/// failures throw. The sheet and the conversation's card both use it.
Future<bool> answerBudgetRequest(
  WidgetRef ref,
  ApiClient api,
  String id, {
  required String answer,
  int? amount,
}) async {
  try {
    await DecisionsApi(
      api,
    ).answerBudgetRequest(id, answer: answer, amount: amount);
    return true;
  } on ApiError catch (error) {
    if (error.status != 409) rethrow;
    return false;
  } finally {
    ref.invalidate(budgetRequestProvider(id));
  }
}

extension on String {
  String? get nullIfEmpty => isEmpty ? null : this;
}

/// A decision sheet: above the tabs, scrolled when it is taller than the
/// screen.
Future<void> showDecisionSheet(BuildContext context, Widget sheet) {
  final navigator = Navigator.of(context, rootNavigator: true);
  // Open from the root navigator's overlay rather than from the tab content:
  // each tab branch wraps its content in its own transparent-scaffold Theme,
  // and a sheet opened from below it would capture that snapshot instead of
  // following the app theme while it is open.
  return showPircSheet<void>(
    navigator.overlay?.context ?? context,
    // Above the tabs, so a change of location under it keeps it open.
    useRootNavigator: true,
    showCloseButton: false,
    // A decision sheet can carry facts, a long instruction and several
    // actions. Use the full usable height above the bottom inset so it fits
    // instead of clipping the last action at the shared 86% sheet cap; it
    // still scrolls when its content is taller than the screen.
    maxHeightRatio: 1,
    builder: (_) => sheet,
  );
}

PotSummary? _pot(WidgetRef ref, String id) {
  for (final pot in ref.watch(potsProvider).value ?? const <PotSummary>[]) {
    if (pot.id == id) return pot;
  }
  return null;
}

class _ApprovalSheet extends ConsumerStatefulWidget {
  const _ApprovalSheet({required this.id});
  final String id;

  @override
  ConsumerState<_ApprovalSheet> createState() => _ApprovalSheetState();
}

class _ApprovalSheetState extends ConsumerState<_ApprovalSheet> {
  final _reason = TextEditingController();
  bool _withReason = false;
  bool _busy = false;
  String? _reviewedDigest;
  ShownError? _error;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  Future<void> _answer(
    String answer, {
    String? reason,
    String? instructionDigest,
  }) async {
    final api = ref.read(apiProvider);
    if (api == null || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await DecisionsApi(api).answerApproval(
        widget.id,
        answer: answer,
        reason: reason,
        instructionDigest: instructionDigest,
      );
      ref.invalidate(pendingApprovalsProvider);
      ref.invalidate(approvalProvider(widget.id));
      if (mounted) {
        PircHaptics.light(context);
        Navigator.pop(context);
      }
    } on ApiError catch (error) {
      if (!mounted) return;
      if (error.status == 409) {
        // Answered elsewhere or expired: read the latest state.
        ref.invalidate(approvalProvider(widget.id));
        ref.invalidate(pendingApprovalsProvider);
        setState(() => _busy = false);
      } else {
        setState(() {
          _busy = false;
          _error = ShownError.of(error);
        });
      }
      PircHaptics.light(context);
    } on PircException catch (error) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = ShownError.of(error);
        });
        PircHaptics.light(context);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final value = ref.watch(approvalProvider(widget.id));
    final approval = value.value;
    if (approval == null) {
      return SheetStatus(
        failed: value.hasError,
        error: value.error,
        onRetry: () => ref.invalidate(approvalProvider(widget.id)),
      );
    }
    final pot = _pot(ref, approval.potId);
    final potName = pot?.name ?? '';
    final models = ref.watch(modelsProvider).value ?? const <ModelInfo>[];
    final modelName =
        currentModel(models, approval.provider, approval.model)?.name ??
        approval.model;
    final workspace = _workspaceLine(ref, approval.workspaceId);
    final pending = approval.state == 'pending';
    final expired = approval.state == 'expired';
    final instruction = approval.instruction;
    final digest = approval.instructionDigest;
    final canReview =
        instruction != null &&
        instruction.isNotEmpty &&
        digest != null &&
        digest.isNotEmpty;
    final longInstruction =
        instruction != null &&
        (instruction.length > 180 || instruction.split('\n').length > 3);
    final needsExpansion = longInstruction && _reviewedDigest != digest;
    return DecisionSheetBody(
      pot: pot,
      title: l10n.approvalSheetTitle(potName, modelName),
      rows: [
        SheetFact(
          l10n.approvalRowWork,
          approval.workTitle,
          sub: [
            ?workspace,
            if (pending || expired || approval.state == 'denied')
              l10n.approvalNotStarted,
          ].join(' · '),
        ),
        SheetFact(
          l10n.approvalRowModel,
          [
            if (approval.provider != null)
              providerLabel(l10n, approval.provider!),
            modelName,
            if (approval.thinking != null)
              thinkingLabel(l10n, approval.thinking),
          ].join(' · '),
        ),
        if (approval.reason.isNotEmpty)
          SheetFact(l10n.approvalRowWhy, approval.reason),
        SheetFact(
          l10n.approvalRowBudget,
          approval.remainingMicros == null
              ? l10n.approvalEstimateNoLimit(usd(approval.estimateMicros))
              : l10n.approvalEstimate(
                  usd(approval.estimateMicros),
                  potName,
                  usd(approval.remainingMicros!),
                ),
        ),
      ],
      extra: instruction == null
          ? null
          : longInstruction
          ? PircExpansionTile(
              key: ValueKey(digest),
              title: Text(l10n.approvalRowInstruction),
              onExpansionChanged: (expanded) {
                if (expanded) setState(() => _reviewedDigest = digest);
              },
              childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
              children: [PircSelectableText(instruction)],
            )
          : Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 4,
                children: [
                  Text(
                    l10n.approvalRowInstruction,
                    style: Theme.of(context).textTheme.labelMedium,
                  ),
                  Text(instruction),
                ],
              ),
            ),
      note: [
        if (approval.contextTrust == 'external') l10n.trustExternalNote,
        if (pending)
          !canReview
              ? l10n.approvalInstructionUnavailable
              : needsExpansion
              ? l10n.approvalExpandInstruction
              : l10n.approvalNote(modelName, potName),
      ].join('\n\n').nullIfEmpty,
      error: _error,
      actions: !pending
          ? SheetAnswered(
              showAnswered: !expired,
              text: switch (approval.state) {
                'denied' when (approval.denyReason ?? '').isNotEmpty =>
                  l10n.answeredDeniedWithReason(approval.denyReason!),
                'denied' => l10n.answeredDenied,
                'used' => l10n.answeredUsed,
                'expired' => l10n.approvalExpired,
                _ => l10n.answeredAllowedOnce,
              },
            )
          : _withReason
          ? SheetField(
              field: TextField(
                contextMenuBuilder: pircTextMenu,
                key: const ValueKey('deny-reason'),
                controller: _reason,
                autofocus: true,
                minLines: 2,
                maxLines: 5,
                maxLength: 2000,
                inputFormatters: [LengthLimitingTextInputFormatter(2000)],
                decoration: sheetFieldDecoration(
                  context,
                  l10n.denyReasonHint(potName),
                ),
                onChanged: (_) => setState(() {}),
              ),
              back: l10n.back,
              onBack: _busy ? null : () => setState(() => _withReason = false),
              confirm: l10n.denyAndSend,
              onConfirm: _busy || _reason.text.trim().isEmpty
                  ? null
                  : () => _answer('deny', reason: _reason.text.trim()),
            )
          : SheetChoices(
              first: l10n.deny,
              onFirst: _busy ? null : () => _answer('deny'),
              second: l10n.denyWithReason,
              onSecond: _busy ? null : () => setState(() => _withReason = true),
              main: l10n.allowOnce,
              onMain: _busy || !canReview || needsExpansion
                  ? null
                  : () => _answer('allow_once', instructionDigest: digest),
            ),
    );
  }
}

class _BudgetSheet extends ConsumerStatefulWidget {
  const _BudgetSheet({required this.id, this.otherAmount = false});
  final String id;
  final bool otherAmount;

  @override
  ConsumerState<_BudgetSheet> createState() => _BudgetSheetState();
}

class _BudgetSheetState extends ConsumerState<_BudgetSheet> {
  final _amount = TextEditingController();
  late bool _other = widget.otherAmount;
  bool _busy = false;
  ShownError? _error;

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  /// The typed amount in the request's unit (micro-dollars or tokens).
  int? _typed(BudgetRequest request) {
    final text = _amount.text.trim().replaceAll(',', '');
    if (request.unit == 'money') {
      final dollars = double.tryParse(text);
      if (dollars == null || dollars <= 0) return null;
      return (dollars * 1000000).round();
    }
    final tokens = int.tryParse(text);
    return tokens == null || tokens <= 0 ? null : tokens;
  }

  Future<void> _answer(String answer, {int? amount}) async {
    final api = ref.read(apiProvider);
    if (api == null || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final sent = await answerBudgetRequest(
        ref,
        api,
        widget.id,
        answer: answer,
        amount: amount,
      );
      if (!mounted) return;
      PircHaptics.light(context);
      if (sent) {
        Navigator.pop(context);
      } else {
        setState(() => _busy = false);
      }
    } on PircException catch (error) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = ShownError.of(error);
        });
        PircHaptics.light(context);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final value = ref.watch(budgetRequestProvider(widget.id));
    final request = value.value;
    if (request == null) {
      return SheetStatus(
        failed: value.hasError,
        error: value.error,
        onRetry: () => ref.invalidate(budgetRequestProvider(widget.id)),
      );
    }
    final pot = _pot(ref, request.potId);
    final potName = pot?.name ?? '';
    final money = request.unit == 'money';
    String asked(int? micros, int? tokens) => money
        ? l10n.budgetMoreMoney(usd(micros ?? 0))
        : l10n.budgetMoreTokens(grouped(context, tokens ?? 0));
    final left = pot?.budgetLeft;
    // With the limit it asks for off an approval has nothing to raise.
    final off = limitOff(left, money);
    final leftText = (left?.noLimits ?? false)
        ? l10n.potNoBudget
        : money
        ? (left?.moneyMicros == null
              ? null
              : l10n.budgetLeftMoney(usd(left!.moneyMicros!)))
        : (left?.tokens == null
              ? null
              : l10n.budgetLeftTokens(grouped(context, left!.tokens!)));
    final typed = _typed(request);
    return DecisionSheetBody(
      pot: pot,
      title: l10n.budgetSheetTitle(potName),
      // "Asks for" fills the narrower default.
      labelWidth: 72,
      rows: [
        SheetFact(
          l10n.budgetRowAsk,
          asked(request.amountMicros, request.tokens),
        ),
        if (request.reason.isNotEmpty)
          SheetFact(l10n.approvalRowWhy, request.reason),
        if (leftText != null) SheetFact(l10n.approvalRowBudget, leftText),
      ],
      note: [
        if (request.contextTrust == 'external') l10n.trustExternalNote,
        if (request.pending)
          off ? limitOffNote(l10n, left!, potName) : l10n.budgetNote(potName),
      ].join('\n\n').nullIfEmpty,
      error: _error,
      actions: !request.pending
          ? SheetAnswered(
              text: switch (request.state) {
                'denied' when off => l10n.answeredDismissed,
                'denied' => l10n.answeredDenied,
                'approved_amount' => l10n.answeredApprovedAmount(
                  asked(request.approvedAmountMicros, request.approvedTokens),
                ),
                _ => l10n.answeredApproved,
              },
            )
          : off
          ? OutlinedButton(
              style: ghostButtonStyle(context),
              onPressed: _busy ? null : () => _answer('deny'),
              child: Text(l10n.budgetDismiss),
            )
          : _other
          ? SheetField(
              field: TextField(
                contextMenuBuilder: pircTextMenu,
                key: const ValueKey('budget-amount'),
                controller: _amount,
                autofocus: true,
                keyboardType: TextInputType.numberWithOptions(decimal: money),
                decoration: sheetFieldDecoration(
                  context,
                  money
                      ? l10n.budgetAmountMoneyHint
                      : l10n.budgetAmountTokensHint,
                ).copyWith(prefixText: money ? r'$ ' : null),
                onChanged: (_) => setState(() {}),
              ),
              back: l10n.back,
              onBack: _busy ? null : () => setState(() => _other = false),
              confirm: l10n.approveThisAmount,
              onConfirm: _busy || typed == null
                  ? null
                  : () => _answer('approve_amount', amount: typed),
            )
          : SheetChoices(
              first: l10n.deny,
              onFirst: _busy ? null : () => _answer('deny'),
              second: l10n.approveOtherAmount,
              onSecond: _busy ? null : () => setState(() => _other = true),
              main: l10n.approve,
              onMain: _busy ? null : () => _answer('approve'),
            ),
    );
  }
}

/// "pirc mobile · Laptop": the workspace's name and host.
String? _workspaceLine(WidgetRef ref, String workspaceId) {
  if (workspaceId.isEmpty) return null;
  for (final workspace
      in ref.watch(workspacesProvider).value ?? const <WorkspaceInfo>[]) {
    if (workspace.id == workspaceId) {
      return [
        workspace.displayName,
        if (workspace.hostId.isNotEmpty) workspace.hostId,
      ].join(' · ');
    }
  }
  final colon = workspaceId.indexOf(':');
  return colon < 0
      ? workspaceId
      : '${workspaceId.substring(colon + 1)} · ${workspaceId.substring(0, colon)}';
}

InputDecoration sheetFieldDecoration(BuildContext context, String hint) {
  final colors = PircColorTokens.of(context);
  return InputDecoration(
    hintText: hint,
    filled: true,
    fillColor: colors['fill.hover'],
    counterText: '',
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(PircRadius.lg),
      borderSide: BorderSide.none,
    ),
  );
}

@immutable
class SheetFact {
  const SheetFact(this.label, this.value, {this.sub});
  final String label;
  final String value;
  final String? sub;
}

/// The sheet: avatar and title, the facts in a grouped box, a note, then
/// [actions].
class DecisionSheetBody extends StatelessWidget {
  const DecisionSheetBody({
    super.key,
    required this.pot,
    required this.title,
    required this.rows,
    required this.actions,
    this.note,
    this.error,
    this.extra,
    this.labelWidth = 56,
  });

  final PotSummary? pot;
  final String title;
  final List<SheetFact> rows;

  /// The width of the facts' labels.
  final double labelWidth;
  final String? note;
  final ShownError? error;
  final Widget? extra;
  final Widget actions;

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            spacing: 10,
            children: [
              if (pot != null) PotAvatar(pot: pot!, size: AvatarSize.sm),
              Expanded(child: Text(title, style: text.titleLarge)),
            ],
          ),
          const SizedBox(height: 8),
          DecoratedBox(
            decoration: BoxDecoration(
              color: colors['fill.hover'],
              borderRadius: BorderRadius.circular(PircRadius.lg),
            ),
            child: Column(
              children: [
                for (final (index, row) in rows.indexed) ...[
                  if (index > 0)
                    Divider(
                      height: 1,
                      indent: 16,
                      color: colors['line.hairline'],
                    ),
                  ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 56),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 8,
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SizedBox(
                            width: labelWidth,
                            child: Text(
                              row.label,
                              style: TextStyle(
                                fontSize: PircType.bodySmall.size,
                                height: 20 / PircType.bodySmall.size,
                                color: colors['text.muted'],
                              ),
                            ),
                          ),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(row.value, style: text.bodyMedium),
                                if (row.sub != null && row.sub!.isNotEmpty)
                                  Text(
                                    row.sub!,
                                    style: text.bodySmall?.copyWith(
                                      color: colors['text.muted'],
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          ?extra,
          if (note != null) ...[
            const SizedBox(height: 12),
            Text(
              note!,
              style: text.bodySmall?.copyWith(color: colors['text.secondary']),
            ),
          ],
          if (error != null) ...[
            const SizedBox(height: 8),
            Text(
              error!.text,
              style: text.bodySmall?.copyWith(color: colors['status.danger']),
            ),
            ...requestIdLines(error!.requestId),
          ],
          const SizedBox(height: 16),
          actions,
        ],
      ),
    );
  }
}

/// Two buttons side by side, then the main one across.
class SheetChoices extends StatelessWidget {
  const SheetChoices({
    super.key,
    required this.first,
    required this.onFirst,
    required this.second,
    required this.onSecond,
    required this.main,
    required this.onMain,
  });

  final String first;
  final VoidCallback? onFirst;
  final String second;
  final VoidCallback? onSecond;
  final String main;
  final VoidCallback? onMain;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 8,
    children: [
      Row(
        spacing: 8,
        children: [
          Expanded(
            flex: 2,
            child: OutlinedButton(
              style: ghostButtonStyle(context),
              onPressed: onFirst,
              child: Text(first),
            ),
          ),
          Expanded(
            flex: 3,
            child: FilledButton(
              style: plainButtonStyle(context),
              onPressed: onSecond,
              child: Text(second),
            ),
          ),
        ],
      ),
      FilledButton(
        style: inkButtonStyle(context),
        onPressed: onMain,
        child: Text(main),
      ),
    ],
  );
}

/// The open field (a reason, an amount) with Back and the confirm button.
class SheetField extends StatelessWidget {
  const SheetField({
    super.key,
    required this.field,
    required this.back,
    required this.onBack,
    required this.confirm,
    required this.onConfirm,
  });

  final Widget field;
  final String back;
  final VoidCallback? onBack;
  final String confirm;
  final VoidCallback? onConfirm;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 16,
    children: [
      field,
      Row(
        spacing: 8,
        children: [
          Expanded(
            child: FilledButton(
              style: plainButtonStyle(context),
              onPressed: onBack,
              child: Text(back),
            ),
          ),
          Expanded(
            child: FilledButton(
              style: inkButtonStyle(context),
              onPressed: onConfirm,
              child: Text(confirm),
            ),
          ),
        ],
      ),
    ],
  );
}

/// What was decided (here, on another device or earlier) and Close.
class SheetAnswered extends StatelessWidget {
  const SheetAnswered({
    super.key,
    required this.text,
    this.showAnswered = true,
    this.close = true,
  });
  final String text;
  final bool showAnswered;

  /// Shows Close under the text (a sheet with one decision).
  final bool close;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        Text(
          showAnswered ? '${l10n.answered} · $text' : text,
          style: Theme.of(
            context,
          ).textTheme.bodyMedium?.copyWith(color: colors['text.secondary']),
        ),
        if (close)
          FilledButton(
            style: plainButtonStyle(context),
            onPressed: () => Navigator.pop(context),
            child: Text(l10n.close),
          ),
      ],
    );
  }
}

class SheetStatus extends StatelessWidget {
  const SheetStatus({
    super.key,
    required this.failed,
    required this.onRetry,
    this.error,
  });
  final bool failed;
  final Object? error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return SizedBox(
      height: 200,
      child: Center(
        child: failed
            ? Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(l10n.listFailed),
                  ...requestIdLines(shownRequestId(error)),
                  const SizedBox(height: 8),
                  OutlinedButton(onPressed: onRetry, child: Text(l10n.retry)),
                ],
              )
            : const PircProgress(size: PircProgressSize.block),
      ),
    );
  }
}
