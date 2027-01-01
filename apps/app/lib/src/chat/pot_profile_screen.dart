import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../activity/activity_data.dart';
import '../activity/activity_kinds.dart';
import '../activity/activity_words.dart';
import '../activity/activity_screen.dart';
import '../connection/connection.dart';
import '../connection/data.dart';
import '../connection/hints.dart';
import '../diagnostics/shown_error.dart';
import '../format.dart';
import '../work/work_data.dart';
import 'chat_data.dart';
import 'chat_list_screen.dart';
import 'pot_avatar_adapter.dart';
import 'pot_conversation_screen.dart';
import 'pot_draft.dart';
import 'pot_form.dart';
import 'pot_pause.dart';
import 'thread_cards.dart';
import 'thread_data.dart';

/// How many activity rows the profile shows.
const profileActivityRows = 5;

/// A pot's newest activity rows; read again on `activity_changed`.
final potActivityProvider = FutureProvider.autoDispose
    .family<List<ActivityEntry>, String>((ref, id) async {
      watchHint(ref, 'activity_changed');
      final page = await ActivityApi(
        requireApi(ref),
      ).activity(potId: id, limit: profileActivityRows);
      return page.entries.take(profileActivityRows).toList();
    });

/// A pot's own notes. The Gateway tells of a note written or forgotten
/// with `pots_changed` (`memory_changed` is the assistant's memory).
final potMemoryProvider = FutureProvider.autoDispose.family<PotMemory, String>((
  ref,
  id,
) {
  watchHint(ref, 'pots_changed');
  return PotsApi(requireApi(ref)).memory(id);
});

/// A pot's profile (E12): the header with its state, Message / Pause or
/// Resume / Hand over / Activity, what it is responsible for, what it may
/// do, its recent activity and its memory. Settings (E24) is at the top
/// right. It sits in the Chat tab's side pane (`side=profile`).
class PotProfileScreen extends ConsumerWidget {
  const PotProfileScreen({
    super.key,
    required this.potId,
    required this.onClose,
    this.closeIcon = false,
  });

  final String potId;
  final VoidCallback onClose;

  /// An ✕ instead of Back (the right column at 1200 and wider).
  final bool closeIcon;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final value = ref.watch(potProvider(potId));
    final pot = value.value;
    final Widget body;
    if (pot == null) {
      body = value.hasError
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                spacing: 8,
                children: [
                  Text(l10n.listFailed),
                  ...requestIdLines(shownRequestId(value.error)),
                  OutlinedButton(
                    onPressed: () => ref.invalidate(potProvider(potId)),
                    child: Text(l10n.retry),
                  ),
                ],
              ),
            )
          : const Center(child: PircProgress(size: PircProgressSize.block));
    } else {
      body = SingleChildScrollView(
        key: const ValueKey('profile-scroll'),
        padding: const EdgeInsets.only(bottom: 24),
        child: _ProfileBody(pot: pot),
      );
    }
    return Scaffold(
      key: const ValueKey('pot-profile'),
      backgroundColor: colors['surface.grouped'],
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            PircTopBar(
              leading: IconButton(
                tooltip: closeIcon ? l10n.close : l10n.back,
                color: colors['text.secondary'],
                onPressed: onClose,
                icon: Icon(
                  closeIcon ? LucideIcons.x : LucideIcons.chevronLeft,
                  size: PircSize.iconBar,
                ),
              ),
              actions: [
                TextButton(
                  key: const ValueKey('profile-settings'),
                  onPressed: () => context.go(potSettingsLocation(potId)),
                  style: TextButton.styleFrom(
                    foregroundColor: colors['text.primary'],
                    minimumSize: const Size(0, 36),
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    shape: const StadiumBorder(),
                    textStyle: Theme.of(context).textTheme.labelLarge?.copyWith(
                      fontSize: PircType.buttonSmall.size,
                    ),
                  ),
                  child: Text(l10n.settings),
                ),
              ],
            ),
            Expanded(child: body),
          ],
        ),
      ),
    );
  }
}

