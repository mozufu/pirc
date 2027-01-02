import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../../l10n/app_localizations.dart';
import '../../connection/data.dart';
import '../../diagnostics/shown_error.dart';
import '../composer/takeover.dart';
import '../host_folders.dart';
import '../session_controller.dart';
import 'environment_controller.dart';

/// The banner while a transition is open (D12/D13): its steps; the
/// composer keeps the draft and sends nothing meanwhile.
class EnvironmentBanner extends ConsumerWidget {
  const EnvironmentBanner({super.key, required this.sessionId});
  final String sessionId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final env = ref.watch(environmentProvider(sessionId));
    final step = env.step;
    if (env.active == null && step == null) {
      return const PircStatusBannerSlot(child: null);
    }
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final actions = ref.read(environmentProvider(sessionId).notifier);
    Future<bool> takeover(String action, String name) =>
        confirmTakeover(context, name, confirmLabel: action);
    final steps = [
      (TransitionStep.stopping, l10n.transitionStopping),
      (TransitionStep.confirmingRevocation, l10n.transitionRevoking),
      (TransitionStep.preparingTarget, l10n.transitionPreparing),
      (TransitionStep.switched, l10n.transitionSwitched),
    ];
    final current = switch (step) {
      TransitionStep.needsAcknowledgement || TransitionStep.blocked => 1,
      TransitionStep.needsAuthority || TransitionStep.uncertain => 0,
      final s => steps.indexWhere((e) => e.$1 == s).clamp(0, 3),
    };
    final ended =
        step == TransitionStep.cancelled || step == TransitionStep.switched;
    final showSteps =
        !ended &&
        step != TransitionStep.cancelling &&
        step != TransitionStep.reviewRequired;
    final blocked =
        env.sourceOffline && !ended ||
        step == TransitionStep.needsAcknowledgement ||
        step == TransitionStep.blocked ||
        step == TransitionStep.needsAuthority ||
        step == TransitionStep.reviewRequired ||
        step == TransitionStep.uncertain;
    final unproven = step == TransitionStep.switched && env.accessUnproven;
    final kind = env.error != null
        ? PircStatusBannerKind.danger
        : blocked || unproven
        ? PircStatusBannerKind.warning
        : step == TransitionStep.cancelled
        ? PircStatusBannerKind.normal
        : PircStatusBannerKind.info;
    final Widget? icon = env.error != null
        ? Icon(Icons.error_outline, color: colors['status.danger'])
        : blocked || unproven
        ? Icon(Icons.warning_amber_rounded, color: colors['text.warning'])
        : ended
        ? null
        : PircProgress(
            size: PircProgressSize.inline,
            color: colors['accent.onSoft'],
          );
    final host =
        ((env.environment?['binding'] as Map?)?['execution'] as Map?)?['nodeId']
            as String? ??
        '—';
    final details = <Widget>[
      if (showSteps)
        for (final (i, (_, label)) in steps.indexed)
          Padding(
            padding: EdgeInsets.only(bottom: i == steps.length - 1 ? 0 : 2),
            child: Row(
              children: [
                StateDot(
                  i < current
                      ? DotState.done
                      : i == current
                      ? DotState.running
                      : DotState.idle,
                ),
                const SizedBox(width: PircSpacing.stackSm),
                Expanded(child: Text(label)),
              ],
            ),
          ),
      if (step == TransitionStep.cancelling)
        Text(l10n.transitionCancelling(host))
      else if (env.sourceOffline && !ended)
        Text(l10n.transitionSourceOffline),
      if (step == TransitionStep.cancelling && env.cancelWaitsForWork)
        Text(l10n.transitionBlocked),
      if (step == TransitionStep.needsAcknowledgement) ...[
        Text(l10n.transitionNeedsAck),
        ..._items(l10n, env.revocation, all: true),
      ],
      if (step == TransitionStep.blocked) ...[
        Text(l10n.transitionBlocked),
        ..._items(l10n, env.revocation, all: false),
      ],
      if (step == TransitionStep.needsAuthority)
        Text(l10n.transitionNeedsAuthority),
      if (step == TransitionStep.reviewRequired)
        Text(l10n.transitionReviewRequired),
      if (step == TransitionStep.uncertain) Text(l10n.transitionUncertain),
      if (step == TransitionStep.switched) Text(l10n.transitionNothingStarted),
      if (unproven) Text(l10n.transitionAccessUnproven),
      if (env.error != null) Text(transitionError(l10n, env.error!)),
      ...requestIdLines(env.errorId),
    ];
    // Each action takes control first when this device does not have it.
    final bannerActions = <Widget>[
      if (env.transitioning && step != TransitionStep.cancelling) ...[
        if (step == TransitionStep.needsAcknowledgement)
          FilledButton(
            onPressed: env.busy
                ? null
                : () => actions.acknowledge(
                    confirm: (name) =>
                        takeover(l10n.transitionAcknowledge, name),
                  ),
            child: Text(l10n.transitionAcknowledge),
          ),
        if (step == TransitionStep.needsAuthority)
          FilledButton(
            onPressed: env.busy
                ? null
                : () => actions.reauthorize(
                    confirm: (name) =>
                        takeover(l10n.transitionReauthorize, name),
                  ),
            child: Text(l10n.transitionReauthorize),
          ),
        TextButton(
          onPressed: env.busy
              ? null
              : () => actions.cancel(
                  confirm: (name) => takeover(l10n.transitionCancel, name),
                ),
          child: Text(l10n.transitionCancel),
        ),
      ],
    ];
    return PircStatusBannerSlot(
      child: PircStatusBanner(
        key: const Key('environment-banner'),
        kind: kind,
        icon: icon,
        title: switch (step) {
          TransitionStep.cancelled => l10n.transitionCancelled,
          TransitionStep.switched => l10n.transitionSwitched,
          _ => l10n.transitionTitle,
        },
        actions: bannerActions,
        child: details.isEmpty
            ? null
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: details,
              ),
      ),
    );
  }

  /// What a confirmation covers ([all]), or what still runs.
  static List<Widget> _items(
    AppLocalizations l10n,
    Map<String, Object?>? revocation, {
    required bool all,
  }) {
    final items = (revocation?['items'] as List? ?? const [])
        .cast<Map>()
        .where((i) => all || i['acknowledgeable'] != true)
        .toList();
    if (items.isEmpty) return const [];
    final counts = <(String, String?), int>{};
    for (final item in items) {
      final what = switch (item['kind']) {
        'browser' => l10n.transitionItemBrowser,
        'host_command' => l10n.transitionItemHostCommand,
        'host_terminal' => l10n.transitionItemHostTerminal,
        'terminal' => l10n.transitionItemTerminal,
        'sandbox_launch' => l10n.transitionItemSandbox,
        'native_proxy' => l10n.transitionItemProxy,
        'platform_containment' => l10n.transitionItemContainment,
        'legacy_history' => l10n.transitionItemLegacy,
        _ => l10n.transitionItemUnattributed,
      };
      final why = switch (item['reason']) {
        'observer_lost' => l10n.transitionWhyUnwatched,
        'stop_unconfirmed' => l10n.transitionWhyUnconfirmed,
        'unresolved' => l10n.transitionWhyRunning,
        'host_effects_may_survive' => l10n.transitionWhyEffects,
        _ => null,
      };
      counts.update((what, why), (n) => n + 1, ifAbsent: () => 1);
    }
    return [
      if (all)
        Text(
          l10n.transitionAckAll(
            (revocation?['itemsTotal'] as num?)?.toInt() ?? items.length,
          ),
        ),
      for (final MapEntry(key: (what, why), value: count) in counts.entries)
        Text(
          why == null
              ? '• ${l10n.transitionItem(what, count)}'
              : '• ${l10n.transitionItemWhy(what, count, why)}',
        ),
    ];
  }
}

