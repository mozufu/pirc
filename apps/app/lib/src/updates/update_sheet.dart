import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../connection/connection.dart';
import '../diagnostics/shown_error.dart';
import '../format.dart';
import '../plain_text.dart';
import '../settings/settings_widgets.dart';
import 'security_tag.dart';
import 'update_plan.dart';
import 'updates.dart';

String _time(BuildContext context, WidgetRef ref, DateTime? at) => at == null
    ? '—'
    : clockTime(
        context,
        at.millisecondsSinceEpoch,
        now: ref.read(clockProvider)(),
      );

/// What a plan's state means to the owner.
String planStateText(BuildContext context, WidgetRef ref, UpdatePlanView view) {
  final l10n = AppLocalizations.of(context);
  final version = view.plan.toVersion;
  final note = view.note;
  return switch (view.state) {
    'preparing' => l10n.updatePlanPreparing(version),
    'ready' when view.plan.boundGrant => l10n.updatePlanReady(
      version,
      _time(context, ref, view.expiresAt),
    ),
    'consented' => l10n.updatePlanConsented,
    'waiting_idle' => l10n.updatePlanWaitingIdle(
      _time(context, ref, view.consent?.deadline ?? view.expiresAt),
    ),
    'draining' => l10n.updatePlanDraining(
      _time(context, ref, view.drainUntil ?? view.drainLimit),
    ),
    'rolling_back' => l10n.updatePlanRollingBack,
    'recovery_required' => sentences(l10n, [l10n.updatePlanRecovery, note]),
    'done' => l10n.updatePlanDone(version),
    'aborted' => sentences(l10n, [l10n.updatePlanAborted(version), note]),
    'expired' => l10n.updatePlanExpired(version),
    'rolled_back' => sentences(l10n, [
      l10n.updatePlanRolledBack(version),
      note,
    ]),
    _ => l10n.updatePlanApplying(version),
  };
}

/// Where one node host of a plan is.
String updateHostText(AppLocalizations l10n, UpdateHost host) {
  final node = host.node;
  return switch (host.state) {
    'updated' => l10n.updatePlanHostUpdated(node),
    'rolled_back' => l10n.updatePlanHostRolledBack(node),
    'restoring' => l10n.updatePlanHostRestoring(node),
    'away' => l10n.updatePlanHostAway(node),
    'waiting' => l10n.updatePlanHostWaiting(node),
    'failed' => sentences(l10n, [
      l10n.updatePlanHostFailed(node),
      host.error ?? '',
    ]),
    _ => l10n.updatePlanHostUpdating(node),
  };
}

/// Settings → About and updates: the update this installation's updater
/// prepares, approves and applies (plans/updates.md step 6a). Shown only
/// when the Gateway has an updater (`updatePlan`).
class UpdatePlanSection extends ConsumerStatefulWidget {
  const UpdatePlanSection({super.key, required this.report});

  final UpdatesReport? report;

  @override
  ConsumerState<UpdatePlanSection> createState() => _UpdatePlanSectionState();
}

class _UpdatePlanSectionState extends ConsumerState<UpdatePlanSection> {
  UpdateActionFailure? _failure;
  bool _busy = false;
  bool _checking = false;

  bool get _locked => _busy || _checking || (_failure?.unknown ?? false);