class _ProfileBody extends ConsumerStatefulWidget {
  const _ProfileBody({required this.pot});
  final Pot pot;

  @override
  ConsumerState<_ProfileBody> createState() => _ProfileBodyState();
}

class _ProfileBodyState extends ConsumerState<_ProfileBody> {
  PotResumeFailure? _resumeFailure;
  bool _resuming = false;
  bool _resumeChecking = false;

  bool get _resumeBlocked =>
      _resuming || _resumeChecking || (_resumeFailure?.unknown ?? false);

  Future<void> _resume() async {
    if (!mounted || _resumeBlocked) return;
    setState(() {
      _resuming = true;
      _resumeFailure = null;
    });
    final failure = await resumePot(context, ref, widget.pot.id);
    if (!mounted) return;
    setState(() {
      _resuming = false;
      if (failure != null) _resumeFailure = failure;
    });
  }

  /// Only checks the pot's current state; never resumes it again. The unknown
  /// resume and its notice stay until a read succeeds.
  Future<void> _checkResume() async {
    if (!mounted || _resumeChecking) return;
    setState(() => _resumeChecking = true);
    ref.invalidate(potProvider(widget.pot.id));
    ref.invalidate(potsProvider);
    try {
      await ref.read(potProvider(widget.pot.id).future);
      if (!mounted) return;
      setState(() => _resumeFailure = null);
    } on PircException {
      // Keep the unknown resume and Check status available for another read.
    } finally {
      if (mounted) setState(() => _resumeChecking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final pot = widget.pot;
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final summary = potById(ref, pot.id);
    final paused = pot.state == 'paused';
    final archived = pot.state == 'archived';
    final hosts = [
      for (final thread
          in ref.watch(threadsProvider).value ?? const <PotThread>[])
        if (thread.isGroup && thread.hostPotId == pot.id) thread,
    ].length;
    final status = summary?.status ?? pot.status;
    final chips = [
      if (paused)
        ProfileChip(l10n.potPaused, dot: 'status.warning')
      else if (archived)
        ProfileChip(l10n.potProfileArchived)
      else if (status == 'working')
        ProfileChip(
          l10n.potWorking,
          dot: 'status.success',
          labelColor: 'text.success',
        )
      else if (status == 'unavailable')
        ProfileChip(l10n.potUnavailable, dot: 'text.faint'),
      switch (pot.permissions.reach) {
        'observe' => ProfileChip(
          l10n.potHeaderObserve,
          dot: paused ? null : 'accent.default',
          labelColor: paused ? null : 'accent.pressed',
        ),
        'work' => ProfileChip(l10n.potHeaderWork),
        _ => ProfileChip(l10n.potHeaderAnswer),
      },
      if (hosts > 0) ProfileChip(l10n.potHostsGroups(hosts)),
    ];
    final actions = [
      ProfileAction(
        icon: LucideIcons.messageCircle,
        label: l10n.potActionMessage,
        onTap: () => context.go(chatLocation(potChatKey(pot.id))),
      ),
      if (!archived)
        ProfileAction(
          icon: paused ? LucideIcons.play : LucideIcons.pause,
          label: paused ? l10n.potActionResume : l10n.potActionPause,
          onTap: paused
              ? (_resumeBlocked ? null : _resume)
              : () => showPotPauseSheet(context, pot.id),
        ),
      if (!archived)
        ProfileAction(
          icon: LucideIcons.arrowRightLeft,
          label: l10n.potActionHandOver,
          onTap: () => context.go(chatLocation(handoverNewKey(pot.id))),
        ),
      ProfileAction(
        icon: LucideIcons.clock,
        label: l10n.potActionActivity,
        onTap: () => context.go(potActivityLocation(pot.id)),
      ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ProfileHeader(
          avatar: PircPaneAnchor(
            potId: pot.id,
            role: PircPaneAnchorRole.profile,
            child: PotAvatarView(
              potId: pot.id,
              name: pot.name,
              avatarColor: pot.profile.avatarColor,
              appearance: pot.profile.appearance,
              surface: PotSurface.profile,
              size: AvatarSize.lg,
              image: watchAvatarImage(ref, pot.profile.avatarImage),
              facts: PotAvatarFacts(
                state: pot.state,
                status: pot.status,
                needsYou: pot.needsYou,
              ),
              background: colors['surface.grouped'],
              excludeSemantics: true,
            ),
          ),
          name: pot.name,
          intro: pot.work.intro,
          chips: chips,
          actions: actions,
        ),
        if (_resumeFailure != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: PircInlineNotice(
              key: const ValueKey('profile-resume-error'),
              tone: _resumeFailure!.unknown
                  ? PircInlineNoticeTone.warning
                  : PircInlineNoticeTone.danger,
              text: _resumeFailure!.message,
              reference: requestReference(context, _resumeFailure!.requestId),
              actionLabel: _resumeFailure!.unknown
                  ? l10n.checkStatus
                  : l10n.retry,
              actionKey: const ValueKey('profile-resume-action'),
              onAction: _resumeFailure!.unknown
                  ? (_resumeChecking ? null : _checkResume)
                  : (_resuming ? null : _resume),
            ),
          ),
        if (paused)
          Container(
            key: const ValueKey('profile-paused'),
            margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: colors['status.warningSoft'],
              borderRadius: BorderRadius.circular(PircRadius.md),
            ),
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: '${l10n.potPausedBannerTitle} ',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  TextSpan(text: l10n.potPausedBannerText),
                ],
              ),
              style: TextStyle(
                fontSize: PircType.meta.size,
                height: 20 / PircType.meta.size,
                color: colors['text.warning'],
              ),
            ),
          ),
        GroupLabel(l10n.potGroupResponsibilities),
        if (pot.work.responsibilities.isEmpty)
          GroupNote(l10n.potProfileNoResponsibilities)
        else
          GroupedList(
            children: [
              for (final r in pot.work.responsibilities)
                GroupedRow(
                  title: r.title,
                  subtitle: r.detail,
                  wrapSubtitle: true,
                ),
            ],
          ),
        GroupLabel(l10n.potProfileMayDo),
        GroupedList(
          key: const ValueKey('profile-may-do'),
          children: _mayDo(context, ref, pot),
        ),
        _ActivitySection(pot: pot),
        _MemorySection(pot: pot),
      ],
    );
  }

  /// The permissions in plain words, one row each.
  static List<Widget> _mayDo(BuildContext context, WidgetRef ref, Pot pot) {
    final l10n = AppLocalizations.of(context);
    final p = pot.permissions;
    final separator = l10n.potListSeparator;
    final pots = ref.watch(potsProvider).value ?? const <PotSummary>[];
    final workspaces =
        ref.watch(workspacesProvider).value ?? const <WorkspaceInfo>[];
    final sessions = ref.watch(sessionsProvider).value ?? const <Session>[];
    String potName(String id) =>
        pots.where((x) => x.id == id).firstOrNull?.name ?? id;
    String workspaceName(String id) =>
        workspaces.where((w) => w.id == id).firstOrNull?.displayName ?? id;
    String dm(String rule, List<String> ids) => switch (rule) {
      'off' => l10n.potDmOff,
      'selected' =>
        ids.isEmpty
            ? l10n.potProfileObserveNothing
            : ids.map(potName).join(separator),
      _ => l10n.potDmAll,
    };
    final observed = [
      for (final scope in p.observe)
        switch (scope.kind) {
          'calendar' => l10n.potObserveCalendar,
          'schedules' => l10n.potObserveSchedules,
          'session' =>
            sessions.where((s) => s.id == scope.ref).firstOrNull?.name ??
                scope.ref,
          _ => workspaceName(scope.ref),
        },
    ];
    final money = p.budgetMoneyMonthMicros;
    final tokens = p.budgetTokensDay;
    final interval = pot.autonomy.intervalS;
    Widget row(String key, String title, String value) => GroupedRow(
      key: ValueKey('may-do-$key'),
      title: title,
      subtitle: value,
      wrapSubtitle: true,
    );
    return [
      row('reach', reachLabel(l10n, p.reach), switch (p.reach) {
        'observe' => l10n.potReachObserveDetail,
        'work' => l10n.potReachWorkDetail(pot.name),
        _ => l10n.potReachAnswerDetail,
      }),
      if (p.reach != 'answer')
        row(
          'observe',
          l10n.potGroupObserve,
          observed.isEmpty
              ? l10n.potProfileObserveNothing
              : observed.join(separator),
        ),
      row('dm-send', l10n.potGroupDmSend, dm(p.dm.send, p.dm.sendTo)),
      row(
        'dm-receive',
        l10n.potGroupDmReceive,
        dm(p.dm.receive, p.dm.receiveFrom),
      ),
      if (p.reach == 'work') ...[
        row(
          'places',
          l10n.potProfileWorkPlaces,
          p.workLocations.isEmpty
              ? l10n.potProfileNoPlaces
              : [
                  for (final location in p.workLocations)
                    l10n.potProfilePlace(
                      workspaceName(location.workspaceId),
                      location.access == 'write'
                          ? l10n.potAccessWrite
                          : l10n.potAccessRead,
                    ),
                ].join(separator),
        ),
        row(
          'works',
          l10n.potMaxWorks,
          l10n.potMaxWorksValue(p.maxConcurrentWorks),
        ),
      ],
      row(
        'budget',
        l10n.potGroupBudget,
        p.noLimits
            ? l10n.potNoBudget
            : [
                if (money != null) l10n.potProfileMoneyMonth(dollars(money)),
                if (tokens != null)
                  l10n.potProfileTokensDay(grouped(context, tokens)),
              ].join(' · '),
      ),
      row(
        'review',
        l10n.potGroupReview,
        interval == null
            ? l10n.potReviewOff
            : reviewIntervalText(l10n, interval),
      ),
    ];
  }
}