/// One sentence for a transition error code; a code is never shown as is.
String transitionError(AppLocalizations l10n, String code) => switch (code) {
  'plan_changed' ||
  'preview_stale' ||
  'stale_transition_target' ||
  'stale_environment' => l10n.transitionPlanChanged,
  'lost_control' => l10n.transitionErrorControl,
  'node_offline' ||
  'node_unavailable' ||
  'node_unavailable_or_unsupported' => l10n.envBlockedNode,
  'revocation_digest_changed' => l10n.transitionErrorChangedList,
  'revocation_unconfirmed' => l10n.transitionErrorUnproven,
  'transition_installed' => l10n.transitionErrorFinished,
  'transition_released' => l10n.transitionErrorCancelled,
  'transition_draining' => l10n.transitionErrorStopping,
  'transition_outcome_unknown' => l10n.transitionUncertain,
  'operation_authority_missing' ||
  'operation_authority_superseded' ||
  'operation_authority_revoked' ||
  'operation_authority_expired' => l10n.transitionNeedsAuthority,
  _ => l10n.transitionErrorOther,
};

/// The workspace sheet (D10): host, folders with their rights, and
/// "Switch host…".
Future<void> showWorkspaceSheet(
  BuildContext context,
  WidgetRef ref,
  String sessionId,
) => showPircSheet<void>(
  context,
  showCloseButton: false,
  builder: (_) => _WorkspaceSheet(sessionId: sessionId),
);

