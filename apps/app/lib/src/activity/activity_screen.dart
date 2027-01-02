import 'package:flutter/material.dart' hide DrawerButton;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../chat/effect_sheet.dart';
import '../chat/chat_data.dart';
import '../chat/chat_list_screen.dart';
import '../chat/decision_sheet.dart';
import '../chat/thread_cards.dart';
import '../connection/connection.dart';
import '../connection/data.dart';
import '../connection/hints.dart';
import '../diagnostics/shown_error.dart';
import '../format.dart';
import '../list_ui.dart';
import '../shell/app_drawer.dart';
import '../work/work_data.dart';
import '../work/work_side.dart';
import '../cache/snapshot_reads.dart';
import 'activity_data.dart';
import 'activity_kinds.dart';
import 'activity_words.dart';

/// Opens what an activity row points at.
void openActivity(BuildContext context, ActivityOpen open) => switch (open) {
  OpenLocation(:final location) => context.go(location),
  OpenAbout() => context.push('/settings/about'),
  OpenApproval(:final id) => showApprovalSheet(context, id),
  OpenBudgetRequest(:final id) => showBudgetRequestSheet(context, id),
  OpenEffectApproval(:final id) => showEffectApprovalSheet(context, id),
};

/// The Activity tab's list (E5, E27): the pot chips and the type filter,
/// "See ○○'s point of view" when one pot is chosen, the "Noticed"
/// section, then the rows by day, newest first; older pages load near the
/// end. The filters live in the [location] (`pot`, `kind`); a push lands
/// on `notification=<id>`, which is scrolled into view and marked.
class ActivityListScreen extends ConsumerStatefulWidget {
  const ActivityListScreen({super.key, required this.location});

  final Uri location;

  @override
  ConsumerState<ActivityListScreen> createState() => _ActivityListState();
}

class _ActivityListState extends ConsumerState<ActivityListScreen> {
  final _scroll = ScrollController(debugLabel: 'activity list');
  GlobalKey _noticeAnchor = GlobalKey(debugLabel: 'pushed notification');
  String? _shownNotification;
  String? _revealingId;
  late PircMotionPolicy _policy;
  List<String> _rowKeys = const [];
  List<ActivityEntry>? _lastEntries;
  bool _suppressNewRows = false;
  AppConnectionState? _lastConnection;
  bool _hasLoadedOnce = false;
  int _builtFirst = 0;
  int _builtLast = 0;
  int? _builtAtPixels;
  int _revealLow = 0;
  int _revealHigh = 0;
  bool _revealBoundsReady = false;

  /// The last notifications read, kept while a read fails so a row's failure
  /// notice does not disappear with it.
  List<ObservationNotification>? _lastNotices;