/// A title row like `c-gl` with a button at its right ("See all").
class _LabelRow extends StatelessWidget {
  const _LabelRow({required this.text, this.action});
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(right: 16),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Expanded(child: GroupLabel(text)),
        ?action,
      ],
    ),
  );
}

TextButton _smallButton(
  BuildContext context, {
  Key? key,
  required String label,
  required VoidCallback? onPressed,
  Color? color,
}) {
  final colors = PircColorTokens.of(context);
  return TextButton(
    key: key,
    onPressed: onPressed,
    style: TextButton.styleFrom(
      foregroundColor: color ?? colors['accent.pressed'],
      minimumSize: const Size(0, 32),
      padding: const EdgeInsets.symmetric(horizontal: 10),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      shape: const StadiumBorder(),
      textStyle: Theme.of(
        context,
      ).textTheme.labelLarge?.copyWith(fontSize: PircType.buttonCompact.size),
    ),
    child: Text(label),
  );
}

/// The pot's five newest activity rows and "See all" (the Activity tab
/// filtered to it).
class _ActivitySection extends ConsumerWidget {
  const _ActivitySection({required this.pot});
  final Pot pot;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final entries = ref.watch(potActivityProvider(pot.id));
    final summary = potById(ref, pot.id);
    final now = ref.watch(clockProvider)();
    final pots = ref.watch(potsProvider).value ?? const <PotSummary>[];
    final rows = entries.value ?? const <ActivityEntry>[];
    final works = watchPotWorks(ref);
    final threads = ref.watch(threadsProvider).value ?? const <PotThread>[];
    String? target(ActivityEntry entry) =>
        activityTarget(l10n, entry, pots: pots, works: works, threads: threads);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _LabelRow(
          text: l10n.potProfileActivity,
          action: _smallButton(
            context,
            key: const ValueKey('profile-see-all'),
            label: l10n.potProfileSeeAll,
            onPressed: () => context.go(potActivityLocation(pot.id)),
          ),
        ),
        if (entries.hasError && rows.isEmpty)
          GroupNote(
            l10n.listFailed,
            reference: requestReference(context, shownRequestId(entries.error)),
            error: true,
          )
        else if (entries.isLoading && rows.isEmpty)
          const SizedBox(height: 56)
        else if (rows.isEmpty)
          GroupNote(l10n.potProfileNoActivity)
        else
          GroupedList(
            key: const ValueKey('profile-activity'),
            children: [
              for (final entry in rows)
                LogRow(
                  key: ValueKey('activity-${entry.id}'),
                  avatar: summary != null
                      ? PotAvatar(
                          pot: summary,
                          size: AvatarSize.sm,
                          surface: PotSurface.history,
                        )
                      : Avatar(
                          name: entry.potName,
                          color: entry.potAvatarColor,
                          size: AvatarSize.sm,
                        ),
                  who: summary?.name ?? entry.potName,
                  target: target(entry),
                  time: listTime(context, entry.at, now: now),
                  tag: LogTag(
                    activityKindLabel(l10n, entry.kind),
                    tone: activityKindTone(entry.kind),
                  ),
                  quote: entry.summary.isEmpty
                      ? null
                      : activitySummary(context, entry),
                  onTap: switch (activityOpenOf(entry, threads, pots: pots)) {
                    final open? => () => openActivity(context, open),
                    null => null,
                  },
                ),
            ],
          ),
      ],
    );
  }
}

