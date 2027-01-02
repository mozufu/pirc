import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../config_words.dart';
import '../../l10n/app_localizations.dart';
import '../cache/snapshot_reads.dart';
import '../connection/connection.dart';
import '../connection/data.dart';
import '../diagnostics/shown_error.dart';
import 'host_folders.dart';
import 'new_conversation/standalone.dart';
import 'work_data.dart';
import 'work_list_screen.dart';
import 'project_checks.dart';

/// The `open` value of the Work tab for a project page.
String projectOpen(String workspaceId) => 'project:$workspaceId';

/// The project whose page [open] is, or null when it is something else.
String? projectIdOf(String? open) => open != null && open.startsWith('project:')
    ? open.substring('project:'.length)
    : null;

final _modesProvider = FutureProvider<List<Map<String, Object?>>>(
  (ref) => ModesApi(requireApi(ref)).list(),
);

final _capabilitiesProvider = FutureProvider.autoDispose
    .family<Map<String, Object?>, String>(
      (ref, id) => DirectoryApi(requireApi(ref)).capabilities(id),
    );

final _configProvider = FutureProvider.autoDispose
    .family<Map<String, Object?>, String>(
      (ref, id) => DirectoryApi(requireApi(ref)).projectConfig(id),
    );

/// A project (D4–D6): its conversations, its resources (what its agents may
/// use) and its rules (the project config and its trust). Notes, Board and
/// leaving a project are not built; project files, instructions and the
/// delete preview have no Gateway route since M4 10b.
class ProjectScreen extends ConsumerStatefulWidget {
  const ProjectScreen({
    super.key,
    required this.workspaceId,
    this.showBack = true,
  });

  final String workspaceId;
  final bool showBack;

  @override
  ConsumerState<ProjectScreen> createState() => _ProjectScreenState();
}

class _ProjectScreenState extends ConsumerState<ProjectScreen> {
  ({String text, bool unknown, VoidCallback? retry, String? requestId})?
  _failure;
  bool _removing = false;
  bool _checkingRemove = false;

  bool get _removeLocked =>
      _removing || _checkingRemove || (_failure?.unknown ?? false);

