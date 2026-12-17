import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../connection/connection.dart';
import '../format.dart';
import '../plain_text.dart';
import '../settings/settings_widgets.dart';
import 'update_plan.dart';
import 'updates.dart';

/// How long a release normally waits before it is offered (P28, P54).
const _waitingHours = 48;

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

/// Settings → About and updates: the update this installation's updater
/// prepares, approves and applies (plans/updates.md step 6a). Shown only
/// when the Gateway has an updater (`updatePlan`).
class UpdatePlanSection extends ConsumerWidget {
  const UpdatePlanSection({super.key, required this.report});

  final UpdatesReport? report;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(updatePlanProvider).value;
    if (status == null) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final active = status.active;
    final last = status.last;
    final offer = report?.offers.firstOrNull;
    return SettingsGroup(
      key: const Key('update-plan'),
      title: l10n.updatePlanTitle,
      children: [
        if (!status.available)
          ListTile(
            key: const Key('update-plan-unavailable'),
            leading: const Icon(Icons.info_outline),
            title: Text(l10n.updatePlanUnavailable),
          )
        else if (active != null) ...[
          ListTile(
            key: const Key('update-plan-state'),
            title: Text(planStateText(context, ref, active)),
          ),
          if (active.state == 'ready' && active.plan.boundGrant)
            ListTile(
              key: const Key('update-plan-review'),
              leading: const Icon(Icons.system_update_alt),
              title: Text(l10n.updatePlanReview),
              onTap: () => unawaited(showUpdateSheet(context)),
            ),
          if (active.cancellable && active.state != 'ready')
            ListTile(
              key: const Key('update-plan-cancel'),
              leading: const Icon(Icons.close),
              title: Text(l10n.updatePlanCancel),
              onTap: () => unawaited(_cancel(context, ref, active)),
            ),
        ] else ...[
          if (last != null)
            ListTile(
              key: const Key('update-plan-last'),
              title: Text(planStateText(context, ref, last)),
            ),
          if (last != null && last.renewable)
            ListTile(
              key: const Key('update-plan-renew'),
              leading: const Icon(Icons.refresh),
              title: Text(l10n.updatePlanRenew(last.plan.toVersion)),
              onTap: () => unawaited(_renew(context, ref, last)),
            ),
          if (offer != null)
            ListTile(
              key: const Key('update-plan-prepare'),
              leading: const Icon(Icons.system_update_alt),
              title: Text(l10n.updatePlanPrepare(offer.version.text)),
              onTap: () =>
                  unawaited(_prepare(context, ref, offer.version.text)),
            ),
        ],
      ],
    );
  }

  static Future<void> _prepare(
    BuildContext context,
    WidgetRef ref,
    String version,
  ) async {
    final api = ref.read(connectionProvider).connection?.api;
    if (api == null) return;
    final ok = await _guard(
      context,
      ref,
      () => UpdatePlanApi(api).prepare(version),
    );
    ref.invalidate(updatePlanProvider);
    if (ok && context.mounted) await showUpdateSheet(context);
  }

  static Future<void> _renew(
    BuildContext context,
    WidgetRef ref,
    UpdatePlanView view,
  ) async {
    final api = ref.read(connectionProvider).connection?.api;
    if (api == null) return;
    final ok = await _guard(
      context,
      ref,
      () => UpdatePlanApi(api).renew(planId: view.plan.id, digest: view.digest),
    );
    ref.invalidate(updatePlanProvider);
    if (ok && context.mounted) await showUpdateSheet(context);
  }

  static Future<void> _cancel(
    BuildContext context,
    WidgetRef ref,
    UpdatePlanView view,
  ) async {
    final api = ref.read(connectionProvider).connection?.api;
    if (api == null) return;
    await _guard(context, ref, () => UpdatePlanApi(api).cancel(view.plan.id));
    ref.invalidate(updatePlanProvider);
  }
}

/// Runs [action] and shows a refusal; false when it failed.
Future<bool> _guard(
  BuildContext context,
  WidgetRef ref,
  Future<Object?> Function() action,
) async {
  final l10n = AppLocalizations.of(context);
  final messenger = ScaffoldMessenger.of(context);
  try {
    await action();
    return true;
  } on PircException catch (error) {
    if (!ref.read(connectionProvider.notifier).report(error)) {
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.actionFailed(error.message))),
      );
    }
    return false;
  }
}