/// A note's origin in words: what started the run that wrote it.
String noteOrigin(AppLocalizations l10n, String origin) => switch (origin) {
  'user' => l10n.potNoteOriginUser,
  'pot' => l10n.potNoteOriginPot,
  'event' => l10n.potNoteOriginEvent,
  'self' => l10n.potNoteOriginSelf,
  'system' => l10n.potNoteOriginSystem,
  _ => l10n.potNoteOriginUnknown,
};

/// The pot's own notes. Each shows where it came from, the trust it was
/// written at and when, and offers Promote or Unpromote, Edit and Forget.
/// Only promoted notes are in the pot's prompt; an external trust is a
/// neutral fact (P42).
class _MemorySection extends ConsumerStatefulWidget {
  const _MemorySection({required this.pot});
  final Pot pot;

  @override
  ConsumerState<_MemorySection> createState() => _MemorySectionState();
}

class _MemorySectionState extends ConsumerState<_MemorySection> {
  /// Notes with a change in flight; their buttons wait.
  final _busy = <String>{};

  /// Notes whose state is being read again after an unknown change.
  final _checking = <String>{};

  /// The last failure on a note, shown on that note; [unknown] is a sent
  /// change whose result is not known yet.
  final _failures =
      <String, ({String text, bool unknown, String? requestId})>{};