  Map<String, String> get _params => widget.location.queryParameters;
  String? get _potId => _params['pot'];
  String? get _kind => _params['kind'];
  String? get _notification => _params['notification'];
  ActivityQuery get _query => (potId: _potId, kind: _kind);

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_check);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _policy = PircMotionPolicy.of(context);
  }

  @override
  void didUpdateWidget(covariant ActivityListScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    final previous = oldWidget.location.queryParameters['notification'];
    if (_notification != previous) {
      _noticeAnchor = GlobalKey(debugLabel: 'pushed notification');
      _revealingId = null;
      _shownNotification = null;
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _check() {
    if (!_scroll.hasClients) return;
    final position = _scroll.position;
    if (position.pixels < position.maxScrollExtent - 300) return;
    final feed = ref.read(activityFeedProvider(_query));
    if (!feed.loaded ||
        feed.nextBefore == null ||
        feed.loadingOlder ||
        feed.olderError != null) {
      return;
    }
    _suppressNewRows = true;
    ref.read(activityFeedProvider(_query).notifier).loadOlder();
  }

  /// The list with [pot] and [kind] as its filters (the open item stays).
  void _filter({required String? pot, required String? kind}) {
    final open = _params['open'];
    context.go(
      activityLocation(
        potId: pot,
        kind: kind,
        // A point of view follows the chosen pot.
        open: povPotOf(open) == null || pot == null ? null : povKey(pot),
      ),
    );
  }

  void _onBuiltRange(int first, int last) {
    _builtFirst = first;
    _builtLast = last;
    _builtAtPixels = _scroll.hasClients
        ? _scroll.position.pixels.round()
        : null;
  }

  /// Scrolls the pushed notification into view once it is built/laid out,
  /// using `standard` / `ease` (`jumpTo` under reduced motion and when motion
  /// is off). A deep off-screen row is located by its index first: the
  /// built-row range at each position narrows the offset, then
  /// [Scrollable.ensureVisible] aligns the mounted row.
  void _reveal() {
    final id = _notification;
    if (_revealingId != null && _revealingId != id) _revealingId = null;
    if (id == null || id == _shownNotification) return;
    if (_revealingId != null) return;
    final index = _rowIndex('notice:$id');
    if (index < 0) return;
    _revealingId = id;
    _revealLow = 0;
    _revealHigh = 0;
    _revealBoundsReady = false;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _revealStep(id, 0);
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  int _rowIndex(String key) => _rowKeys.indexOf(key);

  void _scheduleRevealStep(String id, int attempt) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _revealStep(id, attempt);
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  void _revealStep(String id, int attempt) {
    if (!mounted) return;
    if (_notification != id) {
      if (_revealingId == id) _revealingId = null;
      return;
    }
    if (_shownNotification == id || _revealingId != id) return;
    final target = _noticeAnchor.currentContext;
    final box = target?.findRenderObject();
    if (target != null && box is RenderBox && box.attached && box.hasSize) {
      _revealingId = null;
      _shownNotification = id;
      Scrollable.ensureVisible(
        target,
        alignment: 0.1,
        duration: _policy.moves ? PircMotion.standard : Duration.zero,
        curve: _policy.moves ? PircMotion.ease : Curves.linear,
      );
      return;
    }
    if (attempt >= 32) {
      _revealingId = null;
      return;
    }
    final index = _rowIndex('notice:$id');
    if (index < 0) {
      _revealingId = null;
      return;
    }
    if (!_scroll.hasClients) {
      _scheduleRevealStep(id, attempt + 1);
      return;
    }
    final position = _scroll.position;
    final pixels = position.pixels.round();
    final max = position.maxScrollExtent.ceil();
    if (!_revealBoundsReady) {
      _revealBoundsReady = true;
      _revealLow = 0;
      _revealHigh = max;
      final total = _rowKeys.length;
      final guess = total <= 1
          ? 0
          : (max * index / (total - 1)).round().clamp(0, max);
      if (guess != pixels) {
        _scroll.jumpTo(guess.toDouble());
      }
      _scheduleRevealStep(id, attempt + 1);
      return;
    }
    if (_builtAtPixels != pixels || max != _revealHigh) {
      _revealHigh = max;
      _scheduleRevealStep(id, attempt + 1);
      return;
    }
    if (index > _builtLast) {
      _revealLow = _revealLow > pixels ? _revealLow : pixels;
    } else if (index < _builtFirst) {
      _revealHigh = _revealHigh < pixels ? _revealHigh : pixels;
    }
    if (_revealLow >= _revealHigh) {
      _scheduleRevealStep(id, attempt + 1);
      return;
    }
    var next = ((_revealLow + _revealHigh) / 2).round();
    if (next == pixels) {
      next = pixels == _revealLow ? pixels + 1 : pixels - 1;
    }
    next = next.clamp(0, max);
    if (next == pixels) {
      _scheduleRevealStep(id, attempt + 1);
      return;
    }
    _scroll.jumpTo(next.toDouble());
    _scheduleRevealStep(id, attempt + 1);
  }

  Future<void> _pickKind() async {
    final l10n = AppLocalizations.of(context);
    final capabilities = ref.read(knownCapabilitiesProvider);
    final updates = capabilities?.listsUpdateActivity ?? false;
    final deletions = capabilities?.keepsTrash ?? false;
    final picked = await showPircSheet<String>(
      context,
      title: l10n.activityFilterKind,
      contentPadding: const EdgeInsets.symmetric(
        horizontal: PircSpacing.stackSm,
        vertical: PircSpacing.stackSm,
      ),
      builder: (context) => Column(
        key: const ValueKey('kind-filters'),
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (label, value) in [
            (l10n.activityAllKinds, ''),
            for (final kinds in activityKindFilters)
              (activityKindLabel(l10n, kinds.first), kinds.join(',')),
            // Updates are about no pot: not offered with one chosen.
            if (updates && _potId == null)
              (activityKindLabel(l10n, updateActivityKind), updateActivityKind),
            if (deletions)
              (
                activityKindLabel(l10n, deletionActivityKind),
                deletionActivityKind,
              ),
          ])
            PircOptionRow(
              key: ValueKey('kind-filter-${value.isEmpty ? 'all' : value}'),
              label: label,
              selected: (_kind ?? '') == value,
              selectionGroup: true,
              onTap: () => Navigator.pop(context, value),
            ),
        ],
      ),
    );
    if (picked == null || !mounted) return;
    _filter(pot: _potId, kind: picked.isEmpty ? null : picked);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    final colors = PircColorTokens.of(context);
    final feed = ref.watch(activityFeedProvider(_query));
    final savedFeed = ref.watch(
      snapshotStaleProvider(activitySnapshotKey(_query)),
    );
    final connection = ref.watch(appConnectionStateProvider);
    final noticed = ref.watch(notificationsProvider).value;
    if (noticed != null) _lastNotices = noticed;
    final notices =
        noticed ?? _lastNotices ?? const <ObservationNotification>[];
    final pots = ref.watch(potsProvider).value ?? const <PotSummary>[];
    final works = watchPotWorks(ref);
    final threads = ref.watch(threadsProvider).value ?? const <PotThread>[];
    final now = ref.watch(clockProvider)();
    final potId = _potId;
    final pot = potById(ref, potId);
    final locale = Localizations.localeOf(context).toLanguageTag();

    if (_lastConnection != connection) {
      if (connection != AppConnectionState.online) _suppressNewRows = true;
      _lastConnection = connection;
    }
    final suppress =
        _suppressNewRows || connection != AppConnectionState.online;
    if (!identical(feed.entries, _lastEntries)) {
      _lastEntries = feed.entries;
      if (connection == AppConnectionState.online) _suppressNewRows = false;
    }
    if (feed.loaded || (feed.error != null && feed.error is! NotConnected)) {
      _hasLoadedOnce = true;
    }

    final shownNotices = _kind != null
        ? const <ObservationNotification>[]
        : [
            for (final n in notices)
              if (potId == null ||
                  n.issuerPotId == potId ||
                  n.observations.any((o) => o.potId == potId))
                n,
          ];

    final rows = <PircListRow>[];
    if (feed.loaded) {
      if (pot != null && pot.external) {
        rows.add(
          PircListRow(
            'trust',
            (context) => Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Align(
                alignment: Alignment.centerLeft,
                child: TrustLabel(
                  key: const ValueKey('activity-trust-label'),
                  since: pot.contextExternalSince,
                ),
              ),
            ),
          ),
        );
      }
      if (pot != null) {
        rows.add(
          PircListRow(
            'pov',
            (context) => Padding(
              padding: const EdgeInsets.only(top: 2),
              child: PovBar(
                key: const ValueKey('see-pov'),
                avatar: PotAvatar(pot: pot, size: AvatarSize.md),
                title: l10n.activitySeePov(pot.name),
                subtitle: l10n.activitySeePovDetail,
                onTap: () => context.go(povLocation(pot.id)),
              ),
            ),
          ),
        );
      }
      if (shownNotices.isNotEmpty) {
        rows.add(
          PircListRow(
            'section:notices',
            (context) => _SectionLabel(l10n.activityNoticed),
          ),
        );
        for (final n in shownNotices) {
          rows.add(
            PircListRow(
              'notice:${n.id}',
              (context) => _NoticeRow(
                key: ValueKey('notice-${n.id}'),
                anchorKey: n.id == _notification ? _noticeAnchor : null,
                notification: n,
                selected: n.id == _notification,
              ),
            ),
          );
        }
      }
      DateTime? day;
      for (final entry in feed.entries) {
        final time = DateTime.fromMillisecondsSinceEpoch(entry.at);
        final date = DateUtils.dateOnly(time);
        if (date != day) {
          day = date;
          final label = activityDayLabel(context, time, now);
          rows.add(
            PircListRow(
              'day:${date.millisecondsSinceEpoch}',
              (context) => _SectionLabel(label),
            ),
          );
        }
        final summary = potById(ref, entry.potId);
        final open = activityOpenOf(entry, threads, pots: pots);
        // A saved feed may point at a decision that was answered or ran out
        // since: those rows open only once the Gateway's own list is here.
        final waiting =
            savedFeed &&
            (open is OpenApproval ||
                open is OpenBudgetRequest ||
                open is OpenEffectApproval);
        final target = activityTarget(
          l10n,
          entry,
          pots: pots,
          works: works,
          threads: threads,
        );
        final kindLabel = activityKindLabel(l10n, entry.kind);
        final tone = activityKindTone(entry.kind);
        final note = waiting
            ? l10n.savedStateWaiting
            : entry.kind == deletionActivityKind
            ? deletionDevice(l10n, entry)
            : activityProvenance(l10n, entry);
        final timeLabel = DateFormat.Hm(locale).format(time);
        final quote = entry.summary.isEmpty
            ? null
            : activitySummary(context, entry);
        rows.add(
          PircListRow(
            'activity:${entry.id}',
            (context) => LogRow(
              key: ValueKey('activity-${entry.id}'),
              avatar: entry.kind == updateActivityKind
                  ? const _IconAvatar(LucideIcons.refreshCw)
                  : entry.kind == deletionActivityKind
                  ? const _IconAvatar(LucideIcons.trash2)
                  : summary != null
                  ? PotAvatar(pot: summary, size: AvatarSize.sm)
                  : Avatar(
                      name: entry.potName,
                      color: entry.potAvatarColor,
                      size: AvatarSize.sm,
                    ),
              who: entry.kind == updateActivityKind
                  ? 'pirc'
                  : entry.kind == deletionActivityKind
                  ? deletionActor(l10n, entry)
                  : summary?.name ?? entry.potName,
              target: target,
              time: timeLabel,
              tag: LogTag(kindLabel, tone: tone),
              quote: quote,
              note: note,
              onTap: open == null || waiting
                  ? null
                  : () => openActivity(context, open),
            ),
          ),
        );
      }
      if (feed.nextBefore != null && feed.olderError != null) {
        rows.add(
          PircListRow(
            'more',
            (context) => Padding(
              key: const ValueKey('activity-older-failed'),
              padding: const EdgeInsets.all(12),
              child: PircListError(
                error: feed.olderError,
                reason: ShownError.of(feed.olderError).text,
                onRetry: ref
                    .read(activityFeedProvider(_query).notifier)
                    .loadOlder,
              ),
            ),
          ),
        );
      } else if (feed.nextBefore != null) {
        rows.add(
          PircListRow(
            'more',
            (context) => Center(
              key: const ValueKey('activity-more'),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: SizedBox.square(
                  dimension: 20,
                  child: feed.loadingOlder
                      ? const PircDelayedProgress(
                          size: PircProgressSize.compact,
                        )
                      : null,
                ),
              ),
            ),
          ),
        );
      }
      if (feed.entries.isEmpty) {
        rows.add(
          PircListRow(
            'empty',
            (context) => Padding(
              padding: const EdgeInsets.fromLTRB(16, 32, 16, 8),
              child: Text(
                potId == null && _kind == null
                    ? l10n.emptyActivity
                    : l10n.activityEmptyFilter,
                textAlign: TextAlign.center,
                style: text.bodySmall,
              ),
            ),
          ),
        );
      }
      rows.add(
        PircListRow(
          'footnote',
          (context) => Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              l10n.activityFootnote,
              style: TextStyle(
                fontSize: PircType.caption.size,
                height: 18 / PircType.caption.size,
                color: colors['text.muted'],
              ),
            ),
          ),
        ),
      );
    }
    _rowKeys = [for (final row in rows) row.key];
    if (_revealingId != null && !_rowKeys.contains('notice:$_revealingId')) {
      _revealingId = null;
    }

    final String stateKey;
    final Widget content;
    if (feed.loaded) {
      stateKey = 'content';
      _reveal();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _check();
      });
      content = PircAnimatedList(
        key: const ValueKey('activity-list'),
        controller: _scroll,
        rows: rows,
        filterSignature: '${potId ?? ''}|${_kind ?? ''}',
        animateNewItems: !suppress,
        onBuiltRange: _onBuiltRange,
        padding: const EdgeInsets.only(bottom: PircSpacing.stackLg),
      );
    } else if (feed.error != null && feed.error is! NotConnected) {
      stateKey = 'error';
      content = PircListError(
        error: feed.error,
        onRetry: ref.read(activityFeedProvider(_query).notifier).refresh,
      );
    } else if (!_hasLoadedOnce) {
      stateKey = 'skeleton';
      content = const PircListSkeleton(kind: PircListSkeletonKind.activity);
    } else {
      stateKey = 'loading';
      content = Center(
        child: PircDelayedProgress(
          key: ValueKey('activity-loading:${potId ?? ''}:${_kind ?? ''}'),
        ),
      );
    }

    final potFilters = [
      for (final p in pots)
        if (p.state != 'archived' || p.id == potId) p,
    ];
    return Scaffold(
      appBar: PircTopBar.appBar(
        leading: const DrawerButton(),
        centerTitle: true,
        title: l10n.tabActivity,
        subtitle: l10n.activitySubtitle,
        textScaler: MediaQuery.textScalerOf(context),
        actions: [
          IconButton(
            key: const ValueKey('activity-kind'),
            tooltip: l10n.activityFilterKind,
            isSelected: _kind != null,
            color: colors['text.primary'],
            selectedIcon: Icon(
              LucideIcons.listFilter,
              color: colors['accent.default'],
            ),
            icon: const Icon(LucideIcons.listFilter),
            onPressed: _pickKind,
          ),
        ],
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            label: l10n.activityFilterPots,
            child: FilterChips<String?>(
              key: const ValueKey('pot-filters'),
              selected: potId,
              // Updates are about no pot, so that kind goes with one chosen.
              onSelected: (id) => _filter(
                pot: id,
                kind: id != null && _kind == updateActivityKind ? null : _kind,
              ),
              revealSelected: true,
              height: 44,
              chipHeight: 36,
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              items: [
                FilterChipItem<String?>(
                  null,
                  l10n.filterAll,
                  key: const ValueKey('pot-filter-all'),
                ),
                for (final pot in potFilters)
                  FilterChipItem<String?>(
                    pot.id,
                    pot.name,
                    key: ValueKey('pot-filter-${pot.id}'),
                    leading: PotAvatar(pot: pot, size: AvatarSize.sm),
                  ),
              ],
            ),
          ),
          Expanded(
            child: PircListStateSwitcher(stateKey: stateKey, child: content),
          ),
        ],
      ),
    );
  }
}

