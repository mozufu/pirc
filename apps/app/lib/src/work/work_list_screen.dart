import 'package:flutter/material.dart' hide DrawerButton;
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../diagnostics/shown_error.dart';
import '../known_text.dart';
import '../cache/snapshot_reads.dart';
import '../connection/connection.dart';
import '../connection/data.dart';
import '../connection/hints.dart';
import '../format.dart';
import '../list_ui.dart';
import '../search_scaffold.dart';
import '../chat/decision_sheet.dart';
import '../chat/effect_sheet.dart';
import '../settings/trash_page.dart';
import '../shell/app_drawer.dart';
import 'not_sent.dart';
import 'project_screen.dart';
import 'work_data.dart';
import 'work_side.dart';
import '../updates/update_banner.dart';
import '../updates/update_sheet.dart';

/// The Work tab's list (E2–E4): filters, search, rows grouped by project.
class WorkListScreen extends ConsumerStatefulWidget {
  const WorkListScreen({super.key, this.openId, this.onNew});

  /// The open session, highlighted where the list stays visible.
  final String? openId;

  /// Starts a new conversation (step 6); hidden when null.
  final VoidCallback? onNew;

  @override
  ConsumerState<WorkListScreen> createState() => _WorkListScreenState();
}

class _WorkListScreenState extends ConsumerState<WorkListScreen> {
  final _scroll = ScrollController(debugLabel: 'work list');
  WorkFilter? _savedFilter;
  double? _savedOffset;
  bool _suppressNewRows = true;
  bool _hasLoadedOnce = false;
  WorkList? _lastList;
  AppConnectionState? _lastConnection;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _onSearchStart() {
    if (_savedFilter != null || _savedOffset != null) return;
    _savedFilter = ref.read(workFilterProvider);
    _savedOffset = _scroll.hasClients ? _scroll.offset : 0;
  }

  void _onSearchReset() {
    final filter = _savedFilter;
    final offset = _savedOffset;
    _savedFilter = null;
    _savedOffset = null;
    if (filter != null) {
      ref.read(workFilterProvider.notifier).select(filter);
    }
    if (offset != null) _restoreScroll(offset, 0);
  }

  void _restoreScroll(double offset, int attempt) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (!_scroll.hasClients) {
        if (attempt < 2) _restoreScroll(offset, attempt + 1);
        return;
      }
      final max = _scroll.position.maxScrollExtent;
      _scroll.jumpTo(offset.clamp(0.0, max));
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    final filter = ref.watch(workFilterProvider);
    final query = ref.watch(workQueryProvider);
    final list = ref.watch(workListProvider);
    final connection = ref.watch(appConnectionStateProvider);
    final needsYou = list.value?.needsYou ?? 0;
    final note = switch (filter) {
      WorkFilter.needsYou => l10n.noteNeedsYou,
      WorkFilter.mine => l10n.noteMine,
      WorkFilter.pots => l10n.notePots,
      _ => null,
    };
    if (_lastConnection != connection) {
      if (connection != AppConnectionState.online) _suppressNewRows = true;
      _lastConnection = connection;
    }
    final value = list.value;
    final error = list.hasError ? list.error : null;
    final suppressNewRows =
        _suppressNewRows || connection != AppConnectionState.online;
    if (!identical(value, _lastList)) {
      _lastList = value;
      if (connection == AppConnectionState.online) _suppressNewRows = false;
    }
    if (value != null || (error != null && error is! NotConnected)) {
      _hasLoadedOnce = true;
    }