  Future<void> _change(
    PotNote note,
    Future<void> Function(PotsApi pots) send,
  ) async {
    if (!mounted) return;
    final api = ref.read(apiProvider);
    if (api == null) return;
    if (_busy.contains(note.id) ||
        _checking.contains(note.id) ||
        (_failures[note.id]?.unknown ?? false)) {
      return;
    }
    final l10n = AppLocalizations.of(context);
    setState(() {
      _busy.add(note.id);
      _failures.remove(note.id);
    });
    try {
      await send(PotsApi(api));
    } on PircException catch (error) {
      if (!mounted) return;
      final routed = ref.read(connectionProvider.notifier).report(error);
      if (!mounted) return;
      if (routed) return;
      final conflict =
          error is ApiError &&
          error.status == 409 &&
          error.code == 'revision_conflict';
      final unknown = error is TransportException;
      final text = conflict
          ? l10n.potNoteConflict
          : unknown
          ? l10n.potNoteUpdateUnknown
          : l10n.actionFailed(error.message);
      setState(
        () => _failures[note.id] = (
          text: text,
          unknown: unknown,
          requestId: shownRequestId(error),
        ),
      );
      // The note's current state is read again after a refusal or an
      // unknown outcome; the failed change is never sent again here.
    } finally {
      if (mounted) {
        setState(() => _busy.remove(note.id));
        ref.invalidate(potMemoryProvider(widget.pot.id));
      }
    }
  }