  /// Only reads the plan again; retains an unknown outcome until the read
  /// succeeds so the failed action cannot be sent again meanwhile.
  Future<void> _checkPlan() async {
    if (!mounted || _busy || _checking) return;
    setState(() => _checking = true);
    ref.invalidate(updatePlanProvider);
    try {
      await ref.read(updatePlanProvider.future);
      if (!mounted) return;
      setState(() {
        _checking = false;
        _failure = null;
      });
    } on Object {
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _prepare(String version) async {
    if (!mounted || _locked) return;
    final api = ref.read(connectionProvider).connection?.api;
    if (api == null) return;
    setState(() {
      _busy = true;
      _failure = null;
    });
    final result = await _guard(
      context,
      ref,
      () => UpdatePlanApi(api).prepare(version),
    );
    if (!mounted) return;
    ref.invalidate(updatePlanProvider);
    setState(() {
      _busy = false;
      _failure = result.failure;
    });
    if (result.ok) await showUpdateSheet(context);
  }

  Future<void> _renew(UpdatePlanView view) async {
    if (!mounted || _locked) return;
    final api = ref.read(connectionProvider).connection?.api;
    if (api == null) return;
    setState(() {
      _busy = true;
      _failure = null;
    });
    final result = await _guard(
      context,
      ref,
      () => UpdatePlanApi(api).renew(planId: view.plan.id, digest: view.digest),
    );
    if (!mounted) return;
    ref.invalidate(updatePlanProvider);
    setState(() {
      _busy = false;
      _failure = result.failure;
    });
    if (result.ok) await showUpdateSheet(context);
  }

  Future<void> _cancel(UpdatePlanView view) async {
    if (!mounted || _locked) return;
    final api = ref.read(connectionProvider).connection?.api;
    if (api == null) return;
    setState(() {
      _busy = true;
      _failure = null;
    });
    final result = await _guard(
      context,
      ref,
      () => UpdatePlanApi(api).cancel(view.plan.id),
    );
    if (!mounted) return;
    ref.invalidate(updatePlanProvider);
    setState(() {
      _busy = false;
      _failure = result.failure;
    });
  }

  @override
  Widget build(BuildContext context) {
    final status = ref.watch(updatePlanProvider).value;
    if (status == null) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final active = status.active;
    final last = status.last;
    final offer = widget.report?.offers.firstOrNull;
    final locked = _locked;
    final titleStyle = Theme.of(context).textTheme.bodyMedium;
    // After a plan ended only the hosts still held back matter.
    final hosts = [
      for (final host in status.hosts)
        if (active != null || host.held) host,
    ];
    final group = Column(
      key: const Key('update-plan'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GroupLabel(l10n.updatePlanTitle),
        GroupedList(
          children: [
            if (!status.available)
              GroupedRow(
                key: const Key('update-plan-unavailable'),
                leading: const SettingsLeadingIcon(LucideIcons.info),
                titleWidget: Text(
                  l10n.updatePlanUnavailable,
                  style: titleStyle,
                ),
              )
            else if (active != null) ...[
              GroupedRow(
                key: const Key('update-plan-state'),
                titleWidget: Text(
                  planStateText(context, ref, active),
                  style: titleStyle,
                ),
              ),
              if (active.state == 'ready' && active.plan.boundGrant)
                GroupedRow(
                  key: const Key('update-plan-review'),
                  leading: const SettingsLeadingIcon(LucideIcons.download),
                  title: l10n.updatePlanReview,
                  onTap: () => unawaited(showUpdateSheet(context)),
                ),
              if (active.cancellable && active.state != 'ready')
                GroupedRow(
                  key: const Key('update-plan-cancel'),
                  leading: const SettingsLeadingIcon(LucideIcons.x),
                  title: l10n.updatePlanCancel,
                  onTap: locked ? null : () => unawaited(_cancel(active)),
                ),
            ] else ...[
              if (last != null)
                GroupedRow(
                  key: const Key('update-plan-last'),
                  titleWidget: Text(
                    planStateText(context, ref, last),
                    style: titleStyle,
                  ),
                ),
              if (last != null && last.renewable)
                GroupedRow(
                  key: const Key('update-plan-renew'),
                  leading: const SettingsLeadingIcon(LucideIcons.refreshCw),
                  title: l10n.updatePlanRenew(last.plan.toVersion),
                  onTap: locked ? null : () => unawaited(_renew(last)),
                ),
              if (offer != null)
                GroupedRow(
                  key: const Key('update-plan-prepare'),
                  leading: const SettingsLeadingIcon(LucideIcons.download),
                  title: l10n.updatePlanPrepare(offer.version.text),
                  onTap: locked
                      ? null
                      : () => unawaited(_prepare(offer.version.text)),
                ),
            ],
            if (status.waitingFor.isNotEmpty)
              GroupedRow(
                key: const Key('update-plan-waiting-for'),
                leading: const SettingsLeadingIcon(LucideIcons.clock),
                titleWidget: Text(
                  l10n.updatePlanWaitingFor(status.waitingFor.join(', ')),
                  style: titleStyle,
                ),
              ),
            for (final host in hosts)
              GroupedRow(
                key: Key('update-plan-host-${host.node}'),
                leading: const SettingsLeadingIcon(LucideIcons.server),
                titleWidget: Text(
                  updateHostText(l10n, host),
                  style: titleStyle,
                ),
              ),
            if (active != null && status.notBackedUp.isNotEmpty)
              GroupedRow(
                key: const Key('update-plan-not-backed-up'),
                leading: const SettingsLeadingIcon(LucideIcons.triangleAlert),
                titleWidget: Text(
                  l10n.updatePlanNotBackedUp(status.notBackedUp.join(', ')),
                  style: titleStyle,
                ),
              ),
          ],
        ),
      ],
    );
    if (_failure == null) return group;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: PircInlineNotice(
            key: const ValueKey('update-plan-error'),
            tone: _failure!.unknown
                ? PircInlineNoticeTone.warning
                : PircInlineNoticeTone.danger,
            text: _failure!.message,
            reference: requestReference(context, _failure!.requestId),
            actionLabel: _failure!.unknown ? l10n.checkStatus : null,
            actionKey: const ValueKey('update-plan-check'),
            onAction: _failure!.unknown && !_busy && !_checking
                ? _checkPlan
                : null,
          ),
        ),
        group,
      ],
    );
  }
}