final _grantsProvider = FutureProvider.autoDispose
    .family<Map<String, Object?>, String>((ref, sessionId) {
      // Read again when an answer may have added a folder, and when a message
      // has started the work that has it.
      ref.watch(
        sessionControllerProvider(sessionId).select((view) {
          final state = view.state;
          return (
            state?.run?.id,
            state?.interactions.where((one) => one.status == 'answered').length,
          );
        }),
      );
      return EnvironmentApi(requireApi(ref), sessionId).grants();
    });

/// What standalone Work may open: its own folder, and the ones that were
/// added. A tap leads to where one is added.
class OwnFolderNote extends ConsumerWidget {
  const OwnFolderNote({super.key, required this.sessionId});

  final String sessionId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final access = ref
        .watch(_grantsProvider(sessionId))
        .value?['effectiveAccess'];
    final added = [
      for (final grant
          in ((access as Map?)?['grants'] as List? ?? const []).cast<Map>())
        if (grant['effective'] != 'deny') grant,
    ].length;
    return Center(
      child: TextButton.icon(
        key: const ValueKey('own-folder-note'),
        onPressed: () => showWorkspaceSheet(context, ref, sessionId),
        style: TextButton.styleFrom(
          foregroundColor: PircColorTokens.of(context)['text.muted'],
        ),
        icon: const Icon(LucideIcons.folderDot, size: PircSize.iconInline),
        label: Text(
          added == 0 ? l10n.workOwnFolder : l10n.workOwnFolderAnd(added),
        ),
      ),
    );
  }
}

class _WorkspaceSheet extends ConsumerWidget {
  const _WorkspaceSheet({required this.sessionId});
  final String sessionId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final env = ref.watch(environmentProvider(sessionId));
    final binding = (env.environment?['binding'] as Map?)?['execution'] as Map?;
    final workspaceId =
        binding?['workspaceId'] as String? ??
        ref.watch(
          sessionControllerProvider(
            sessionId,
          ).select((view) => view.state?.session.workspaceId),
        );
    final workspaces = ref.watch(workspacesProvider).value ?? const [];
    final current = workspaces.where((w) => w.id == workspaceId).firstOrNull;
    final standalone = current?.standalone ?? false;
    final grants = ref.watch(_grantsProvider(sessionId));
    final controls = ref.watch(
      sessionControllerProvider(
        sessionId,
      ).select((view) => view.control == ControlState.mine),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListTile(
          leading: const Icon(LucideIcons.server),
          title: Text(current?.nodeId ?? binding?['nodeId'] as String? ?? '—'),
          subtitle: Text(
            standalone
                ? l10n.workStandalone
                : current?.displayName ?? workspaceId ?? '',
          ),
        ),
        if (env.transitioning) ListTile(title: Text(l10n.transitionTitle)),
        ListTile(
          title: Text(l10n.envFolders),
          subtitle: standalone ? Text(l10n.workOwnFolderNote) : null,
        ),
        ...switch (grants) {
          AsyncValue(:final value?) => [
            for (final g
                in ((value['effectiveAccess'] as Map?)?['grants'] as List? ??
                        const [])
                    .cast<Map>())
              ListTile(
                dense: true,
                leading: Icon(switch (g['effective']) {
                  'write' => LucideIcons.pencil,
                  'deny' => LucideIcons.ban,
                  _ => LucideIcons.eye,
                }, size: 18),
                title: Text('${g['path']}'),
                subtitle: Text(switch (g['effective']) {
                  'write' => l10n.envWrite,
                  'deny' => l10n.envDeny,
                  _ when g['workspaceStaysWritable'] == true =>
                    l10n.envReadAroundWorkspace,
                  _ => l10n.envRead,
                }),
                trailing: controls
                    ? TextButton(
                        onPressed: () async {
                          await ref
                              .read(environmentProvider(sessionId).notifier)
                              .revokeGrant('${g['grantId']}');
                          ref.invalidate(_grantsProvider(sessionId));
                        },
                        child: Text(l10n.envRevoke),
                      )
                    : null,
              ),
            if ((value['effectiveAccess'] as Map?)?['appliesNextMessage'] ==
                true)
              ListTile(
                key: const ValueKey('grants-waiting'),
                dense: true,
                leading: const Icon(LucideIcons.clock, size: 18),
                title: Text(
                  l10n.envFolderNextWaiting,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: PircColorTokens.of(context)['text.muted'],
                  ),
                ),
              ),
            if (value['grantsEnabled'] == true && controls)
              ListTile(
                leading: const Icon(LucideIcons.plus, size: 18),
                title: Text(l10n.envAddFolder),
                onTap: () async {
                  final added = await showPircDialog<bool>(
                    form: true,
                    context: context,
                    builder: (_) => _GrantDialog(
                      sessionId: sessionId,
                      nodeId: current?.nodeId ?? binding?['nodeId'] as String?,
                      fromHome: value['grantsFrom'] == 'home',
                    ),
                  );
                  if (!(added ?? false)) return;
                  ref.invalidate(_grantsProvider(sessionId));
                },
              ),
          ],
          AsyncValue(:final error?) when error is! NotConnected => [
            ListTile(
              title: Text(l10n.listFailed),
              subtitle: shownRequestId(error) == null
                  ? null
                  : RequestIdText(shownRequestId(error)),
            ),
          ],
          _ => [
            const Center(child: PircProgress(size: PircProgressSize.block)),
          ],
        },
        // Standalone Work stays on its host, where its folder is.
        if (!standalone) ...[
          const Divider(),
          ListTile(
            leading: const Icon(LucideIcons.arrowLeftRight),
            title: Text(l10n.envSwitch),
            enabled: controls && !env.transitioning,
            onTap: () async {
              final target = await showPircDialog<WorkspaceInfo>(
                context: context,
                builder: (dialog) => SimpleDialog(
                  title: Text(l10n.envSwitchTo),
                  children: [
                    for (final w in workspaces)
                      if (w.id != workspaceId && !w.standalone)
                        SimpleDialogOption(
                          onPressed: () => Navigator.pop(dialog, w),
                          child: Text('${w.displayName} · ${w.nodeId}'),
                        ),
                  ],
                ),
              );
              if (target == null || !context.mounted) return;
              await showPircSheet<void>(
                context,
                useRootNavigator: true,
                title: l10n.envPreviewTitle(target.displayName),
                builder: (_) =>
                    _PreviewDialog(sessionId: sessionId, target: target),
              );
              if (context.mounted) Navigator.pop(context);
            },
          ),
        ],
      ],
    );
  }
}