    final String stateKey;
    final Widget content;
    if (value != null) {
      final empty = value.isEmpty;
      stateKey = empty ? 'empty' : 'content';
      content = Stack(
        fit: StackFit.expand,
        children: [
          _Groups(
            list: value,
            openId: widget.openId,
            empty: filter == WorkFilter.all ? l10n.emptyWork : l10n.emptyFilter,
            scroll: _scroll,
            animateNewItems: !suppressNewRows,
            filterSignature: '${filter.name}|$query',
          ),
          if (list.isLoading)
            const IgnorePointer(
              child: Center(
                child: PircDelayedProgress(
                  key: ValueKey('work-refresh-progress'),
                ),
              ),
            ),
        ],
      );
    } else if (!list.isLoading && error != null && error is! NotConnected) {
      stateKey = 'error';
      content = PircListError(
        error: error,
        onRetry: () => ref.invalidate(sessionsProvider),
      );
    } else if (!_hasLoadedOnce) {
      stateKey = 'skeleton';
      content = const PircListSkeleton(kind: PircListSkeletonKind.work);
    } else {
      stateKey = 'loading';
      content = const Center(child: PircDelayedProgress());
    }

    return PircSearchScaffold(
      leading: const DrawerButton(),
      title: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(l10n.tabWork, style: text.titleSmall),
          Text(l10n.workSubtitle, style: text.labelSmall),
        ],
      ),
      actions: [
        IconButton(
          tooltip: l10n.projectNew,
          icon: const Icon(LucideIcons.folderPlus),
          onPressed: () => newProject(context, ref),
        ),
        if (widget.onNew != null)
          IconButton(
            tooltip: l10n.newConversation,
            icon: const Icon(LucideIcons.squarePen),
            onPressed: widget.onNew,
          ),
      ],
      hint: l10n.searchWork,
      query: query,
      onQueryChanged: ref.read(workQueryProvider.notifier).set,
      onSearchStart: _onSearchStart,
      onSearchReset: _onSearchReset,
      top: const [UpdateBanner(), UpdateDrainingBanner()],
      filters: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FilterChips<WorkFilter>(
            selected: filter,
            revealSelected: true,
            onSelected: ref.read(workFilterProvider.notifier).select,
            items: [
              FilterChipItem(WorkFilter.all, l10n.filterAll),
              FilterChipItem(
                WorkFilter.needsYou,
                l10n.filterNeedsYou,
                count: needsYou,
              ),
              FilterChipItem(WorkFilter.running, l10n.filterRunning),
              FilterChipItem(WorkFilter.mine, l10n.filterMine),
              FilterChipItem(WorkFilter.pots, l10n.filterPots),
            ],
          ),
          if (note != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                PircSpacing.gutterPhone,
                0,
                PircSpacing.gutterPhone,
                PircSpacing.stackSm,
              ),
              child: Text(note, style: text.bodySmall),
            ),
        ],
      ),
      content: PircListStateSwitcher(stateKey: stateKey, child: content),
    );
  }
}

class _Groups extends StatelessWidget {
  const _Groups({
    required this.list,
    required this.empty,
    required this.scroll,
    required this.animateNewItems,
    required this.filterSignature,
    this.openId,
  });

  final WorkList list;
  final String empty;
  final ScrollController scroll;
  final bool animateNewItems;
  final String filterSignature;
  final String? openId;

  @override
  Widget build(BuildContext context) {
    if (list.isEmpty) return PircListEmpty(empty);
    final rows = <PircListRow>[
      for (final group in list.groups) ...[
        PircListRow(
          'group:${group.workspaceId ?? ''}',
          (context) => _GroupHeader(group: group),
        ),
        for (final item in group.items)
          PircListRow(
            item.key,
            (context) => WorkRow(
              key: ValueKey(item.key),
              item: item,
              selected: item is SessionItem && item.session.id == openId,
            ),
          ),
      ],
    ];
    return PircAnimatedList(
      key: const ValueKey('work-list'),
      controller: scroll,
      rows: rows,
      filterSignature: filterSignature,
      animateNewItems: animateNewItems,
      padding: const EdgeInsets.only(bottom: PircSpacing.stackXl),
    );
  }
}