/// A refusal or unknown outcome from an update action, shown in place.
@immutable
class UpdateActionFailure {
  const UpdateActionFailure(
    this.message, {
    required this.unknown,
    this.requestId,
  });
  final String message;
  final String? requestId;
  final bool unknown;
}

/// What an update action did: succeeded, was routed by a fatal error, or
/// failed with an explanation.
class UpdateGuardResult {
  const UpdateGuardResult.ok() : failure = null, routed = false;
  const UpdateGuardResult.routed() : failure = null, routed = true;
  const UpdateGuardResult.failed(this.failure) : routed = false;

  final UpdateActionFailure? failure;
  final bool routed;
  bool get ok => failure == null && !routed;
}

/// Runs [action] and returns its failure for the caller to show in place.
Future<UpdateGuardResult> _guard(
  BuildContext context,
  WidgetRef ref,
  Future<Object?> Function() action,
) async {
  final l10n = AppLocalizations.of(context);
  try {
    await action();
    return const UpdateGuardResult.ok();
  } on PircException catch (error) {
    if (!context.mounted) return const UpdateGuardResult.routed();
    if (ref.read(connectionProvider.notifier).report(error)) {
      return const UpdateGuardResult.routed();
    }
    final unknown = error is TransportException;
    return UpdateGuardResult.failed(
      UpdateActionFailure(
        unknown ? l10n.updatesOutcomeUnknown : l10n.updatesActionFailed,
        unknown: unknown,
        requestId: shownRequestId(error),
      ),
    );
  }
}

/// Opens the update sheet for the active plan.
Future<void> showUpdateSheet(BuildContext context) => showPircSheet<void>(
  context,
  useSafeArea: true,
  showCloseButton: false,
  builder: (context) => const UpdateSheet(),
);

/// The consent sheet (plans/updates.md step 6 item 2): what the owner
/// approves, what stops, **Update now** or **Update when idle** with its
/// deadline, what happens when draining runs long, and **Not now**. The
/// approval itself happens in a browser, on a grant bound to the plan's
/// digest.
class UpdateSheet extends ConsumerStatefulWidget {
  const UpdateSheet({super.key});

  @override
  ConsumerState<UpdateSheet> createState() => _UpdateSheetState();
}

const _deadlineHours = [6, 24, 72, 168];
const _extraMinutes = [15, 30, 60, 120];

enum _OverrunKind { wait, toolBoundary, cancel }

class _UpdateSheetState extends ConsumerState<UpdateSheet> {
  UpdateChoice _choice = UpdateChoice.now;
  int _deadline = 24;
  _OverrunKind _overrun = _OverrunKind.cancel;
  int _extra = 30;
  UpdateActionFailure? _failure;
  bool _busy = false;
  bool _checkingPlan = false;
  bool _checkingApproval = false;