/// `c-sec`: a day or the "Noticed" title (12.5/600, muted).
/// In a pot avatar's place on a row about an update of pirc or about what
/// was deleted: [icon] on a neutral disc.
class _IconAvatar extends StatelessWidget {
  const _IconAvatar(this.icon);

  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    return Container(
      width: AvatarSize.sm.diameter,
      height: AvatarSize.sm.diameter,
      decoration: BoxDecoration(
        color: colors['fill.hoverStrong'],
        shape: BoxShape.circle,
      ),
      child: Icon(icon, size: 16, color: colors['text.secondary']),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Semantics(
    header: true,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(16, 22, 16, 6),
      child: Text(text, style: Theme.of(context).textTheme.labelMedium),
    ),
  );
}

/// One observation notification in the "Noticed" section, laid out as a
/// log row: the pot that told the user (or how many noted it, merged),
/// what happened, the time; a "New" or "Seen" tag and the pot's note; open
/// ones end with "Mark read". A work's notification opens the work.
class _NoticeRow extends ConsumerStatefulWidget {
  const _NoticeRow({
    super.key,
    required this.notification,
    this.selected = false,
    this.anchorKey,
  });

  final ObservationNotification notification;
  final bool selected;

  /// The target the list scrolls to; it sits inside the row so the row's
  /// state keeps its stable per-notification key.
  final GlobalKey? anchorKey;