  /// Only reads the notes again; never changes them. The unknown change and
  /// its notice stay until a read succeeds.
  Future<void> _checkNote(String id) async {
    if (!mounted || _checking.contains(id)) return;
    setState(() => _checking.add(id));
    ref.invalidate(potMemoryProvider(widget.pot.id));
    try {
      await ref.read(potMemoryProvider(widget.pot.id).future);
      if (!mounted) return;
      setState(() => _failures.remove(id));
    } on PircException {
      // Keep the unknown note change and Check status available for another
      // read.
    } finally {
      if (mounted) setState(() => _checking.remove(id));
    }
  }

  Future<void> _forget(PotNote note) => _change(
    note,
    (pots) => pots.forget(widget.pot.id, note.id, baseRevision: note.revision),
  );

  /// An external note asks first: once promoted, it is in the prompt and
  /// makes the pot's context external.
  Future<void> _promote(PotNote note) async {
    if (!note.promoted && note.external) {
      final l10n = AppLocalizations.of(context);
      final name = widget.pot.name;
      final yes = await showPircConfirmSheet(
        context,
        title: l10n.potNotePromoteTitle,
        message: l10n.potNotePromoteExternal(name),
        cancelLabel: l10n.cancel,
        confirmLabel: l10n.potNotePromote,
        confirmKey: const ValueKey('promote-confirm'),
      );
      if (!yes || !mounted) return;
    }
    await _change(
      note,
      (pots) => pots.promoteNote(
        widget.pot.id,
        note.id,
        promoted: !note.promoted,
        baseRevision: note.revision,
      ),
    );
  }

  Future<void> _edit(PotNote note) async {
    final content = (await showPircDialog<String>(
      context: context,
      builder: (_) => _NoteDialog(initial: note.content),
    ))?.trim();
    if (content == null ||
        content.isEmpty ||
        content == note.content ||
        !mounted) {
      return;
    }
    await _change(
      note,
      (pots) => pots.editNote(
        widget.pot.id,
        note.id,
        content: content,
        baseRevision: note.revision,
      ),
    );
  }