class _GrantDialog extends ConsumerStatefulWidget {
  const _GrantDialog({
    required this.sessionId,
    required this.nodeId,
    required this.fromHome,
  });

  final String sessionId;
  final String? nodeId;

  /// Folders come from the home folder, so only what can be given is chosen.
  final bool fromHome;

  @override
  ConsumerState<_GrantDialog> createState() => _GrantDialogState();
}

class _GrantDialogState extends ConsumerState<_GrantDialog> {
  final _path = TextEditingController();
  String _access = 'read';
  ShownError? _error;
  bool _busy = false;

  @override
  void dispose() {
    _path.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref
          .read(environmentProvider(widget.sessionId).notifier)
          .addGrant(_path.text.trim(), _access);
      if (!mounted) return;
      PircHaptics.light(context);
      Navigator.pop(context, true);
    } on PircException catch (error) {
      if (!mounted) return;
      setState(() => _error = ShownError.of(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final small = Theme.of(context).textTheme.bodySmall;
    return PircFormDialog(
      key: const ValueKey('grant-form'),
      title: l10n.envAddFolder,
      cancelLabel: l10n.cancel,
      saveLabel: l10n.save,
      cancelKey: const ValueKey('grant-cancel'),
      saveKey: const ValueKey('grant-save'),
      onCancel: () => Navigator.pop(context),
      onSave: _path.text.trim().isEmpty || _busy ? null : _save,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: PircSpacing.stackMd,
        children: [
          HostPathField(
            fieldKey: const Key('grant-path'),
            controller: _path,
            nodeId: widget.nodeId,
            label: l10n.envFolderPath,
            forProject: widget.fromHome,
            onChanged: () => setState(() {}),
          ),
          PircSelectField<String>(
            key: const Key('grant-access'),
            value: _access,
            options: [
              PircSelectOption(value: 'read', label: l10n.envRead),
              PircSelectOption(value: 'write', label: l10n.envWrite),
              PircSelectOption(value: 'deny', label: l10n.envDeny),
            ],
            onChanged: (v) => setState(() => _access = v),
          ),
          Text(
            _access == 'deny' ? l10n.envFolderDenyStops : l10n.envFolderNext,
            style: small?.copyWith(color: colors['text.muted']),
          ),
          if (_error case final error?)
            Semantics(
              liveRegion: true,
              child: Text(
                error.text,
                key: const ValueKey('grant-error'),
                style: small?.copyWith(color: colors['status.danger']),
              ),
            ),
          ...requestIdLines(_error?.requestId),
        ],
      ),
    );
  }
}

/// The preview (D11): what stops, what stays, what the target lacks.
/// Cancel changes nothing; Confirm starts the transition.
class _PreviewDialog extends ConsumerStatefulWidget {
  const _PreviewDialog({required this.sessionId, required this.target});
  final String sessionId;
  final WorkspaceInfo target;