  bool get _approvalUnknown {
    final approval = ref.read(updateApprovalProvider);
    return approval.phase == ApprovalPhase.failed &&
        approval.error == updateOutcomeUnknownError;
  }

  bool get _approvalBusy {
    final approval = ref.read(updateApprovalProvider);
    return approval.phase == ApprovalPhase.requesting ||
        approval.phase == ApprovalPhase.waiting ||
        approval.phase == ApprovalPhase.consenting;
  }

  Future<void> _checkPlan() async {
    if (!mounted || _busy || _checkingPlan) return;
    setState(() => _checkingPlan = true);
    ref.invalidate(updatePlanProvider);
    try {
      await ref.read(updatePlanProvider.future);
      if (!mounted) return;
      setState(() {
        _checkingPlan = false;
        _failure = null;
      });
    } on Object {
      if (mounted) setState(() => _checkingPlan = false);
    }
  }

  /// Only reads the plan again; resets the failed approval only after the
  /// read succeeds, so an unknown approval cannot be sent again meanwhile.
  Future<void> _checkApprovalStatus() async {
    if (!mounted || _busy || _checkingApproval) return;
    setState(() => _checkingApproval = true);
    ref.invalidate(updatePlanProvider);
    try {
      await ref.read(updatePlanProvider.future);
      if (!mounted) return;
      ref.read(updateApprovalProvider.notifier).reset();
      setState(() => _checkingApproval = false);
    } on Object {
      if (mounted) setState(() => _checkingApproval = false);
    }
  }

  UpdateOverrun get _overrunValue => switch (_overrun) {
    _OverrunKind.wait => UpdateOverrun.wait(_extra),
    _OverrunKind.toolBoundary => const UpdateOverrun.toolBoundary(),
    _OverrunKind.cancel => const UpdateOverrun.cancel(),
  };

  @override
  void initState() {
    super.initState();
    // A finished or failed approval from an earlier sheet starts fresh.
    final approval = ref.read(updateApprovalProvider);
    if (approval.phase != ApprovalPhase.waiting &&
        approval.phase != ApprovalPhase.consenting) {
      Future.microtask(() => ref.read(updateApprovalProvider.notifier).reset());
    }
  }

  int _hoursSince(UpdatePlanView view) {
    final published = view.plan.publishedAt;
    if (published == null) return 0;
    return ref.read(clockProvider)().toUtc().difference(published).inHours;
  }

  /// The hours this release waits: the plan's, which the updater holds the
  /// consent to. A plan without them leaves the Gateway's offer of the
  /// version (48 from a Gateway that does not say), else the normal wait.
  int _waitHours(UpdatePlanView view) =>
      view.waitHours ??
      ref
          .read(updatesProvider)
          .value
          ?.offers
          .where((offer) => offer.version.text == view.plan.toVersion)
          .firstOrNull
          ?.waitHours ??
      waitHours;