  @override
  ConsumerState<_NoticeRow> createState() => _NoticeRowState();
}

class _NoticeRowState extends ConsumerState<_NoticeRow>
    with AutomaticKeepAliveClientMixin<_NoticeRow> {
  bool _marking = false;
  bool _checking = false;
  bool _unknown = false;
  ShownError? _failure;

  @override
  bool get wantKeepAlive =>
      _marking || _checking || _unknown || _failure != null;

  Future<void> _markRead() async {
    if (!mounted) return;
    final api = ref.read(apiProvider);
    if (api == null || _marking || _checking || _unknown) return;
    setState(() {
      _marking = true;
      _unknown = false;
      _failure = null;
    });
    try {
      await ActivityApi(api).markNotificationRead(widget.notification.id);
      if (!mounted) return;
      ref.invalidate(notificationsProvider);
    } on PircException catch (error) {
      if (!mounted) return;
      final routed = ref.read(connectionProvider.notifier).report(error);
      if (!mounted) return;
      if (routed) return;
      final l10n = AppLocalizations.of(context);
      final unknown = error is TransportException;
      setState(() {
        _unknown = unknown;
        _failure = ShownError.of(
          error,
          unknown
              ? l10n.activityMarkReadUnknown
              : l10n.actionFailed(error.message),
        );
      });
      // A refusal or an unknown outcome reads the item's current state.
      ref.invalidate(notificationsProvider);
    } finally {
      if (mounted) {
        setState(() => _marking = false);
        updateKeepAlive();
      }
    }
  }

  /// Only checks the notification's current state; never marks it again. The
  /// unknown mark-read and its notice stay until a live read succeeds.
  Future<void> _checkStatus() async {
    if (!mounted || _checking) return;
    setState(() => _checking = true);
    ref.invalidate(notificationsProvider);
    try {
      await ref.read(notificationsProvider.future);
      if (!mounted) return;
      if (ref.read(snapshotStaleProvider(SnapshotKeys.notifications))) {
        return;
      }
      setState(() {
        _unknown = false;
        _failure = null;
      });
    } on PircException {
      // Keep the unknown mark-read and Check status available for another
      // read.
    } finally {
      if (mounted) {
        setState(() => _checking = false);
        updateKeepAlive();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final n = widget.notification;
    final now = ref.watch(clockProvider)();
    final issuer = potById(ref, n.issuerPotId);
    final first = n.observations.firstOrNull;
    final face = issuer ?? potById(ref, first?.potId);
    final who = n.issuerPotId == null && n.observations.length > 1
        ? l10n.activityNoticedMerged(n.observations.length)
        : issuer?.name ?? face?.name ?? first?.potName ?? '';
    // The telling pot's note first, then the others in the order written.
    final noted = [
      for (final o in n.observations)
        if (o.potId == n.issuerPotId && o.note.isNotEmpty) o,
      for (final o in n.observations)
        if (o.potId != n.issuerPotId && o.note.isNotEmpty) o,
    ];
    final several = noted.length > 1;
    final note = several ? null : noted.firstOrNull;
    final noteStyle = TextStyle(
      fontSize: PircType.meta.size,
      height: 20 / PircType.meta.size,
      color: colors['text.secondary'],
    );
    final source = switch (n.sourceKind) {
      'session' when n.sourceRef.isNotEmpty => workLocation(n.sourceRef),
      // A scheduled run opens its conversation; without one, the schedules.
      'schedule_run' => switch (n.sessionId) {
        final session? => workLocation(session),
        null => '/calendar',
      },
      'calendar' => '/calendar',
      _ => null,
    };
    final title = TextStyle(
      fontSize: PircType.bodySmall.size,
      height: 20 / PircType.bodySmall.size,
      color: colors['text.primary'],
    );
    final row = Material(
      color: widget.selected ? colors['fill.active'] : Colors.transparent,
      child: InkWell(
        onTap: source == null ? null : () => context.go(source),
        hoverColor: colors['fill.hover'],
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 10,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 1),
                child: face != null
                    ? PotAvatar(pot: face, size: AvatarSize.sm)
                    : Avatar(name: who, size: AvatarSize.sm),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 3,
                  children: [
                    LayoutBuilder(
                      builder: (context, constraints) => Row(
                        spacing: 6,
                        children: [
                          ConstrainedBox(
                            constraints: BoxConstraints(
                              maxWidth: constraints.maxWidth * 0.5,
                            ),
                            child: Text(
                              who,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: title.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          Expanded(
                            child: Text(
                              conditionLabel(l10n, n.condition, n.sourceKind),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: title,
                            ),
                          ),
                          Text(
                            listTime(context, n.createdAt, now: now),
                            style: TextStyle(
                              fontSize: PircType.captionSmall.size,
                              color: colors['text.muted'],
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    LayoutBuilder(
                      builder: (context, constraints) => Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: 6,
                        children: [
                          ConstrainedBox(
                            constraints: BoxConstraints(
                              maxWidth: note == null
                                  ? constraints.maxWidth
                                  : constraints.maxWidth * 0.6,
                            ),
                            child: LogTag(
                              n.open
                                  ? l10n.activityNoticeOpen
                                  : l10n.activityNoticeSeen,
                              tone: n.open
                                  ? LogTagTone.attention
                                  : LogTagTone.plain,
                            ),
                          ),
                          if (note != null)
                            Expanded(
                              child: _FoldedNote(
                                key: ValueKey('note-${n.id}-${note.potId}'),
                                text: note.note,
                                style: noteStyle,
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (several)
                      for (final o in noted)
                        _FoldedNote(
                          key: ValueKey('note-${n.id}-${o.potId}'),
                          text: l10n.activityNoteBy(o.potName, o.note),
                          style: noteStyle,
                        ),
                    if (n.open)
                      Align(
                        alignment: AlignmentDirectional.centerEnd,
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          excludeFromSemantics: true,
                          onTap: () {},
                          child: TextButton(
                            key: ValueKey('mark-read-${n.id}'),
                            onPressed: _marking || _checking || _unknown
                                ? null
                                : _markRead,
                            style: TextButton.styleFrom(
                              backgroundColor: colors['fill.hover'],
                              foregroundColor: colors['text.primary'],
                              minimumSize: const Size(0, 32),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                              ),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              shape: const StadiumBorder(),
                              textStyle: Theme.of(context).textTheme.labelLarge
                                  ?.copyWith(
                                    fontSize: PircType.buttonCompact.size,
                                    fontWeight: FontWeight.w500,
                                  ),
                            ),
                            child: Text(l10n.activityMarkRead),
                          ),
                        ),
                      ),
                    if (_failure != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          excludeFromSemantics: true,
                          onTap: () {},
                          child: PircInlineNotice(
                            key: ValueKey('mark-read-error-${n.id}'),
                            tone: _unknown
                                ? PircInlineNoticeTone.warning
                                : PircInlineNoticeTone.danger,
                            text: _failure!.text,
                            reference: requestReference(
                              context,
                              _failure!.requestId,
                            ),
                            actionLabel: _unknown
                                ? l10n.checkStatus
                                : l10n.retry,
                            actionKey: ValueKey('mark-read-action-${n.id}'),
                            onAction: _unknown
                                ? (_checking ? null : _checkStatus)
                                : (_marking ? null : _markRead),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    final anchor = widget.anchorKey;
    return anchor == null ? row : KeyedSubtree(key: anchor, child: row);
  }
}

/// A pot's note on a notification: two lines, and all of it on request.
class _FoldedNote extends StatefulWidget {
  const _FoldedNote({super.key, required this.text, required this.style});

  final String text;
  final TextStyle style;

  @override
  State<_FoldedNote> createState() => _FoldedNoteState();
}

class _FoldedNoteState extends State<_FoldedNote> {
  bool _whole = false;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final painter = TextPainter(
          text: TextSpan(
            text: widget.text,
            style: DefaultTextStyle.of(context).style.merge(widget.style),
          ),
          maxLines: 2,
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
        )..layout(maxWidth: constraints.maxWidth);
        final folds = painter.didExceedMaxLines;
        painter.dispose();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.text,
              maxLines: _whole ? null : 2,
              overflow: _whole ? null : TextOverflow.ellipsis,
              style: widget.style,
            ),
            if (folds)
              // The row under it opens the event's source.
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                excludeFromSemantics: true,
                onTap: () {},
                child: TextButton(
                  style: TextButton.styleFrom(padding: EdgeInsets.zero),
                  onPressed: () => setState(() => _whole = !_whole),
                  child: Text(
                    _whole ? l10n.activityNotesLess : l10n.activityNotesAll,
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// What an observed event's condition means, in the user's words.
String conditionLabel(
  AppLocalizations l10n,
  String condition, [
  String sourceKind = '',
]) => switch (condition) {
  'run_completed' => l10n.activityConditionTaskCompleted,
  'run_missed' => l10n.activityConditionTaskMissed,
  'run_failed' when sourceKind == 'schedule_run' =>
    l10n.activityConditionTaskFailed,
  'run_finished' => l10n.activityConditionRunFinished,
  'waiting_input' => l10n.activityConditionWaitingInput,
  'starting_soon' => l10n.activityConditionStartingSoon,
  'run_failed' => l10n.activityConditionRunFailed,
  _ => condition.replaceAll('_', ' '),
};

/// The heading of a day in Activity.
String activityDayLabel(BuildContext context, DateTime time, DateTime now) {
  final l10n = AppLocalizations.of(context);
  return switch (daysBetween(time, now)) {
    0 => l10n.calendarToday,
    1 => l10n.yesterday,
    _ => DateFormat.MMMEd(
      Localizations.localeOf(context).toLanguageTag(),
    ).format(time),
  };
}
