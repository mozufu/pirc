import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pirc_client/pirc_client.dart';

import '../cache/snapshot_reads.dart';
import '../connection/data.dart';
import '../connection/hints.dart';
import '../diagnostics/startup_timings.dart';

/// The user's pots, for names ("From `pot`"); read again on `pots_changed`.
final potsProvider = FutureProvider<List<PotSummary>>((ref) {
  watchHint(ref, 'pots_changed');
  return snapshotRead(
    ref,
    key: SnapshotKeys.pots,
    read: (api) => PotsApi(api).pots(),
  );
});

/// Works the pots opened; read again on `pots_changed`.
final potWorksProvider = FutureProvider<List<PotWork>>((ref) {
  watchHint(ref, 'pots_changed');
  return snapshotRead(
    ref,
    key: SnapshotKeys.potWorks,
    read: (api) => PotsApi(api).works(),
  );
});

/// Pending model approvals; read again on `approvals_changed`.
final pendingApprovalsProvider = FutureProvider<List<ModelApproval>>((ref) {
  watchHint(ref, 'approvals_changed');
  return snapshotRead(
    ref,
    key: SnapshotKeys.pendingApprovals,
    read: (api) => PotsApi(api).approvals(state: 'pending'),
  );
});

/// Pending effect approvals (the gate's cards); read again on
/// `approvals_changed`. List items carry no full arguments: the sheet reads
/// each one.
final pendingEffectApprovalsProvider = FutureProvider<List<EffectApproval>>((
  ref,
) {
  watchHint(ref, 'approvals_changed');
  return snapshotRead(
    ref,
    key: SnapshotKeys.pendingEffectApprovals,
    read: (api) => DecisionsApi(api).effectApprovals(state: 'pending'),
  );
});

/// The confirmations the Gateway itself asks for (a schedule, a calendar
/// change, a memory), of every chat: they put no session in `waiting_input`.
/// Null while the Gateway does not list them. Read again on
/// `proposals_changed`, and on `sessions_changed` because a deleted chat takes
/// its own with it.
final pendingProposalsProvider = FutureProvider<List<PendingProposal>?>((ref) {
  final listed = ref.watch(
    knownCapabilitiesProvider.select(
      (capabilities) => capabilities?.listsPendingProposals ?? false,
    ),
  );
  if (!listed) return null;
  watchHint(ref, 'proposals_changed');
  watchHint(ref, 'sessions_changed');
  return DecisionsApi(requireApi(ref)).pendingProposals();
});

enum WorkFilter { all, needsYou, running, mine, pots }

/// Who started a session, for line 1 of its row.
sealed class WorkSource {
  const WorkSource();
}

class FromUser extends WorkSource {
  const FromUser();
}

class FromPot extends WorkSource {
  const FromPot(this.potName, this.work);
  final String potName;
  final PotWork work;
}

class FromSchedule extends WorkSource {
  const FromSchedule(this.title);
  final String title;
}

/// One row of the Work list: a session, or a pending model approval (it
/// opens the approval sheet).
@immutable
sealed class WorkItem {
  const WorkItem();

  String get title;
  String get workspaceId;
  int get time;
  bool get needsYou;
  String get key;
}

class SessionItem extends WorkItem {
  const SessionItem(
    this.session,
    this.source, {
    this.host,
    this.proposes = false,
  });

  final Session session;
  final WorkSource source;

  /// The node's name, when the session has one.
  final String? host;

  /// A schedule or calendar change its chat proposed waits for the user.
  final bool proposes;

  @override
  String get title => session.name;
  @override
  String get workspaceId => session.workspaceId;
  @override
  int get time => session.updatedAt;
  @override
  bool get needsYou => session.runStatus == 'waiting_input' || proposes;
  @override
  String get key => 'session:${session.id}';

  bool get running => session.runStatus == 'running';
  bool get openedByPot => source is FromPot;
  bool get mine => source is FromUser;
}

class ApprovalItem extends WorkItem {
  const ApprovalItem(this.approval, this.potName);

  final ModelApproval approval;
  final String potName;

  @override
  String get title => approval.workTitle;
  @override
  String get workspaceId => approval.workspaceId;
  @override
  int get time => approval.createdAt;
  @override
  bool get needsYou => true;
  @override
  String get key => 'approval:${approval.id}';
}

/// A pending effect approval: a pot (or a work session it opened) waits
/// for the user before one call. It opens the effect approval sheet.
class EffectApprovalItem extends WorkItem {
  const EffectApprovalItem(
    this.approval,
    this.potName, {
    this.workTitle,
    this.workspace = '',
  });

  final EffectApproval approval;
  final String potName;

  /// The work the call came from, when a work session made it.
  final String? workTitle;

  /// The workspace of that work session; empty for the pot's own call.
  final String workspace;