  Future<void> _approve(UpdatePlanView view, bool waiting) async {
    if (!mounted ||
        _busy ||
        _checkingPlan ||
        _checkingApproval ||
        _approvalUnknown ||
        _approvalBusy) {
      return;
    }
    final l10n = AppLocalizations.of(context);
    setState(() => _busy = true);
    try {
      if (waiting) {
        final hours = _hoursSince(view);
        final sure = await showPircConfirmSheet(
          context,
          key: const Key('update-confirm'),
          title: l10n.updateSheetConfirmTitle,
          message: l10n.updateSheetConfirmBody(hours, _waitHours(view)),
          cancelLabel: l10n.cancel,
          confirmLabel: l10n.updateSheetNow,
          confirmKey: const Key('update-confirm-yes'),
        );
        if (!sure || !mounted) return;
      }
      final deadline = _choice == UpdateChoice.whenIdle
          ? ref.read(clockProvider)().add(Duration(hours: _deadline))
          : null;
      await ref
          .read(updateApprovalProvider.notifier)
          .approve(
            view,
            UpdateConsentChoice(
              choice: _choice,
              overrun: _overrunValue,
              deadline: deadline,
            ),
          );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// The Web app: the owner approves in this browser (P37), after the
  /// waiting-period confirmation and one naming the version.
  Future<void> _approveHere(UpdatePlanView view, bool waiting) async {
    if (!mounted ||
        _busy ||
        _checkingPlan ||
        _checkingApproval ||
        _approvalUnknown ||
        _approvalBusy) {
      return;
    }
    final l10n = AppLocalizations.of(context);
    final api = ref.read(connectionProvider).connection?.api;
    if (api == null) return;
    setState(() => _busy = true);
    try {
      Future<bool> confirm(
        Key key,
        String title,
        String body,
        String yes,
      ) async {
        final value = (key as ValueKey<String>).value;
        return showPircConfirmSheet(
          context,
          key: key,
          title: title,
          message: body,
          cancelLabel: l10n.cancel,
          confirmLabel: yes,
          confirmKey: Key('$value-yes'),
        );
      }

      if (waiting &&
          !await confirm(
            const Key('update-confirm'),
            l10n.updateSheetConfirmTitle,
            l10n.updateSheetConfirmBody(_hoursSince(view), _waitHours(view)),
            l10n.updateSheetNow,
          )) {
        return;
      }
      if (!mounted) return;
      if (!await confirm(
        const Key('update-confirm-web'),
        l10n.updateSheetWebConfirmTitle(view.plan.toVersion),
        l10n.updateSheetWebConfirmBody,
        l10n.updateSheetApproveHere,
      )) {
        return;
      }
      if (!mounted) return;
      final navigator = Navigator.of(context);
      final deadline = _choice == UpdateChoice.whenIdle
          ? ref.read(clockProvider)().add(Duration(hours: _deadline))
          : null;
      setState(() => _failure = null);
      final result = await _guard(
        context,
        ref,
        () => UpdatePlanApi(api).browserConsent(
          planId: view.plan.id,
          digest: view.digest,
          confirmVersion: view.plan.toVersion,
          choice: _choice,
          overrun: _overrunValue,
          deadline: deadline,
        ),
      );
      if (!mounted) return;
      ref.invalidate(updatePlanProvider);
      setState(() => _failure = result.failure);
      if (result.ok && navigator.mounted) navigator.pop();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _notNow(UpdatePlanView view) async {
    if (!mounted ||
        _busy ||
        _checkingPlan ||
        _checkingApproval ||
        _approvalUnknown) {
      return;
    }
    final api = ref.read(connectionProvider).connection?.api;
    final navigator = Navigator.of(context);
    final approval = ref.read(updateApprovalProvider);
    if (approval.planId == view.plan.id &&
        approval.phase == ApprovalPhase.consenting) {
      return;
    }
    setState(() => _busy = true);
    try {
      await ref.read(updateApprovalProvider.notifier).cancel();
      if (!mounted) return;
      if (api != null) {
        setState(() => _failure = null);
        final result = await _guard(
          context,
          ref,
          () => UpdatePlanApi(api).cancel(view.plan.id),
        );
        if (!mounted) return;
        ref.invalidate(updatePlanProvider);
        setState(() => _failure = result.failure);
        if (!result.ok) return;
      }
      if (navigator.mounted) navigator.pop();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    final colors = PircColorTokens.of(context);
    final view = ref.watch(updatePlanProvider).value?.active;
    final approval = ref.watch(updateApprovalProvider);
    final web = ref.watch(isWebProvider);
    final muted = text.bodySmall?.copyWith(color: colors['text.muted']);
    final children = <Widget>[];
    if (view == null) {
      children.add(
        Text(l10n.updatePlanNone, key: const Key('update-sheet-none')),
      );
    } else if (view.state != 'ready' || !view.plan.boundGrant) {
      children.add(
        Text(
          planStateText(context, ref, view),
          key: const Key('update-sheet-state'),
          style: text.bodyMedium,
        ),
      );
      if (view.state == 'preparing') {
        children.add(const LinearProgressIndicator());
      }
    } else {
      final waiting = view.inWaitingPeriod(ref.watch(clockProvider)());
      if (waiting && _choice == UpdateChoice.whenIdle) {
        _choice = UpdateChoice.now;
      }
      final approvalUnknown =
          approval.planId == view.plan.id &&
          approval.phase == ApprovalPhase.failed &&
          approval.error == updateOutcomeUnknownError;
      final writeLocked =
          _busy ||
          _checkingPlan ||
          _checkingApproval ||
          (_failure?.unknown ?? false) ||
          approvalUnknown;
      final busy =
          writeLocked ||
          (approval.planId == view.plan.id &&
              (approval.phase == ApprovalPhase.requesting ||
                  approval.phase == ApprovalPhase.waiting ||
                  approval.phase == ApprovalPhase.consenting));
      children.addAll([
        Text(l10n.updateSheetApproves, style: text.labelMedium),
        Container(
          key: const Key('update-sheet-summary'),
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            border: Border.all(color: colors['line.hairline']),
            borderRadius: BorderRadius.circular(PircRadius.md),
          ),
          // Untrusted display text: plain, with hidden characters shown.
          child: SelectableText(
            plainText(view.summary),
            style: text.bodyMedium,
          ),
        ),
        Text(
          l10n.updateSheetDigest(view.digest.substring(0, 16)),
          style: muted,
        ),
        ..._release(context, view),
        if (waiting)
          Text(
            l10n.updateSheetWaitingPeriod(_hoursSince(view), _waitHours(view)),
            key: const Key('update-sheet-waiting'),
            style: text.bodyMedium,
          ),
        Text(l10n.updateSheetStops, style: text.bodyMedium),
        Text(l10n.updateSheetWhen, style: text.titleSmall),
        RadioGroup<UpdateChoice>(
          groupValue: _choice,
          onChanged: (value) {
            if (busy || value == null) return;
            setState(() => _choice = value);
          },
          child: Column(
            children: [
              RadioListTile<UpdateChoice>(
                key: const Key('update-choice-now'),
                value: UpdateChoice.now,
                title: Text(l10n.updateSheetNow),
              ),
              RadioListTile<UpdateChoice>(
                key: const Key('update-choice-idle'),
                value: UpdateChoice.whenIdle,
                enabled: !waiting,
                title: Text(l10n.updateSheetWhenIdle),
                subtitle: waiting ? Text(l10n.updateSheetWhenIdleLater) : null,
              ),
            ],
          ),
        ),
        if (_choice == UpdateChoice.whenIdle)
          PircSelectFormField<int>(
            key: const Key('update-deadline'),
            initialValue: _deadline,
            label: l10n.updateSheetDeadline,
            hint: l10n.updateSheetDeadline,
            title: l10n.updateSheetDeadline,
            closeLabel: l10n.close,
            barrierLabel: l10n.close,
            options: [
              for (final hours in _deadlineHours)
                PircSelectOption(
                  value: hours,
                  label: l10n.updateSheetHours(hours),
                ),
            ],
            onChanged: busy
                ? null
                : (value) => setState(() => _deadline = value),
          ),
        Text(l10n.updateSheetOverrun, style: text.titleSmall),
        RadioGroup<_OverrunKind>(
          groupValue: _overrun,
          onChanged: (value) {
            if (busy || value == null) return;
            setState(() => _overrun = value);
          },
          child: Column(
            children: [
              RadioListTile<_OverrunKind>(
                key: const Key('update-overrun-cancel'),
                value: _OverrunKind.cancel,
                title: Text(l10n.updateSheetOverrunCancel),
              ),
              RadioListTile<_OverrunKind>(
                key: const Key('update-overrun-wait'),
                value: _OverrunKind.wait,
                title: Text(l10n.updateSheetOverrunWait),
              ),
              RadioListTile<_OverrunKind>(
                key: const Key('update-overrun-stop'),
                value: _OverrunKind.toolBoundary,
                title: Text(l10n.updateSheetOverrunStop),
              ),
            ],
          ),
        ),
        if (_overrun == _OverrunKind.wait)
          PircSelectFormField<int>(
            key: const Key('update-extra'),
            initialValue: _extra,
            label: l10n.updateSheetExtra,
            hint: l10n.updateSheetExtra,
            title: l10n.updateSheetExtra,
            closeLabel: l10n.close,
            barrierLabel: l10n.close,
            options: [
              for (final minutes in _extraMinutes)
                PircSelectOption(
                  value: minutes,
                  label: l10n.updateSheetMinutes(minutes),
                ),
            ],
            onChanged: busy ? null : (value) => setState(() => _extra = value),
          ),
        ..._approvalState(context, approval, view),
        if (web) ...[
          Text(l10n.updateSheetWebOnly, key: const Key('update-sheet-web')),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton(
                key: const Key('update-approve-here'),
                onPressed: busy
                    ? null
                    : () => unawaited(
                        _approveHere(
                          view,
                          waiting && _choice == UpdateChoice.now,
                        ),
                      ),
                child: Text(l10n.updateSheetApproveHere),
              ),
              OutlinedButton(
                key: const Key('update-not-now'),
                onPressed: busy ? null : () => unawaited(_notNow(view)),
                child: Text(l10n.updateSheetNotNow),
              ),
            ],
          ),
        ] else
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (approval.phase == ApprovalPhase.waiting)
                TextButton(
                  key: const Key('update-approval-cancel'),
                  onPressed: () =>
                      ref.read(updateApprovalProvider.notifier).cancel(),
                  child: Text(l10n.cancel),
                )
              else
                FilledButton(
                  key: const Key('update-approve'),
                  onPressed: busy
                      ? null
                      : () => unawaited(
                          _approve(
                            view,
                            waiting && _choice == UpdateChoice.now,
                          ),
                        ),
                  child: Text(l10n.updateSheetApprove),
                ),
              OutlinedButton(
                key: const Key('update-not-now'),
                onPressed:
                    approval.phase == ApprovalPhase.consenting || writeLocked
                    ? null
                    : () => unawaited(_notNow(view)),
                child: Text(l10n.updateSheetNotNow),
              ),
            ],
          ),
      ]);
    }
    return Padding(
      key: const Key('update-sheet'),
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 10,
        children: [
          Text(
            view == null
                ? l10n.updatePlanTitle
                : l10n.updateSheetTitle(view.plan.toVersion),
            style: text.titleLarge,
          ),
          if (_failure != null)
            PircInlineNotice(
              key: const ValueKey('update-sheet-error'),
              tone: _failure!.unknown
                  ? PircInlineNoticeTone.warning
                  : PircInlineNoticeTone.danger,
              text: _failure!.message,
              reference: requestReference(context, _failure!.requestId),
              actionLabel: _failure!.unknown ? l10n.checkStatus : null,
              actionKey: const ValueKey('update-sheet-check'),
              onAction: _failure!.unknown && !_busy && !_checkingPlan
                  ? _checkPlan
                  : null,
            ),
          ...children,
          if (view == null || view.state != 'ready')
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text(l10n.close),
              ),
            ),
        ],
      ),
    );
  }

  /// The release's summary and the advisories it fixes, what the plan
  /// updates and what it leaves, and the downtime to expect.
  List<Widget> _release(BuildContext context, UpdatePlanView view) {
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    final report = ref.watch(updatesProvider).value;
    final language = releaseLanguage(context);
    ReleaseVersion? target;
    try {
      target = ReleaseVersion.parse(view.plan.toVersion);
    } on FormatException {
      target = null;
    }
    final summary = target == null
        ? null
        : report?.entryFor(target)?.summary[language];
    final fixes = [
      for (final match in ref.watch(advisoryMatchesProvider))
        if (target != null &&
            match.advisory.fixedIn != null &&
            match.advisory.fixedIn!.compareTo(target) <= 0)
          match.advisory,
    ];
    final withChat = view.plan.updatesChatNode;
    final others = [
      for (final node in report?.nodes ?? const <UpdatesNode>[])
        if (!withChat || node.role != 'chat') node.id,
    ];
    return [
      if (summary != null && summary.isNotEmpty)
        Text(
          summary,
          key: const Key('update-sheet-release'),
          style: text.bodyMedium,
        ),
      if (fixes.isNotEmpty) _fixes(l10n, fixes, language, text.bodyMedium),
      Text(
        sentences(l10n, [
          withChat
              ? l10n.updateSheetHostsCompose
              : l10n.updateSheetHostsGateway,
          if (others.isNotEmpty) l10n.updateSheetNotUpdated(others.join(', ')),
        ]),
        key: const Key('update-sheet-hosts'),
        style: text.bodyMedium,
      ),
      Text(l10n.updateSheetDowntime, style: text.bodyMedium),
    ];
  }

  /// "Fixes: …", with the security ones labelled: one title follows the
  /// colon, several stand on a line each, so no separator is left behind a
  /// label.
  Widget _fixes(
    AppLocalizations l10n,
    List<Advisory> fixes,
    String language,
    TextStyle? style,
  ) {
    // The sentence around the titles, so that a label can follow each one.
    final around = l10n.updateSheetFixes('\u0000').split('\u0000');
    return Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text: fixes.length == 1
                ? around.first
                : '${around.first.trimRight()}\n',
          ),
          for (final (index, advisory) in fixes.indexed) ...[
            if (index > 0) const TextSpan(text: '\n'),
            TextSpan(text: advisory.title[language]),
            if (advisory.kind == AdvisoryKind.security) ...[
              const TextSpan(text: ' '),
              // A span's widget is scaled with the text already.
              WidgetSpan(
                alignment: PlaceholderAlignment.middle,
                child: MediaQuery.withNoTextScaling(child: const SecurityTag()),
              ),
            ],
          ],
          TextSpan(text: around.last),
        ],
      ),
      key: const Key('update-sheet-fixes'),
      style: style,
    );
  }

  List<Widget> _approvalState(
    BuildContext context,
    UpdateApprovalState approval,
    UpdatePlanView view,
  ) {
    if (approval.planId != view.plan.id) return const [];
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    return switch (approval.phase) {
      ApprovalPhase.waiting when approval.address != null => [
        Text(l10n.accessOpenInBrowser, style: text.bodySmall),
        Row(
          children: [
            Expanded(
              child: SelectableText(
                approval.address.toString(),
                key: const Key('update-approval-address'),
                style: text.bodyMedium,
              ),
            ),
            IconButton(
              tooltip: l10n.copy,
              icon: const Icon(Icons.copy, size: 18),
              onPressed: () => Clipboard.setData(
                ClipboardData(text: approval.address.toString()),
              ),
            ),
          ],
        ),
        if (approval.expiresAt != null)
          Text(
            l10n.accessRequestExpires(_time(context, ref, approval.expiresAt)),
            style: text.bodySmall,
          ),
      ],
      ApprovalPhase.consenting || ApprovalPhase.consented => [
        Text(
          l10n.updatePlanConsented,
          key: const Key('update-sheet-consented'),
        ),
      ],
      ApprovalPhase.denied => [Text(l10n.accessDenied)],
      ApprovalPhase.expired => [Text(l10n.accessExpired)],
      ApprovalPhase.failed => [
        PircInlineNotice(
          key: const Key('update-sheet-failed'),
          reference: requestReference(context, approval.requestId),
          tone: approval.error == updateOutcomeUnknownError
              ? PircInlineNoticeTone.warning
              : PircInlineNoticeTone.danger,
          text: approval.error == planChangedError
              ? l10n.updateSheetPlanChanged
              : approval.error == updateOutcomeUnknownError
              ? l10n.updatesOutcomeUnknown
              : l10n.updatesActionFailed,
          actionLabel: approval.error == updateOutcomeUnknownError
              ? l10n.checkStatus
              : null,
          actionKey: const ValueKey('update-approval-check'),
          onAction:
              approval.error == updateOutcomeUnknownError &&
                  !_checkingApproval &&
                  !_busy
              ? _checkApprovalStatus
              : null,
        ),
      ],
      _ => const [],
    };
  }
}

/// The banner on the Chat and Work tabs while the Gateway drains for an
/// update: new messages and runs wait until it is done.
class UpdateDrainingBanner extends ConsumerWidget {
  const UpdateDrainingBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final draining = ref.watch(updateDrainingProvider);
    if (!draining) return const PircStatusBannerSlot(child: null);
    final l10n = AppLocalizations.of(context);
    return PircStatusBannerSlot(
      child: PircStatusBanner(
        key: const Key('update-draining-banner'),
        kind: PircStatusBannerKind.info,
        icon: const Icon(Icons.system_update_alt),
        message: l10n.updateDrainingBanner,
      ),
    );
  }
}