/// Opens the update sheet for the active plan.
Future<void> showUpdateSheet(BuildContext context) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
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

  Future<void> _approve(UpdatePlanView view, bool waiting) async {
    final l10n = AppLocalizations.of(context);
    if (waiting) {
      final hours = _hoursSince(view);
      final sure = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          key: const Key('update-confirm'),
          title: Text(l10n.updateSheetConfirmTitle),
          content: Text(l10n.updateSheetConfirmBody(hours, _waitingHours)),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: Text(l10n.cancel),
            ),
            FilledButton(
              key: const Key('update-confirm-yes'),
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(l10n.updateSheetNow),
            ),
          ],
        ),
      );
      if (sure != true) return;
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
  }

  /// The Web app: the owner approves in this browser (P37), after the
  /// waiting-period confirmation and one naming the version.
  Future<void> _approveHere(UpdatePlanView view, bool waiting) async {
    final l10n = AppLocalizations.of(context);
    final api = ref.read(connectionProvider).connection?.api;
    if (api == null) return;
    Future<bool> confirm(
      Key key,
      String title,
      String body,
      String yes,
    ) async =>
        await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            key: key,
            title: Text(title),
            content: Text(body),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: Text(l10n.cancel),
              ),
              FilledButton(
                key: Key('${(key as ValueKey<String>).value}-yes'),
                onPressed: () => Navigator.of(context).pop(true),
                child: Text(yes),
              ),
            ],
          ),
        ) ==
        true;
    if (waiting &&
        !await confirm(
          const Key('update-confirm'),
          l10n.updateSheetConfirmTitle,
          l10n.updateSheetConfirmBody(_hoursSince(view), _waitingHours),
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
    final done = await _guard(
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
    ref.invalidate(updatePlanProvider);
    if (done && navigator.mounted) navigator.pop();
  }

  Future<void> _notNow(UpdatePlanView view) async {
    final api = ref.read(connectionProvider).connection?.api;
    final navigator = Navigator.of(context);
    await ref.read(updateApprovalProvider.notifier).cancel();
    if (api != null && mounted) {
      await _guard(context, ref, () => UpdatePlanApi(api).cancel(view.plan.id));
      ref.invalidate(updatePlanProvider);
    }
    if (navigator.mounted) navigator.pop();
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
      final busy =
          approval.planId == view.plan.id &&
          (approval.phase == ApprovalPhase.requesting ||
              approval.phase == ApprovalPhase.waiting ||
              approval.phase == ApprovalPhase.consenting);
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
            l10n.updateSheetWaitingPeriod(_hoursSince(view), _waitingHours),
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
                onPressed: () => unawaited(
                  _approveHere(view, waiting && _choice == UpdateChoice.now),
                ),
                child: Text(l10n.updateSheetApproveHere),
              ),
              OutlinedButton(
                key: const Key('update-not-now'),
                onPressed: () => unawaited(_notNow(view)),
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
                onPressed: approval.phase == ApprovalPhase.consenting
                    ? null
                    : () => unawaited(_notNow(view)),
                child: Text(l10n.updateSheetNotNow),
              ),
            ],
          ),
      ]);
    }
    return SingleChildScrollView(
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
          match.advisory.title[language],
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
      if (fixes.isNotEmpty)
        Text(
          l10n.updateSheetFixes(fixes.join(', ')),
          key: const Key('update-sheet-fixes'),
          style: text.bodyMedium,
        ),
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
        Text(
          approval.error == planChangedError
              ? l10n.updateSheetPlanChanged
              : l10n.actionFailed(approval.error ?? ''),
          key: const Key('update-sheet-failed'),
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
    if (!ref.watch(updateDrainingProvider)) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    return Container(
      key: const Key('update-draining-banner'),
      margin: const EdgeInsets.fromLTRB(
        PircSpacing.gutterPhone,
        PircSpacing.stackXs,
        PircSpacing.gutterPhone,
        PircSpacing.stackXs,
      ),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colors['accent.soft'],
        borderRadius: BorderRadius.circular(PircRadius.md),
      ),
      child: Row(
        spacing: 8,
        children: [
          const Icon(Icons.system_update_alt, size: 18),
          Expanded(child: Text(l10n.updateDrainingBanner)),
        ],
      ),
    );
  }
}