  @override
  String get title => workTitle ?? approval.target;
  @override
  String get workspaceId => workspace;
  @override
  int get time => approval.createdAt;
  @override
  bool get needsYou => true;
  @override
  String get key => 'effect-approval:${approval.id}';
}

/// A project group: the folder header and its rows.
@immutable
class WorkGroup {
  const WorkGroup({
    required this.workspaceId,
    required this.name,
    required this.items,
    this.standalone = false,
  });

  /// Null for "No project".
  final String? workspaceId;
  final String? name;
  final List<WorkItem> items;

  /// Work without a project, of every host (P90).
  final bool standalone;
}

@immutable
class WorkList {
  const WorkList({required this.groups, required this.needsYou});

  final List<WorkGroup> groups;

  /// The Needs you count (the filter chip and the tab badge).
  final int needsYou;

  bool get isEmpty => groups.isEmpty;
}

/// The `workspaceId` of the group of standalone Work.
const standaloneGroup = 'standalone';

/// Builds the rows of [filter] matching [query], grouped by workspace.
/// Pinned rows first, then the newest; settled rows last. Groups are
/// ordered by their newest row.
WorkList buildWorkList({
  required List<Session> sessions,
  required List<WorkspaceInfo> workspaces,
  required List<PotWork> works,
  required List<PotSummary> pots,
  required List<ModelApproval> approvals,
  List<EffectApproval> effectApprovals = const [],
  List<PendingProposal> proposals = const [],
  WorkFilter filter = WorkFilter.all,
  String query = '',
}) {
  final potNames = {for (final pot in pots) pot.id: pot.name};
  final workBySession = {for (final work in works) work.sessionId: work};
  final workspaceNames = {
    for (final workspace in workspaces) workspace.id: workspace.displayName,
  };
  final standalone = {
    for (final workspace in workspaces)
      if (workspace.standalone) workspace.id,
  };
  final proposing = {
    for (final proposal in proposals)
      if (proposal.kind == 'schedule' || proposal.kind == 'calendar')
        proposal.sessionId,
  };
  final items = <WorkItem>[
    for (final session in sessions)
      SessionItem(
        session,
        switch ((workBySession[session.id], session.origin)) {
          (final PotWork work, _) => FromPot(potNames[work.potId] ?? '', work),
          (null, final SessionOrigin origin) => FromSchedule(origin.title),
          (null, null) => const FromUser(),
        },
        host: session.nodeId,
        proposes: proposing.contains(session.id),
      ),
    for (final approval in approvals)
      if (approval.state == 'pending')
        ApprovalItem(approval, potNames[approval.potId] ?? ''),
    for (final approval in effectApprovals)
      if (approval.pending)
        EffectApprovalItem(
          approval,
          potNames[approval.potId] ?? approval.potName ?? '',
          workTitle: workBySessionTitle(works, approval.sessionId),
          workspace: _sessionWorkspace(sessions, approval.sessionId),
        ),
  ];
  final needsYou = items.where((item) => item.needsYou).length;
  bool keep(WorkItem item) => switch (filter) {
    WorkFilter.all => true,
    WorkFilter.needsYou => item.needsYou,
    WorkFilter.running => item is SessionItem && item.running,
    WorkFilter.mine => item is SessionItem && item.mine,
    WorkFilter.pots =>
      item is ApprovalItem ||
          item is EffectApprovalItem ||
          (item is SessionItem && item.openedByPot),
  };
  final needle = query.trim().toLowerCase();
  bool matches(WorkItem item) {
    if (needle.isEmpty) return true;
    final project = workspaceNames[item.workspaceId] ?? '';
    return item.title.toLowerCase().contains(needle) ||
        project.toLowerCase().contains(needle);
  }

  final byWorkspace = <String?, List<WorkItem>>{};
  for (final item in items.where(keep).where(matches)) {
    // Standalone Work of every host is one group.
    final id = standalone.contains(item.workspaceId)
        ? standaloneGroup
        : workspaceNames.containsKey(item.workspaceId)
        ? item.workspaceId
        : null;
    byWorkspace.putIfAbsent(id, () => []).add(item);
  }
  int rank(WorkItem item) => switch (item) {
    SessionItem(:final session) when session.pinned => 0,
    SessionItem(:final session) when session.settled => 2,
    _ => 1,
  };
  final groups = [
    for (final MapEntry(key: id, value: rows) in byWorkspace.entries)
      WorkGroup(
        workspaceId: id,
        name: id == null ? null : workspaceNames[id],
        standalone: id == standaloneGroup,
        items: rows
          ..sort((a, b) {
            final byRank = rank(a).compareTo(rank(b));
            return byRank != 0 ? byRank : b.time.compareTo(a.time);
          }),
      ),
  ];
  int newest(WorkGroup group) =>
      group.items.map((item) => item.time).fold(0, (a, b) => a > b ? a : b);
  groups.sort((a, b) {
    // Standalone Work is above the projects (P90).
    if (a.standalone != b.standalone) return a.standalone ? -1 : 1;
    // "No project" goes last.
    if ((a.workspaceId == null) != (b.workspaceId == null)) {
      return a.workspaceId == null ? 1 : -1;
    }
    return newest(b).compareTo(newest(a));
  });
  return WorkList(groups: groups, needsYou: needsYou);
}