  @override
  ConsumerState<_PreviewDialog> createState() => _PreviewDialogState();
}

class _PreviewDialogState extends ConsumerState<_PreviewDialog> {
  Map<String, Object?>? _preview;
  ShownError? _error;
  bool _confirming = false;
  bool _refused = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final env = ref.read(environmentProvider(widget.sessionId));
    final binding = ExpectedBinding.maybe(env.environment?['binding']);
    final api = ref.read(apiProvider);
    if (binding == null || api == null) {
      setState(() => _error = const ShownError('stale_environment'));
      return;
    }
    try {
      final preview = await EnvironmentApi(api, widget.sessionId).preview(
        operationId: 'switch-${randomId()}',
        targetWorkspaceId: widget.target.id,
        binding: binding,
      );
      if (mounted) setState(() => _preview = preview);
    } on PircException catch (error) {
      if (mounted) {
        setState(
          () => _error = ShownError.of(
            error,
            error is ApiError ? error.code : error.message,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final preview = _preview;
    final blocked = (preview?['blockedBy'] as List? ?? const []).cast<String>();
    final canConfirm = preview?['canConfirm'] == true;
    final env = ref.watch(environmentProvider(widget.sessionId));
    final envError = env.error;
    final observation =
        (preview?['resourcePreflight'] as Map?)?['observation'] as Map?;
    final unobserved =
        (observation?['unobservedRecords'] as num?)?.toInt() ?? 0;
    return PircConfirmSheet(
      cancelLabel: l10n.cancel,
      confirmLabel: l10n.envConfirm,
      confirmKey: const Key('confirm-switch'),
      onCancel: () => Navigator.pop(context),
      onConfirm: canConfirm && !_confirming
          ? () async {
              setState(() {
                _confirming = true;
                _refused = false;
              });
              final ok = await ref
                  .read(environmentProvider(widget.sessionId).notifier)
                  .confirm(preview!);
              if (!context.mounted) return;
              PircHaptics.light(context);
              if (ok) {
                Navigator.pop(context);
              } else {
                setState(() {
                  _confirming = false;
                  _refused = true;
                });
              }
            }
          : null,
      child: preview == null && _error == null
          ? const Center(
              heightFactor: 2,
              child: PircProgress(size: PircProgressSize.block),
            )
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(l10n.envPreviewStops),
                const SizedBox(height: 4),
                Text(l10n.envPreviewStays),
                const SizedBox(height: 8),
                for (final reason in blocked)
                  Text('• ${_reason(l10n, reason)}'),
                if (unobserved > 0) Text(l10n.envPreviewUnobserved(unobserved)),
                if (_error != null) Text(transitionError(l10n, _error!.text)),
                ...requestIdLines(_error?.requestId),
                if (envError != null && _refused)
                  Text(transitionError(l10n, envError)),
                if (envError != null && _refused)
                  ...requestIdLines(env.errorId),
              ],
            ),
    );
  }

  static String _reason(AppLocalizations l10n, String reason) =>
      switch (reason) {
        'cross_node_handoff_not_available' => l10n.envBlockedCrossNode,
        'source_has_pending_work' => l10n.envBlockedPendingWork,
        'coordinator_not_available' ||
        'resource_preflight_required' ||
        'node_unavailable_or_unsupported' => l10n.envBlockedNode,
        'environment_unchanged' => l10n.envBlockedUnchanged,
        'resource_unavailable' => l10n.envBlockedResource,
        'source_already_fenced' => l10n.envBlockedUnderWay,
        'resource_overlap_requires_review' => l10n.envBlockedOverlap,
        'node_policy_mismatch' => l10n.envBlockedPolicy,
        'mode_unavailable' => l10n.envBlockedMode,
        'target_installation_unavailable' => l10n.envBlockedTarget,
        'revocation_unconfirmed' => l10n.transitionErrorUnproven,
        'preview_stale' => l10n.transitionPlanChanged,
        _ => l10n.envBlockedOther,
      };
}