  /// Only reads the project list again; if the project is gone it leaves.
  /// The unknown outcome and its notice stay until a fresh read resolves it.
  Future<void> _checkRemove() async {
    if (!mounted || _checkingRemove || _removing) return;
    setState(() => _checkingRemove = true);
    ref.invalidate(workspacesProvider);
    try {
      final list = await ref.read(workspacesProvider.future);
      if (!mounted) return;
      final stale = ref.read(snapshotStaleProvider(SnapshotKeys.workspaces));
      if (!stale && !list.any((w) => w.id == widget.workspaceId)) {
        setState(() {
          _checkingRemove = false;
          _failure = null;
        });
        context.go('/work');
        return;
      }
      setState(() {
        _checkingRemove = false;
        if (!stale) _failure = null;
      });
    } on Object {
      if (mounted) setState(() => _checkingRemove = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final workspace = ref
        .watch(workspacesProvider)
        .value
        ?.where((w) => w.id == widget.workspaceId)
        .firstOrNull;
    final mode = ref
        .watch(_modesProvider)
        .value
        ?.where((m) => m['id'] == workspace?.mode)
        .firstOrNull;
    final rules = mode?['project_config'] == true;
    final online = ref.watch(
      connectionProvider.select((s) => s.phase == ConnectionPhase.online),
    );
    final loaded =
        workspace != null &&
        !ref.watch(snapshotStaleProvider(SnapshotKeys.workspaces));
    final blockReason = !online
        ? l10n.needsGateway
        : loaded
        ? null
        : l10n.projectStillLoading;
    final connection = ref.watch(
      connectionProvider.select((status) => status.connection),
    );
    final checks = ref.watch(
      knownCapabilitiesProvider.select(
        (capabilities) => capabilities?.supportsRunChecks ?? false,
      ),
    );
    final tabs = [
      Tab(text: l10n.projectConversations),
      Tab(text: l10n.projectResources),
      if (rules) Tab(text: l10n.projectRules),
      if (checks) Tab(text: l10n.projectChecksTab),
    ];
    return DefaultTabController(
      length: tabs.length,
      child: Scaffold(
        appBar: PircTopBar.appBar(
          leading: widget.showBack
              ? IconButton(
                  tooltip: l10n.back,
                  icon: const Icon(LucideIcons.chevronLeft),
                  onPressed: () => context.go('/work'),
                )
              : null,
          title: workspace?.displayName ?? '',
          subtitle: workspace?.nodeId ?? '',
          textScaler: MediaQuery.textScalerOf(context),
          actions: [
            if (workspace != null)
              IconButton(
                key: const ValueKey('project-new-conversation'),
                tooltip: l10n.newConversation,
                icon: const Icon(LucideIcons.squarePen),
                onPressed: () => openNewConversation(
                  context,
                  ref,
                  project: workspace,
                  from: projectOpen(workspace.id),
                ),
              ),
            PircActionMenu<String>(
              tooltip: l10n.moreActions,
              enabled: !_removeLocked,
              items: [
                PircSelectOption(
                  value: 'remove',
                  label: l10n.projectRemove,
                  danger: true,
                  enabled: blockReason == null,
                  subtitle: blockReason,
                ),
              ],
              onSelected: (_) => _remove(workspace),
            ),
          ],
          bottom: TabBar(
            isScrollable: tabs.length > 3,
            tabAlignment: tabs.length > 3 ? TabAlignment.start : null,
            tabs: tabs,
          ),
        ),
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_failure != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: PircInlineNotice(
                  key: const ValueKey('project-error'),
                  tone: _failure!.unknown
                      ? PircInlineNoticeTone.warning
                      : PircInlineNoticeTone.danger,
                  text: _failure!.text,
                  reference: requestReference(context, _failure!.requestId),
                  actionLabel: _failure!.unknown
                      ? l10n.checkStatus
                      : _failure!.retry != null
                      ? l10n.retry
                      : null,
                  actionKey: const ValueKey('project-error-action'),
                  onAction: _failure!.unknown
                      ? (_removing || _checkingRemove ? null : _checkRemove)
                      : (_removing ? null : _failure!.retry),
                ),
              ),
            Expanded(
              child: TabBarView(
                children: [
                  _Conversations(workspaceId: widget.workspaceId),
                  _Resources(workspaceId: widget.workspaceId),
                  if (rules) _Rules(workspaceId: widget.workspaceId),
                  if (checks)
                    ProjectChecksTab(
                      key: ValueKey(
                        projectChecksTabKey(
                          workspaceId: widget.workspaceId,
                          gateway: connection?.gateway,
                          account: connection?.account,
                        ),
                      ),
                      workspaceId: widget.workspaceId,
                      editCheck: _editProjectCheck,
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Removes the project from the lists. Its host must be online to check
  /// that it is idle; offline, the user tries again later.
  Future<void> _remove(WorkspaceInfo? workspace) async {
    if (!mounted || _removeLocked) return;
    final l10n = AppLocalizations.of(context);
    setState(() => _removing = true);
    try {
      final sure = await showPircConfirmSheet(
        context,
        title: l10n.projectRemoveTitle(workspace?.displayName ?? ''),
        message:
            ref.read(knownCapabilitiesProvider)?.freesRemovedProjects ?? false
            ? l10n.projectRemoveFreesBody
            : l10n.projectRemoveBody,
        cancelLabel: l10n.cancel,
        confirmLabel: l10n.projectRemoveConfirm,
        danger: true,
      );
      if (!sure || !mounted) return;
      setState(() => _failure = null);
      try {
        final waiting = await DirectoryApi(
          ref.read(apiProvider)!,
        ).removeWorkspace(widget.workspaceId);
        if (!mounted) return;
        // Its conversations go with it, not under "No project" for a moment.
        ref.invalidate(sessionsProvider);
        ref.invalidate(workspacesProvider);
        PircHaptics.light(context);
        context.go('/work');
        if (waiting) {
          ref.invalidate(nodesProvider);
          showPircToast(context, l10n.projectRemoveWaiting);
        }
      } on PircException catch (error) {
        if (!mounted) return;
        final routed = ref.read(connectionProvider.notifier).report(error);
        if (!mounted) return;
        if (routed) return;
        final offline = error is ApiError && error.code == 'node_offline';
        final switching =
            error is ApiError && error.code == 'workspace_switch_target';
        final unknown = error is TransportException;
        // A whole sentence each: what still runs, or why it stays.
        final told =
            error is ApiError &&
            const {
              'workspace_conversation_running',
              'workspace_terminal_running',
              'workspace_command_running',
              'workspace_changing',
              'workspace_configured',
            }.contains(error.code);
        if (!unknown) PircHaptics.light(context);
        setState(() {
          _failure = (
            text: unknown
                ? l10n.projectRemoveUnknown
                : offline
                ? l10n.projectRemoveOffline
                : switching
                ? l10n.projectRemoveSwitchTarget
                : told
                ? error.message
                : l10n.actionFailed(error.message),
            unknown: unknown,
            retry: () => _remove(workspace),
            requestId: shownRequestId(error),
          );
        });
        ref.invalidate(workspacesProvider);
      }
    } finally {
      if (mounted) setState(() => _removing = false);
    }
  }
}

class _Conversations extends ConsumerWidget {
  const _Conversations({required this.workspaceId});
  final String workspaceId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final list = buildWorkList(
      sessions: ref.watch(sessionsProvider).value ?? const [],
      workspaces: ref.watch(workspacesProvider).value ?? const [],
      works: ref.watch(potWorksProvider).value ?? const [],
      pots: ref.watch(potsProvider).value ?? const [],
      approvals: ref.watch(pendingApprovalsProvider).value ?? const [],
      effectApprovals:
          ref.watch(pendingEffectApprovalsProvider).value ?? const [],
      proposals: ref.watch(pendingProposalsProvider).value ?? const [],
    );
    final items = list.groups
        .where((g) => g.workspaceId == workspaceId)
        .expand((g) => g.items)
        .toList();
    if (items.isEmpty) return Center(child: Text(l10n.emptyWork));
    return ListView(
      children: [
        for (final item in items)
          WorkRow(item: item, from: projectOpen(workspaceId)),
      ],
    );
  }
}

class _Resources extends ConsumerStatefulWidget {
  const _Resources({required this.workspaceId});
  final String workspaceId;

  @override
  ConsumerState<_Resources> createState() => _ResourcesState();
}

class _ResourcesState extends ConsumerState<_Resources> {
  ({String text, bool unknown, String? requestId})? _failure;
  bool _saving = false;
  bool _checking = false;

  bool get _locked => _saving || _checking || (_failure?.unknown ?? false);

  Future<void> _set(String key, bool on) async {
    if (!mounted || _locked) return;
    setState(() {
      _saving = true;
      _failure = null;
    });
    try {
      await DirectoryApi(
        ref.read(apiProvider)!,
      ).setCapabilities(widget.workspaceId, {key: on});
    } on PircException catch (error) {
      if (!mounted) return;
      final routed = ref.read(connectionProvider.notifier).report(error);
      if (!mounted) return;
      if (routed) return;
      final l10n = AppLocalizations.of(context);
      final unknown = error is TransportException;
      setState(() {
        _failure = (
          text: unknown
              ? l10n.projectResourceUnknown
              : l10n.actionFailed(error.message),
          unknown: unknown,
          requestId: shownRequestId(error),
        );
      });
    } finally {
      if (mounted) {
        ref.invalidate(_capabilitiesProvider(widget.workspaceId));
        setState(() => _saving = false);
      }
    }
  }

  /// Only reads the capabilities again; never repeats the failed change.
  /// The unknown outcome and its notice stay until the read succeeds.
  Future<void> _check() async {
    if (!mounted || _checking || _saving) return;
    setState(() => _checking = true);
    ref.invalidate(_capabilitiesProvider(widget.workspaceId));
    try {
      await ref.read(_capabilitiesProvider(widget.workspaceId).future);
      if (!mounted) return;
      setState(() {
        _checking = false;
        _failure = null;
      });
    } on Object {
      if (mounted) setState(() => _checking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final value = ref.watch(_capabilitiesProvider(widget.workspaceId));
    final pending = _saving || _checking;
    final locked = pending || (_failure?.unknown ?? false);
    final content = switch (value) {
      AsyncValue(:final value?) => ListView(
        children: [
          for (final (key, label) in [
            ('memory_search', l10n.capMemorySearch),
            ('remote_recall', l10n.capRemoteRecall),
            ('schedules', l10n.capSchedules),
            ('web_search', l10n.capWebSearch),
          ])
            GroupedSwitchRow(
              key: ValueKey('capability-$key'),
              title: label,
              value: value[key] == true,
              onChanged: locked
                  ? null
                  : (on) {
                      PircHaptics.light(context);
                      unawaited(_set(key, on));
                    },
            ),
        ],
      ),
      AsyncValue(:final error?) when error is! NotConnected => Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextButton(
              onPressed: () =>
                  ref.invalidate(_capabilitiesProvider(widget.workspaceId)),
              child: Text('${l10n.listFailed} ${l10n.retry}'),
            ),
            ...requestIdLines(shownRequestId(error)),
          ],
        ),
      ),
      _ => const Center(child: PircProgress(size: PircProgressSize.block)),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_failure != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: PircInlineNotice(
              key: const ValueKey('project-resources-error'),
              tone: _failure!.unknown
                  ? PircInlineNoticeTone.warning
                  : PircInlineNoticeTone.danger,
              text: _failure!.text,
              reference: requestReference(context, _failure!.requestId),
              actionLabel: _failure!.unknown ? l10n.checkStatus : null,
              actionKey: const ValueKey('project-resources-check'),
              onAction: _failure!.unknown && !pending ? _check : null,
            ),
          ),
        Expanded(child: content),
      ],
    );
  }
}

/// The project config (`.pirc/config.json`): hooks, environment, allowed
/// paths and default model. It runs only once trusted; a changed config
/// must be reviewed again.
class _Rules extends ConsumerStatefulWidget {
  const _Rules({required this.workspaceId});
  final String workspaceId;

  @override
  ConsumerState<_Rules> createState() => _RulesState();
}

class _RulesState extends ConsumerState<_Rules> {
  ({String text, bool unknown, String? requestId})? _failure;
  bool _trusting = false;
  bool _checking = false;

  bool get _locked => _trusting || _checking || (_failure?.unknown ?? false);

  Future<void> trust(String? hash) async {
    if (!mounted || _locked) return;
    setState(() {
      _trusting = true;
      _failure = null;
    });
    try {
      await DirectoryApi(
        ref.read(apiProvider)!,
      ).trustProject(widget.workspaceId, hash: hash);
    } on PircException catch (error) {
      if (!mounted) return;
      final routed = ref.read(connectionProvider.notifier).report(error);
      if (!mounted) return;
      if (routed) return;
      final l10n = AppLocalizations.of(context);
      final conflict = error is ApiError && error.status == 409;
      final unknown = error is TransportException;
      setState(() {
        _failure = (
          text: conflict
              ? l10n.projectConfigChanged
              : unknown
              ? l10n.projectTrustUnknown
              : l10n.actionFailed(error.message),
          unknown: unknown,
          requestId: shownRequestId(error),
        );
      });
    } finally {
      if (mounted) {
        ref.invalidate(_configProvider(widget.workspaceId));
        setState(() => _trusting = false);
      }
    }
  }

  /// Only reads the rules again; never repeats the failed trust change.
  /// The unknown outcome and its notice stay until the read succeeds.
  Future<void> _check() async {
    if (!mounted || _checking || _trusting) return;
    setState(() => _checking = true);
    ref.invalidate(_configProvider(widget.workspaceId));
    try {
      await ref.read(_configProvider(widget.workspaceId).future);
      if (!mounted) return;
      setState(() {
        _checking = false;
        _failure = null;
      });
    } on Object {
      if (mounted) setState(() => _checking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final value = ref.watch(_configProvider(widget.workspaceId));
    final pending = _trusting || _checking;
    final locked = pending || (_failure?.unknown ?? false);
    final content = switch (value) {
      AsyncValue(:final value?) => ListView(
        children: [
          if (value['error'] != null)
            ListTile(
              leading: const Icon(LucideIcons.circleAlert),
              title: Text(l10n.projectConfigInvalid),
              subtitle: Text(
                configProblem(l10n, value['problem']) ?? '${value['error']}',
              ),
            )
          else if (value['empty'] == true)
            ListTile(title: Text(l10n.projectConfigEmpty))
          else ...[
            ListTile(
              leading: Icon(
                value['trusted'] == true
                    ? LucideIcons.shieldCheck
                    : LucideIcons.shieldAlert,
              ),
              title: Text(
                value['trusted'] == true
                    ? l10n.projectTrusted
                    : l10n.projectNotTrusted,
              ),
              trailing: value['trusted'] == true
                  ? TextButton(
                      onPressed: locked ? null : () => trust(null),
                      child: Text(l10n.projectUntrust),
                    )
                  : FilledButton(
                      onPressed: locked
                          ? null
                          : () => trust('${value['hash']}'),
                      child: Text(l10n.projectTrust),
                    ),
            ),
            for (final MapEntry(key: hook, value: list)
                in ((value['hooks'] as Map?) ?? const {}).entries)
              for (final h in (list as List? ?? const []).cast<Map>())
                ListTile(
                  dense: true,
                  leading: const Icon(LucideIcons.terminal, size: 18),
                  title: Text('${h['command']}'),
                  subtitle: Text('$hook'),
                ),
            for (final path in (value['allowedPaths'] as List? ?? const []))
              ListTile(
                dense: true,
                leading: const Icon(LucideIcons.folderOpen, size: 18),
                title: Text('$path'),
              ),
            for (final key in ((value['env'] as Map?) ?? const {}).keys)
              ListTile(
                dense: true,
                leading: const Icon(LucideIcons.variable, size: 18),
                title: Text('$key'),
              ),
          ],
        ],
      ),
      AsyncValue(:final error?) when error is! NotConnected => Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextButton(
              onPressed: () =>
                  ref.invalidate(_configProvider(widget.workspaceId)),
              child: Text(
                error is ApiError && error.code == 'node_offline'
                    ? l10n.panelHostOffline
                    : '${l10n.listFailed} ${l10n.retry}',
              ),
            ),
            ...requestIdLines(shownRequestId(error)),
          ],
        ),
      ),
      _ => const Center(child: PircProgress(size: PircProgressSize.block)),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_failure != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: PircInlineNotice(
              key: const ValueKey('project-rules-error'),
              tone: _failure!.unknown
                  ? PircInlineNoticeTone.warning
                  : PircInlineNoticeTone.danger,
              text: _failure!.text,
              reference: requestReference(context, _failure!.requestId),
              actionLabel: _failure!.unknown ? l10n.checkStatus : null,
              actionKey: const ValueKey('project-rules-check'),
              onAction: _failure!.unknown && !pending ? _check : null,
            ),
          ),
        Expanded(child: content),
      ],
    );
  }
}

/// Opens a project-side form dialog. The one route keeps both the new-project
/// form and the check editor in the shared [PircFormDialog].
Future<T?> _projectForm<T>(BuildContext context, WidgetBuilder builder) =>
    showPircDialog<T>(form: true, context: context, builder: builder);

Future<ProjectCheckEditResult?> _editProjectCheck(
  BuildContext context,
  ProjectCheckEditorRequest request,
) => _projectForm<ProjectCheckEditResult>(
  context,
  (_) => ProjectCheckEditorDialog(request: request),
);

/// "New project": a folder on a connected host.
Future<void> newProject(BuildContext context, WidgetRef ref) async {
  final l10n = AppLocalizations.of(context);
  final created = await _projectForm<WorkspaceInfo>(
    context,
    (_) => const _NewProjectDialog(),
  );
  if (created == null || !context.mounted) return;
  ref.invalidate(workspacesProvider);
  context.go(
    Uri(
      path: '/work',
      queryParameters: {'open': projectOpen(created.id)},
    ).toString(),
  );
  if (context.mounted) {
    showPircToast(context, l10n.projectCreated(created.displayName));
  }
}

class _NewProjectDialog extends ConsumerStatefulWidget {
  const _NewProjectDialog();