  Widget _note(BuildContext context, PotNote note) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final text = Theme.of(context).textTheme;
    final written = note.writtenAt;
    final meta = [
      noteOrigin(l10n, note.origin),
      note.external ? l10n.potNoteTrustExternal : l10n.potNoteTrustClean,
      if (written > 0)
        clockTime(context, written, now: ref.read(clockProvider)()),
    ].join(' · ');
    final busy = _busy.contains(note.id);
    final checking = _checking.contains(note.id);
    final unknown = _failures[note.id]?.unknown ?? false;
    final locked = busy || checking || unknown;
    return GroupedRow(
      key: ValueKey('note-${note.id}'),
      titleWidget: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 4,
        children: [
          Text(
            note.content,
            style: TextStyle(
              fontSize: PircType.bodySmall.size,
              height: 21 / PircType.bodySmall.size,
              color: colors['text.primary'],
            ),
          ),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (note.promoted)
                // The trust label's look: a neutral tag.
                Container(
                  key: ValueKey('note-confirmed-${note.id}'),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: colors['fill.hover'],
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    l10n.potNoteConfirmed,
                    style: TextStyle(
                      fontSize: PircType.labelTag.size,
                      height: 14 / PircType.labelTag.size,
                      fontWeight: FontWeight.w500,
                      color: colors['text.secondary'],
                    ),
                  ),
                ),
              Text(
                meta,
                key: ValueKey('note-meta-${note.id}'),
                style: text.bodySmall?.copyWith(
                  color: colors['text.secondary'],
                ),
              ),
            ],
          ),
          // The buttons' labels line up with the text above.
          Transform.translate(
            offset: const Offset(-10, 0),
            child: Wrap(
              children: [
                _smallButton(
                  context,
                  key: ValueKey('promote-${note.id}'),
                  label: note.promoted
                      ? l10n.potNoteUnpromote
                      : l10n.potNotePromote,
                  onPressed: locked ? null : () => _promote(note),
                ),
                _smallButton(
                  context,
                  key: ValueKey('edit-${note.id}'),
                  label: l10n.potNoteEdit,
                  onPressed: locked ? null : () => _edit(note),
                ),
                _smallButton(
                  context,
                  key: ValueKey('forget-${note.id}'),
                  label: l10n.potProfileForget,
                  color: colors['status.danger'],
                  onPressed: locked ? null : () => _forget(note),
                ),
              ],
            ),
          ),
          if (_failures[note.id] case final failure?)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: PircInlineNotice(
                key: ValueKey('note-error-${note.id}'),
                tone: failure.unknown
                    ? PircInlineNoticeTone.warning
                    : PircInlineNoticeTone.danger,
                text: failure.text,
                reference: requestReference(context, failure.requestId),
                actionLabel: failure.unknown ? l10n.checkStatus : null,
                actionKey: ValueKey('note-check-${note.id}'),
                onAction: failure.unknown && !checking
                    ? () => _checkNote(note.id)
                    : null,
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final memory = ref.watch(potMemoryProvider(widget.pot.id));
    final notes = memory.value?.notes ?? const <PotNote>[];
    final used = notes.fold(0, (sum, note) => sum + note.content.runes.length);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GroupLabel(l10n.potProfileMemory),
        if (memory.hasError && memory.value == null)
          GroupNote(
            l10n.listFailed,
            reference: requestReference(context, shownRequestId(memory.error)),
            error: true,
          )
        else if (memory.value == null)
          const SizedBox(height: 56)
        else if (notes.isEmpty)
          GroupNote(l10n.potProfileNoMemory)
        else ...[
          GroupNote(
            l10n.potProfileMemoryPrompt(widget.pot.name),
            key: const ValueKey('profile-memory-prompt'),
            padding: const EdgeInsets.fromLTRB(
              PircSpacing.gutterGroupedText,
              0,
              PircSpacing.gutterGroupedText,
              8,
            ),
          ),
          GroupedList(
            key: const ValueKey('profile-memory'),
            children: [for (final note in notes) _note(context, note)],
          ),
          GroupNote(
            l10n.potProfileMemoryNote(
              widget.pot.name,
              grouped(context, used),
              grouped(context, memory.value!.budget),
            ),
          ),
        ],
      ],
    );
  }
}

/// Edits a note's text, at most 2,000 characters.
class _NoteDialog extends StatefulWidget {
  const _NoteDialog({required this.initial});
  final String initial;

  @override
  State<_NoteDialog> createState() => _NoteDialogState();
}

class _NoteDialogState extends State<_NoteDialog> {
  late final _text = TextEditingController(text: widget.initial);

  /// Set when the text is over the limit; the dialog stays open.
  String? _error;

  /// The Gateway counts characters as code points, which the field's
  /// counter does not.
  void _save() {
    if (_text.text.trim().runes.length > maxNoteLength) {
      setState(() => _error = AppLocalizations.of(context).potNoteTooLong);
      return;
    }
    Navigator.pop(context, _text.text);
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AlertDialog(
      title: Text(l10n.potNoteEditTitle),
      content: SizedBox(
        width: 400,
        child: TextField(
          contextMenuBuilder: pircTextMenu,
          key: const ValueKey('note-edit-field'),
          controller: _text,
          autofocus: true,
          minLines: 3,
          maxLines: 8,
          maxLength: maxNoteLength,
          onChanged: (_) {
            if (_error != null) setState(() => _error = null);
          },
          decoration: InputDecoration(errorText: _error),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          key: const ValueKey('note-edit-save'),
          onPressed: _save,
          child: Text(l10n.save),
        ),
      ],
    );
  }
}

/// The longest note the Gateway keeps, in characters.
const maxNoteLength = 2000;