/// The title of the pot work in [sessionId], if a pot opened it.
String? workBySessionTitle(List<PotWork> works, String? sessionId) {
  if (sessionId == null) return null;
  for (final work in works) {
    if (work.sessionId == sessionId) return work.title;
  }
  return null;
}

String _sessionWorkspace(List<Session> sessions, String? sessionId) {
  if (sessionId == null) return '';
  for (final session in sessions) {
    if (session.id == sessionId) return session.workspaceId;
  }
  return '';
}

final workFilterProvider = NotifierProvider<WorkFilterNotifier, WorkFilter>(
  WorkFilterNotifier.new,
);

class WorkFilterNotifier extends Notifier<WorkFilter> {
  @override
  WorkFilter build() => WorkFilter.all;
  void select(WorkFilter filter) => state = filter;
}

final workQueryProvider = NotifierProvider<WorkQueryNotifier, String>(
  WorkQueryNotifier.new,
);

class WorkQueryNotifier extends Notifier<String> {
  @override
  String build() => '';
  void set(String query) => state = query;
}

/// The Work list as the screen shows it; loading or failed while the
/// sessions are. The other lists are optional: a failure there shows the
/// sessions without names or approvals rather than nothing.
///
/// A hint re-read keeps the previous list available while the next answer
/// loads, so rows and their local state survive the refresh, and keeps the
/// loading flag for a delayed spinner. Loading never carries a stale error,
/// and a failed refresh is an [AsyncError], never a stale list and never
/// loading.
final workListProvider = Provider<AsyncValue<WorkList>>((ref) {
  final sessions = ref.watch(sessionsProvider);
  if (sessions.hasValue) {
    ref
        .read(startupTimingsProvider)
        .mark(
          StartupMetric.workList,
          ref.watch(snapshotAnyStaleProvider(workListKeys))
              ? StartupSource.cached
              : StartupSource.fresh,
        );
  }
  WorkList build(List<Session> sessions) => buildWorkList(
    sessions: sessions,
    workspaces: ref.watch(workspacesProvider).value ?? const [],
    works: ref.watch(potWorksProvider).value ?? const [],
    pots: ref.watch(potsProvider).value ?? const [],
    approvals: ref.watch(pendingApprovalsProvider).value ?? const [],
    effectApprovals:
        ref.watch(pendingEffectApprovalsProvider).value ?? const [],
    proposals: ref.watch(pendingProposalsProvider).value ?? const [],
    filter: ref.watch(workFilterProvider),
    query: ref.watch(workQueryProvider),
  );
  if (sessions.isLoading) {
    if (!sessions.hasValue || sessions.hasError) {
      return const AsyncLoading<WorkList>();
    }
    // Keep the previous rows and expose isLoading until the next answer lands.
    // ignore: invalid_use_of_internal_member
    return AsyncLoading<WorkList>().copyWithPrevious(
      AsyncData(build(sessions.value!)),
    );
  }
  if (sessions.hasError) {
    return AsyncError<WorkList>(sessions.error!, sessions.stackTrace!);
  }
  if (!sessions.hasValue) return const AsyncLoading<WorkList>();
  return AsyncData(build(sessions.value!));
});

/// The Needs you count across all rows, for the tab badge.
final workBadgeProvider = Provider<int>((ref) {
  final sessions = ref.watch(sessionsProvider).value ?? const <Session>[];
  final approvals =
      ref.watch(pendingApprovalsProvider).value ?? const <ModelApproval>[];
  final effects =
      ref.watch(pendingEffectApprovalsProvider).value ??
      const <EffectApproval>[];
  final proposals =
      ref.watch(pendingProposalsProvider).value ?? const <PendingProposal>[];
  final proposing = {
    for (final proposal in proposals)
      if (proposal.kind == 'schedule' || proposal.kind == 'calendar')
        proposal.sessionId,
  };
  return sessions
          .where(
            (s) => s.runStatus == 'waiting_input' || proposing.contains(s.id),
          )
          .length +
      approvals.where((a) => a.state == 'pending').length +
      effects.where((a) => a.pending).length;
});

/// The pot work of a session, if a pot opened it.
final potWorkOfSessionProvider = Provider.family<PotWork?, String>((
  ref,
  sessionId,
) {
  final works = ref.watch(potWorksProvider).value ?? const <PotWork>[];
  for (final work in works) {
    if (work.sessionId == sessionId) return work;
  }
  return null;
});