  @override
  ConsumerState<_NewProjectDialog> createState() => _NewProjectDialogState();
}

class _NewProjectDialogState extends ConsumerState<_NewProjectDialog> {
  final _name = TextEditingController();
  final _path = TextEditingController();
  String? _node;

  /// A new folder that the host makes, the first choice.
  bool _made = true;
  ShownError? _error;
  bool _busy = false;

  @override
  void dispose() {
    _name.dispose();
    _path.dispose();
    super.dispose();
  }

  Future<void> _create(String node, {required bool made}) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final created = await DirectoryApi(ref.read(apiProvider)!)
          .createWorkspace(
            nodeId: node,
            displayName: _name.text.trim(),
            path: made ? null : _path.text.trim(),
            createFolder: made,
          );
      if (mounted) {
        PircHaptics.light(context);
        Navigator.pop(context, created);
      }
    } on PircException catch (error) {
      if (mounted) {
        PircHaptics.light(context);
        setState(() => _error = ShownError.of(error));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final listing = ref.watch(nodesProvider);
    // A host that is offline cannot take a project, and the chat node never
    // does.
    final nodes = [
      for (final node in listing.value ?? const <NodeInfo>[])
        if (node.online && node.takesProjects) node,
    ];
    // With one host there is nothing to choose.
    final node = nodes.length == 1
        ? nodes.single.id
        : nodes.any((node) => node.id == _node)
        ? _node
        : null;
    final shows = node == null
        ? null
        : ref.watch(hostShowsFoldersProvider(node));
    final makes = shows?.value ?? false;
    final made = makes && _made;
    final ready =
        node != null &&
        !shows!.isLoading &&
        _name.text.trim().isNotEmpty &&
        (made || _path.text.trim().isNotEmpty) &&
        !_busy;
    return PircFormDialog(
      key: const ValueKey('project-form'),
      title: l10n.projectNew,
      cancelLabel: l10n.cancel,
      saveLabel: l10n.projectCreate,
      cancelKey: const ValueKey('project-cancel'),
      saveKey: const Key('project-create'),
      onCancel: () => Navigator.pop(context),
      onSave: ready ? () => _create(node, made: made) : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: PircSpacing.stackMd,
        children: [
          if (listing.hasValue && nodes.isEmpty)
            PircInlineNotice(
              key: const ValueKey('project-no-host'),
              tone: PircInlineNoticeTone.info,
              text: l10n.projectNoHost,
            )
          else if (nodes.length == 1)
            Text(
              l10n.projectOnHost(nodes.single.id),
              key: const ValueKey('project-on-host'),
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: colors['text.muted']),
            )
          else
            PircSelectFormField<String>(
              key: const Key('project-host'),
              initialValue: _node,
              hint: l10n.projectHost,
              semanticLabel: l10n.projectHost,
              options: [
                for (final node in nodes)
                  PircSelectOption(value: node.id, label: node.id),
              ],
              onChanged: (v) => setState(() => _node = v),
            ),
          TextField(
            contextMenuBuilder: pircTextMenu,
            key: const Key('project-name'),
            controller: _name,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(labelText: l10n.projectName),
          ),
          if (makes)
            Material(
              type: MaterialType.transparency,
              borderRadius: BorderRadius.circular(PircRadius.md),
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  RadioRow(
                    key: const ValueKey('project-folder-made'),
                    title: l10n.projectFolderMade,
                    subtitle: l10n.projectFolderMadeBody,
                    selected: made,
                    onTap: () => setState(() => _made = true),
                  ),
                  RadioRow(
                    key: const ValueKey('project-folder-own'),
                    title: l10n.projectFolderOwn,
                    subtitle: l10n.projectFolderOwnBody,
                    selected: !made,
                    onTap: () => setState(() => _made = false),
                  ),
                ],
              ),
            ),
          if (!made && !(shows?.isLoading ?? false))
            HostPathField(
              fieldKey: const Key('project-path'),
              controller: _path,
              nodeId: node,
              label: l10n.projectPath,
              hint: '~/code/project',
              forProject: true,
              onChanged: () => setState(() {}),
            ),
          if (_error != null)
            Semantics(
              liveRegion: true,
              child: Text(
                _error!.text,
                key: const ValueKey('project-error'),
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(color: colors['status.danger']),
              ),
            ),
          ...requestIdLines(_error?.requestId),
        ],
      ),
    );
  }
}