class _GroupHeader extends StatelessWidget {
  const _GroupHeader({required this.group});
  final WorkGroup group;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    final colors = PircColorTokens.of(context);
    final id = group.workspaceId;
    return Semantics(
      header: true,
      // Default G: a tap on a project header opens the project page.
      child: InkWell(
        // Standalone Work has no page of its own.
        onTap: id == null || group.standalone
            ? null
            : () => context.go(
                Uri(
                  path: '/work',
                  queryParameters: {'open': projectOpen(id)},
                ).toString(),
              ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            PircSpacing.gutterPhone,
            PircSpacing.stackSm,
            PircSpacing.gutterPhone,
            PircSpacing.stackXs,
          ),
          child: LayoutBuilder(
            builder: (context, constraints) => Row(
              children: [
                Icon(
                  group.standalone ? LucideIcons.folderDot : LucideIcons.folder,
                  size: PircSize.iconInline,
                  color: colors['text.muted'],
                ),
                const SizedBox(width: PircSpacing.stackSm),
                Expanded(
                  child: Text(
                    group.standalone
                        ? l10n.workStandalone
                        : group.name ?? l10n.noProject,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: text.labelMedium,
                  ),
                ),
                const SizedBox(width: PircSpacing.stackSm),
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: constraints.maxWidth * 0.4,
                  ),
                  child: Text(
                    l10n.groupCount(group.items.length),
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.end,
                    style: text.labelMedium?.copyWith(
                      fontWeight: FontWeight.w400,
                      letterSpacing: 0,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// One Work row: line 1 the name, who started it and the time; line 2 the
/// host and the state, with a symbol and text.
class WorkRow extends ConsumerStatefulWidget {
  const WorkRow({
    super.key,
    required this.item,
    this.selected = false,
    this.from,
  });

  final WorkItem item;

  /// The Work item Back returns to from the opened conversation.
  final String? from;
  final bool selected;

  @override
  ConsumerState<WorkRow> createState() => _WorkRowState();
}

class _WorkRowState extends ConsumerState<WorkRow> {
  WorkActionFailure? _failure;
  bool _opening = false;
  bool _checking = false;

  bool get _actionsLocked =>
      _opening || _checking || (_failure?.unknown ?? false);

  Future<void> _actions() async {
    final item = widget.item;
    if (item is! SessionItem || !mounted || _actionsLocked) return;
    setState(() {
      _opening = true;
      _failure = null;
    });
    final failure = await showWorkRowActions(context, ref, item.session);
    if (!mounted) return;
    setState(() {
      _opening = false;
      if (failure != null) _failure = failure;
    });
  }

  /// Only reads the work list again; never repeats the failed change. The
  /// unknown outcome and its notice stay until a fresh read resolves them.
  Future<void> _checkStatus() async {
    if (!mounted || _checking || _opening) return;
    setState(() => _checking = true);
    ref.invalidate(sessionsProvider);
    try {
      await ref.read(sessionsProvider.future);
      if (!mounted) return;
      final stale = ref.read(snapshotStaleProvider(SnapshotKeys.sessions));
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
    final warning = colors['text.warning'];
    final secondary = colors['text.secondary'];
    final item = widget.item;
    final selected = widget.selected;
    // A pending approval that comes from a saved list may already have been
    // answered or have run out: it is not opened until the Gateway's own
    // list confirms it, and the row says so.
    final waiting =
        (item is ApprovalItem &&
            ref.watch(snapshotStaleProvider(SnapshotKeys.pendingApprovals))) ||
        (item is EffectApprovalItem &&
            ref.watch(
              snapshotStaleProvider(SnapshotKeys.pendingEffectApprovals),
            ));
    final (String source, List<InlineSpan> state) = switch (item) {
      SessionItem(:final session, source: final source) => (
        switch (source) {
          FromPot(:final potName) => l10n.fromPot(potName),
          FromSchedule(:final title) => title,
          FromUser() => l10n.fromYou,
        },
        _sessionState(context, session, item.host),
      ),
      EffectApprovalItem(:final approval) => (
        l10n.fromPot(item.potName),
        [
          if (waiting)
            TextSpan(text: l10n.savedStateWaiting)
          else
            TextSpan(
              text: l10n.effectWaiting(
                '${approval.op} · ${effectClassWords(l10n, approval.effectClass)}',
              ),
              style: TextStyle(color: warning),
            ),
        ],
      ),
      ApprovalItem(:final approval) => (
        l10n.fromPot(item.potName),
        [
          if (waiting)
            TextSpan(text: l10n.savedStateWaiting)
          else
            TextSpan(
              text: l10n.approvalWaiting(approval.model),
              style: TextStyle(color: warning),
            ),
        ],
      ),
    };
    // A message typed here that did not go out: the draft is in the
    // conversation.
    final notSent =
        item is SessionItem &&
        ref.watch(
          notSentProvider.select((m) => m.containsKey(item.session.id)),
        );
    final unread = item is SessionItem && item.session.unread;
    final settled = item is SessionItem && item.session.settled;
    final pinned = item is SessionItem && item.session.pinned;
    final content = Container(
      constraints: const BoxConstraints(minHeight: 64),
      padding: const EdgeInsets.symmetric(
        horizontal: PircSpacing.gutterPhone,
        vertical: PircSpacing.stackSm,
      ),
      child: Opacity(
        opacity: settled ? 0.6 : 1,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Expanded(
                  child: Text.rich(
                    TextSpan(
                      children: [
                        if (pinned)
                          WidgetSpan(
                            alignment: PlaceholderAlignment.middle,
                            child: Padding(
                              padding: const EdgeInsets.only(right: 4),
                              child: Icon(
                                LucideIcons.pin,
                                size: 14,
                                color: secondary,
                                semanticLabel: l10n.pinned,
                              ),
                            ),
                          ),
                        TextSpan(
                          text: item is SessionItem
                              ? sessionTitle(l10n, item.title)
                              : item.title,
                          style: TextStyle(
                            fontSize: PircType.titleList.size,
                            height:
                                PircType.titleList.lineHeight! /
                                PircType.titleList.size,
                            fontWeight: unread
                                ? FontWeight.w600
                                : FontWeight.w500,
                            color: colors['text.primary'],
                          ),
                        ),
                        TextSpan(
                          text: '  $source',
                          style: TextStyle(
                            fontSize: PircType.caption.size,
                            height:
                                PircType.caption.lineHeight! /
                                PircType.caption.size,
                            color: colors['text.muted'],
                          ),
                        ),
                      ],
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: PircSpacing.stackSm),
                Text(
                  listTime(context, item.time, now: ref.read(clockProvider)()),
                  maxLines: 1,
                  softWrap: false,
                  style: TextStyle(
                    fontSize: PircType.captionSmall.size,
                    height:
                        PircType.captionSmall.lineHeight! /
                        PircType.captionSmall.size,
                    color: colors['text.muted'],
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 2),
            Row(
              spacing: PircSpacing.stackSm,
              children: [
                Expanded(
                  child: Text.rich(
                    TextSpan(
                      children: [
                        if (notSent) ...[
                          TextSpan(
                            text: l10n.rowNotSent,
                            style: TextStyle(color: warning),
                          ),
                          const TextSpan(text: ' · '),
                        ],
                        ...state,
                      ],
                      style: TextStyle(
                        fontSize: PircType.bodySmall.size,
                        height:
                            PircType.bodySmall.lineHeight! /
                            PircType.bodySmall.size,
                        color: secondary,
                      ),
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (item.needsYou) NeedsYouIcon(l10n.needsYouPill),
              ],
            ),
          ],
        ),
      ),
    );
    final row = PircAttentionFlash(
      active: item.needsYou,
      color: selected ? colors['fill.active'] : null,
      child: content,
    );
    if (item is ApprovalItem) {
      return MergeSemantics(
        child: InkWell(
          onTap: waiting
              ? null
              : () => showApprovalSheet(context, item.approval.id),
          child: row,
        ),
      );
    }
    if (item is EffectApprovalItem) {
      return MergeSemantics(
        child: InkWell(
          key: ValueKey('work-effect-${item.approval.id}'),
          onTap: waiting
              ? null
              : () => showEffectApprovalSheet(context, item.approval.id),
          child: row,
        ),
      );
    }
    if (item is! SessionItem) return MergeSemantics(child: row);
    final locked = _actionsLocked;
    void actions() => _actions();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          selected: selected,
          customSemanticsActions: locked
              ? const {}
              : {CustomSemanticsAction(label: l10n.moreActions): actions},
          child: InkWell(
            onTap: () =>
                openWorkSession(context, ref, item.session, from: widget.from),
            onLongPress: actions,
            onSecondaryTap: actions,
            child: row,
          ),
        ),
        if (_failure != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: PircInlineNotice(
              key: ValueKey('work-row-error-${item.session.id}'),
              tone: _failure!.unknown
                  ? PircInlineNoticeTone.warning
                  : PircInlineNoticeTone.danger,
              text: _failure!.message,
              reference: requestReference(context, _failure!.requestId),
              actionLabel: _failure!.unknown ? l10n.checkStatus : null,
              actionKey: ValueKey('work-row-check-${item.session.id}'),
              onAction: _failure!.unknown && !_opening && !_checking
                  ? _checkStatus
                  : null,
            ),
          ),
      ],
    );
  }

  static List<InlineSpan> _sessionState(
    BuildContext context,
    Session session,
    String? host,
  ) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final warning = colors['text.warning'];
    final (
      Widget? symbol,
      String label,
      Color? color,
    ) = switch (session.runStatus) {
      'waiting_input' => (null, l10n.stateWaiting, warning),
      'running' => (const StateDot(DotState.running), l10n.stateRunning, null),
      'queued' => (
        Icon(LucideIcons.clock, size: 12, color: colors['text.secondary']),
        l10n.stateQueued,
        null,
      ),
      'stopping' => (
        const StateDot(DotState.waiting),
        l10n.stateStopping,
        null,
      ),
      _ => (
        const StateDot(DotState.idle),
        session.settled ? l10n.stateSettled : l10n.stateIdle,
        null,
      ),
    };
    return [
      if (host != null && host.isNotEmpty) TextSpan(text: '$host · '),
      if (symbol != null)
        WidgetSpan(alignment: PlaceholderAlignment.middle, child: symbol),
      TextSpan(
        text: symbol == null ? label : ' $label',
        style: color == null ? null : TextStyle(color: color),
      ),
    ];
  }
}

/// Opens [session] and clears its unread mark on every device.
///
/// [from] is the Work item Back returns to (a project page), if any.
void openWorkSession(
  BuildContext context,
  WidgetRef ref,
  Session session, {
  String? from,
}) {
  context.go(workLocation(session.id, from: from));
  final api = ref.read(apiProvider);
  if (session.unread && api != null) {
    SessionsApi(api).markRead(session.id).ignore();
  }
}

/// Why a work row action did not finish.
@immutable
class WorkActionFailure {
  const WorkActionFailure({
    required this.message,
    required this.unknown,
    this.requestId,
  });
  final String message;
  final String? requestId;
  final bool unknown;
}

/// Rename, pin, settle and delete. Returns a failure for the row to show in
/// place; null when it succeeded or fatal routing took over.
Future<WorkActionFailure?> showWorkRowActions(
  BuildContext context,
  WidgetRef ref,
  Session session,
) async {
  final l10n = AppLocalizations.of(context);
  final choice = await showPircSheet<String>(
    context,
    showCloseButton: false,
    contentPadding: const EdgeInsets.all(PircSpacing.stackSm),
    builder: (context) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PircOptionRow(
          icon: LucideIcons.pencil,
          label: l10n.actionRename,
          onTap: () => Navigator.pop(context, 'rename'),
        ),
        PircOptionRow(
          icon: session.pinned ? LucideIcons.pinOff : LucideIcons.pin,
          label: session.pinned ? l10n.actionUnpin : l10n.actionPin,
          onTap: () => Navigator.pop(context, 'pin'),
        ),
        PircOptionRow(
          icon: session.settled ? LucideIcons.rotateCcw : LucideIcons.check,
          label: session.settled ? l10n.actionUnsettle : l10n.actionSettle,
          onTap: () => Navigator.pop(context, 'settle'),
        ),
        PircOptionRow(
          icon: LucideIcons.trash2,
          label: l10n.actionDelete,
          danger: true,
          onTap: () => Navigator.pop(context, 'delete'),
        ),
      ],
    ),
  );
  if (choice == null || !context.mounted) return null;
  final api = ref.read(apiProvider);
  if (api == null) return null;
  final sessions = SessionsApi(api);
  Future<WorkActionFailure?> run(Future<void> Function() action) async {
    try {
      await action();
      if (!context.mounted) return null;
      ref.invalidate(sessionsProvider);
      return null;
    } on PircException catch (error) {
      if (!context.mounted) return null;
      final routed = ref.read(connectionProvider.notifier).report(error);
      if (!context.mounted) return null;
      if (routed) return null;
      final unknown = error is TransportException;
      ref.invalidate(sessionsProvider);
      return WorkActionFailure(
        message: unknown
            ? l10n.workActionUnknown
            : l10n.actionFailed(error.message),
        unknown: unknown,
        requestId: shownRequestId(error),
      );
    }
  }

  switch (choice) {
    case 'rename':
      final name = await _askName(context, session.name);
      if (name == null || !context.mounted) return null;
      return run(() => sessions.update(session.id, name: name));
    case 'pin':
      return run(() => sessions.update(session.id, pinned: !session.pinned));
    case 'settle':
      return run(() => sessions.update(session.id, settled: !session.settled));
    case 'delete':
      final trash = ref.read(knownCapabilitiesProvider)?.keepsTrash ?? false;
      // A scheduled run in it ends with it (P86).
      final running =
          session.origin != null &&
          const {'running', 'waiting_input'}.contains(session.runStatus);
      final standalone = (ref.read(workspacesProvider).value ?? const []).any(
        (workspace) =>
            workspace.id == session.workspaceId && workspace.standalone,
      );
      final folder = ValueNotifier(false);
      final sure = await showPircConfirmSheet(
        context,
        title: l10n.deleteWorkTitle,
        message: switch ((trash, running)) {
          (true, true) => l10n.deleteWorkTrashRunBody,
          (true, false) => l10n.deleteWorkTrashBody,
          (false, true) => l10n.deleteWorkRunBody,
          (false, false) => l10n.deleteWorkBody,
        },
        cancelLabel: l10n.cancel,
        confirmLabel: l10n.delete,
        danger: true,
        child: trash && standalone ? WorkFolderRow(folder) : null,
      );
      if (!sure || !context.mounted) return null;
      return run(() async {
        await sessions.delete(session.id, removeFolder: folder.value);
        if (trash && context.mounted) {
          showPircToast(context, l10n.trashMoved(session.name));
        }
      });
  }
  return null;
}

Future<String?> _askName(BuildContext context, String current) =>
    showPircDialog<String>(
      context: context,
      builder: (context) => _RenameDialog(current: current),
    ).then(
      (name) => name == null || name.isEmpty || name == current ? null : name,
    );

class _RenameDialog extends StatefulWidget {
  const _RenameDialog({required this.current});
  final String current;

  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<_RenameDialog> {
  late final _controller = TextEditingController(text: widget.current);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AlertDialog(
      title: Text(l10n.actionRename),
      content: TextField(
        contextMenuBuilder: pircTextMenu,
        key: const Key('rename-field'),
        controller: _controller,
        autofocus: true,
        maxLength: 200,
        onSubmitted: (value) => Navigator.pop(context, value.trim()),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _controller.text.trim()),
          child: Text(l10n.save),
        ),
      ],
    );
  }
}
