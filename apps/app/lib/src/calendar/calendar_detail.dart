import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../known_text.dart';
import '../cache/snapshot_reads.dart';
import '../connection/data.dart';
import '../diagnostics/shown_error.dart';
import 'calendar_data.dart';
import 'calendar_edit.dart';
import 'calendar_forms.dart';

/// An agent task as `/api/schedules/{id}` shows it, with its runs.
final _scheduleProvider = FutureProvider.autoDispose
    .family<Map<String, Object?>, String>((ref, id) {
      ref.watch(schedulesProvider);
      return CalendarApi(requireApi(ref)).schedule(id);
    });

/// The open calendar item: an event occurrence or an agent task run.
class CalendarDetail extends ConsumerStatefulWidget {
  const CalendarDetail({
    super.key,
    required this.itemId,
    this.showBack = true,
    this.askSkip = false,
  });
  final String itemId;
  final bool showBack;

  /// Opened from "Skip…" on a missed-run notification (`action=skip`): asks
  /// once whether to skip the run. Nothing is skipped without that answer.
  final bool askSkip;

  @override
  ConsumerState<CalendarDetail> createState() => _CalendarDetailState();
}

class _CalendarDetailState extends ConsumerState<CalendarDetail> {
  CalendarActionFailure? _failure;
  bool _checking = false;

  bool get _blocked => _checking || (_failure?.unknown ?? false);

  void _showFailure(CalendarActionFailure? failure) {
    if (!mounted) return;
    setState(() => _failure = failure);
  }

  /// Only reads the calendar again; never repeats the failed write. The
  /// failure stays until a live read succeeds.
  Future<void> _checkCalendar() async {
    if (!mounted || _checking) return;
    setState(() => _checking = true);
    final position = ref.read(calendarPositionProvider);
    final zone = ref.read(calendarZoneProvider);
    final (from, to) = viewRange(position);
    final key = SnapshotKeys.calendar(
      zone.epoch(from),
      zone.epoch(to),
      zone.name,
    );
    ref.invalidate(calendarItemsProvider);
    ref.invalidate(schedulesProvider);
    try {
      await Future.wait([
        ref.read(calendarItemsProvider.future),
        ref.read(schedulesProvider.future),
      ]);
      if (!mounted) return;
      if (ref.read(snapshotStaleProvider(key))) return;
      setState(() => _failure = null);
    } on PircException {
      // Keep the failure and Check status available for another read.
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final items = ref.watch(calendarItemsProvider).value ?? const [];
    final item = items.where((i) => i.id == widget.itemId).firstOrNull;
    final blocked = _blocked;
    void close() => context.go('/calendar');
    final content = item == null
        ? Center(
            child: Text(
              ref.watch(calendarItemsProvider).hasValue
                  ? l10n.calendarItemGone
                  : l10n.calendarStillLoading,
            ),
          )
        : item.isEvent
        ? _EventDetail(
            item: item,
            blocked: blocked,
            onGone: close,
            onFailure: _showFailure,
          )
        : _SkipAsker(
            item: item,
            ask: widget.askSkip && item.missed,
            blocked: blocked || ref.watch(calendarBlockProvider) != null,
            onFailure: _showFailure,
            child: _TaskDetail(
              item: item,
              blocked: blocked,
              onGone: close,
              onFailure: _showFailure,
            ),
          );
    return Scaffold(
      appBar: PircTopBar.appBar(
        leading: widget.showBack
            ? IconButton(
                tooltip: l10n.back,
                icon: const Icon(LucideIcons.chevronLeft),
                onPressed: close,
              )
            : null,
        title: item?.title ?? '',
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_failure != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: PircInlineNotice(
                key: const ValueKey('calendar-detail-error'),
                tone: _failure!.unknown
                    ? PircInlineNoticeTone.warning
                    : PircInlineNoticeTone.danger,
                text: _failure!.message,
                reference: requestReference(context, _failure!.requestId),
                actionLabel: l10n.checkStatus,
                actionKey: const ValueKey('calendar-detail-check'),
                onAction: _checking ? null : _checkCalendar,
              ),
            ),
          Expanded(child: content),
        ],
      ),
    );
  }
}

class _EventDetail extends ConsumerWidget {
  const _EventDetail({
    required this.item,
    required this.blocked,
    required this.onGone,
    required this.onFailure,
  });
  final CalendarItem item;
  final bool blocked;
  final VoidCallback onGone;
  final CalendarFailureCallback onFailure;

  Future<void> _edit(BuildContext context, WidgetRef ref) async {
    if (blocked || !context.mounted) return;
    // The item holds this occurrence; the series comes from the event.
    var event = <String, Object?>{};
    final read = await calendarAction(
      context,
      (api) async => event = await api.event(item.sourceId),
      ref,
    );
    if (!context.mounted) return;
    if (read != null) return onFailure(read);
    final occurrence = item.event == null ? event : item.occurrenceEvent;
    var conflicted = false;
    var sent = <String, Object?>{};
    CalendarActionFailure? unknown;
    final zone = ref.read(calendarZoneProvider);
    final zoneNote = _zoneNote(context, zone);
    onFailure(null);
    final saved = await showPircDialog<bool>(
      form: true,
      context: context,
      barrierDismissible: false,
      builder: (_) => EventForm(
        zoneNote: zoneNote,
        zoneOffer: zoneOffer(event['timezone'], zone, item.start.year),
        timezone: '${event['timezone'] ?? ref.read(calendarZoneProvider).name}',
        initial: {...occurrence, 'recurrence': event['recurrence']},
        onSubmit: (form, change) async {
          final scope = event['recurrence'] == null
              ? 'series'
              : await askRepeatScope(form);
          if (scope == null || !context.mounted) {
            return (saved: false, failure: null);
          }
          // After a conflict the change goes on top of the latest version,
          // when the user saves again.
          if (conflicted) {
            final failure = await formAction(
              context,
              (api) async => event = await api.event(item.sourceId),
              ref,
            );
            if (failure != null || !context.mounted) {
              return (saved: false, failure: failure);
            }
            conflicted = false;
            // A lost answer may have been a success: the latest version
            // then holds what was sent.
            if (unknown != null && _holds(event, sent)) {
              return (saved: true, failure: null);
            }
          }
          sent = _edited(event, occurrence, change, scope);
          final failure = await formAction(
            context,
            (api) => api.updateEvent(
              item.sourceId,
              revision:
                  (event['revision'] as num?)?.toInt() ?? item.revision ?? 0,
              spec: sent,
              scope: scope,
              occurrence: scope == 'series' ? null : item.originalStart,
            ),
            ref,
          );
          if (failure?.unknown ?? false) unknown = failure;
          conflicted = failure?.conflict ?? false;
          return (saved: failure == null, failure: failure);
        },
      ),
    );
    if (!context.mounted) return;
    ref.invalidate(calendarItemsProvider);
    onFailure(saved == true ? null : unknown);
  }

  /// Says, for an event of another zone, which zone the form's times are in
  /// and when the calendar shows the saved one.
  String? _zoneNote(BuildContext context, CalendarZone zone) {
    final own = foreignZone(item, zone);
    if (own == null) return null;
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).toLanguageTag();
    String at(DateTime t) => DateFormat.MMMEd(locale).add_Hm().format(t);
    final time = item.severalDays
        ? itemTimeText(l10n, locale, item)
        : '${at(item.start)} – ${DateFormat.Hm(locale).format(item.end)}';
    return '${l10n.eventTimesInZone(zoneLabel(own))}\n'
        '${l10n.eventSavedInCalendarZone(zoneLabel(zone.name), time)}';
  }

  /// Whether the series [event] already has the content of [sent].
  static bool _holds(Map<String, Object?> event, Map<String, Object?> sent) => [
    'title',
    'description',
    'location',
    'start',
    'end',
    'timezone',
    'allDay',
    'reminderMinutes',
  ].every((field) => '${event[field]}' == '${sent[field]}');

  /// Only what the user changed, on top of what [scope] edits: the series,
  /// the series from this occurrence on, or this occurrence alone.
  Map<String, Object?> _edited(
    Map<String, Object?> event,
    Map<String, Object?> occurrence,
    EventChange change,
    String scope,
  ) {
    final base = switch (scope) {
      'occurrence' => occurrence,
      'following' => seriesAt(event, item.originalStart!),
      _ => event,
    };
    final spec = withChanges(base, change.before, change.after);
    return scope == 'occurrence' ? {...spec, 'recurrence': null} : spec;
  }

  Future<void> _delete(BuildContext context, WidgetRef ref) async {
    if (blocked || !context.mounted) return;
    final l10n = AppLocalizations.of(context);
    var event = <String, Object?>{};
    final read = await calendarAction(
      context,
      (api) async => event = await api.event(item.sourceId),
      ref,
    );
    if (!context.mounted) return;
    if (read != null) return onFailure(read);
    String? scope;
    if (event['recurrence'] != null) {
      scope = await askRepeatScope(context);
    } else {
      final sure = await showPircConfirmSheet(
        context,
        title: l10n.eventDeleteTitle,
        cancelLabel: l10n.cancel,
        confirmLabel: l10n.delete,
        danger: true,
      );
      if (sure) scope = 'series';
    }
    if (scope == null || !context.mounted) return;
    onFailure(null);
    final failure = await calendarAction(
      context,
      (api) => api.deleteEvent(
        item.sourceId,
        revision: (event['revision'] as num?)?.toInt() ?? 0,
        scope: scope!,
        occurrence: scope == 'series' ? null : item.originalStart,
      ),
      ref,
    );
    if (!context.mounted) return;
    ref.invalidate(calendarItemsProvider);
    if (failure != null) {
      onFailure(failure);
      return;
    }
    onFailure(null);
    onGone();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).toLanguageTag();
    final event = item.event ?? const {};
    final block = ref.watch(calendarBlockProvider);
    final off = blocked || block != null;
    final time = item.allDay || item.severalDays
        ? itemTimeText(l10n, locale, item)
        : '${DateFormat.MMMEd(locale).add_Hm().format(item.start)} – '
              '${DateFormat.Hm(locale).format(item.end)}';
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        ListTile(
          leading: const Icon(LucideIcons.clock),
          title: Text(time),
          subtitle: switch (foreignZone(
            item,
            ref.watch(calendarZoneProvider),
          )) {
            final own? => Text(l10n.eventZone(zoneLabel(own))),
            null => null,
          },
        ),
        if (item.recurring)
          ListTile(
            leading: const Icon(LucideIcons.repeat),
            title: Text(l10n.eventRepeats),
          ),
        if ('${event['location'] ?? ''}'.isNotEmpty)
          ListTile(
            leading: const Icon(LucideIcons.mapPin),
            title: Text('${event['location']}'),
          ),
        if ('${event['description'] ?? ''}'.isNotEmpty)
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text('${event['description']}'),
          ),
        if (block != null) _BlockReason(block),
        Wrap(
          spacing: 8,
          children: [
            FilledButton.tonal(
              onPressed: off ? null : () => _edit(context, ref),
              child: Text(l10n.eventEdit),
            ),
            TextButton(
              onPressed: off ? null : () => _delete(context, ref),
              child: Text(l10n.delete),
            ),
          ],
        ),
      ],
    );
  }
}

/// Why the buttons below it are off.
class _BlockReason extends StatelessWidget {
  const _BlockReason(this.block);
  final CalendarBlock block;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: PircSpacing.stackSm),
      child: PircInlineNotice(
        tone: PircInlineNoticeTone.warning,
        text: switch (block) {
          CalendarBlock.offline => l10n.needsGateway,
          CalendarBlock.loading => l10n.calendarStillLoading,
        },
      ),
    );
  }
}

/// With [ask], asks once whether to skip [item], a missed run, and takes
/// `action=skip` out of the location so Back or a rebuild does not ask again.
/// It stays in the tree either way, so the answer still applies after the
/// location changed.
class _SkipAsker extends ConsumerStatefulWidget {
  const _SkipAsker({
    required this.item,
    required this.ask,
    required this.blocked,
    required this.onFailure,
    required this.child,
  });
  final CalendarItem item;
  final bool ask;
  final bool blocked;
  final CalendarFailureCallback onFailure;
  final Widget child;

  @override
  ConsumerState<_SkipAsker> createState() => _SkipAskerState();
}

class _SkipAskerState extends ConsumerState<_SkipAsker> {
  var _asked = false;

  @override
  void initState() {
    super.initState();
    _askWhenPossible();
  }

  @override
  void didUpdateWidget(_SkipAsker oldWidget) {
    super.didUpdateWidget(oldWidget);
    _askWhenPossible();
  }

  void _askWhenPossible() {
    if (_asked || !widget.ask || widget.blocked) return;
    _asked = true;
    WidgetsBinding.instance.addPostFrameCallback((_) => _ask());
  }

  Future<void> _ask() async {
    if (!mounted || widget.blocked) return;
    final here = GoRouterState.of(context).uri;
    context.go(
      here
          .replace(queryParameters: {...here.queryParameters}..remove('action'))
          .toString(),
    );
    final l10n = AppLocalizations.of(context);
    final skip = await showPircConfirmSheet(
      context,
      title: l10n.taskSkipAsk,
      message: l10n.taskSkipAskNote,
      cancelLabel: l10n.cancel,
      confirmLabel: l10n.taskDismiss,
      confirmKey: const Key('confirm-skip'),
    );
    if (!skip || !mounted || widget.blocked) return;
    final run = widget.item.run;
    widget.onFailure(null);
    final failure = await calendarAction(
      context,
      (api) => api.dismiss(widget.item.sourceId, '${run?['id']}'),
      ref,
    );
    if (!mounted) return;
    ref.invalidate(calendarItemsProvider);
    ref.invalidate(schedulesProvider);
    widget.onFailure(failure);
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _TaskDetail extends ConsumerWidget {
  const _TaskDetail({
    required this.item,
    required this.blocked,
    required this.onGone,
    required this.onFailure,
  });
  final CalendarItem item;
  final bool blocked;
  final VoidCallback onGone;
  final CalendarFailureCallback onFailure;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final warning = TextStyle(color: colors['text.warning']);
    final value = ref.watch(_scheduleProvider(item.sourceId));
    final schedule =
        (value.value?['schedule'] as Map?)?.cast<String, Object?>() ??
        item.schedule;
    final status = schedule?['status'];
    final gone = value.hasValue && targetGone(schedule);
    final run = item.run;
    final block = ref.watch(calendarBlockProvider);
    final off = blocked || block != null;
    Future<CalendarActionFailure?> act(
      Future<Object?> Function(CalendarApi api) action,
    ) async {
      if (blocked || !context.mounted) return null;
      onFailure(null);
      final failure = await calendarAction(context, action, ref);
      if (!context.mounted) return failure;
      ref.invalidate(calendarItemsProvider);
      ref.invalidate(schedulesProvider);
      onFailure(failure);
      return failure;
    }

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (block != null) _BlockReason(block),
        if (item.missed) ...[
          // A missed run never runs again without a choice.
          ListTile(
            title: Text(l10n.taskMissed, style: warning),
            subtitle: Text(runResultText(l10n, '${run?['result'] ?? ''}')),
          ),
          Wrap(
            spacing: 8,
            children: [
              FilledButton(
                onPressed: off
                    ? null
                    : () => act(
                        (api) => api.run(item.sourceId, runId: '${run?['id']}'),
                      ),
                child: Text(l10n.taskAllowRun),
              ),
              TextButton(
                onPressed: off
                    ? null
                    : () => act(
                        (api) => api.dismiss(item.sourceId, '${run?['id']}'),
                      ),
                child: Text(l10n.taskDismiss),
              ),
            ],
          ),
          const Divider(),
        ],
        if (gone)
          ListTile(
            leading: const Icon(LucideIcons.circlePause),
            title: Text(l10n.taskTargetGone),
          )
        else if (status == 'paused')
          ListTile(
            leading: const Icon(LucideIcons.circlePause),
            title: Text(l10n.taskPaused),
          ),
        ListTile(
          leading: const Icon(LucideIcons.folder),
          title: Text(
            '${(schedule?['workspace'] as Map?)?['name'] ?? schedule?['workspaceId'] ?? ''}',
          ),
        ),
        ListTile(
          leading: const Icon(LucideIcons.clock),
          title: Text('${schedule?['cron'] ?? ''}'),
          subtitle: Text(
            _stateText(l10n, item.state),
            style: item.missed ? warning : null,
          ),
        ),
        if ('${schedule?['prompt'] ?? ''}'.isNotEmpty)
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text('${schedule?['prompt']}'),
          ),
        Wrap(
          spacing: 8,
          children: [
            if (!gone && status == 'active')
              FilledButton.tonal(
                onPressed: off
                    ? null
                    : () => act((api) => api.run(item.sourceId)),
                child: Text(l10n.taskRunNow),
              ),
            if (!gone)
              TextButton(
                onPressed: off
                    ? null
                    : () => act(
                        (api) => api.updateSchedule(item.sourceId, {
                          'status': status == 'paused' ? 'active' : 'paused',
                        }),
                      ),
                child: Text(
                  status == 'paused' ? l10n.taskResume : l10n.taskPause,
                ),
              ),
            TextButton(
              onPressed: off || !value.hasValue
                  ? null
                  : () async {
                      CalendarActionFailure? unknown;
                      onFailure(null);
                      final saved = await showPircDialog<bool>(
                        form: true,
                        context: context,
                        barrierDismissible: false,
                        builder: (_) => TaskForm(
                          zoneOffer: zoneOffer(
                            schedule?['timezone'],
                            ref.read(calendarZoneProvider),
                            item.start.year,
                          ),
                          schedule: schedule,
                          timezone: ref.read(calendarZoneProvider).name,
                          onSubmit: (body) async {
                            final failure = await formAction(
                              context,
                              (api) => api.updateSchedule(item.sourceId, {
                                ...body,
                                // A task paused by a gone target resumes
                                // with a new one.
                                if (gone) 'status': 'active',
                              }),
                              ref,
                            );
                            if (failure?.unknown ?? false) unknown = failure;
                            return (saved: failure == null, failure: failure);
                          },
                        ),
                      );
                      if (!context.mounted) return;
                      ref.invalidate(calendarItemsProvider);
                      ref.invalidate(schedulesProvider);
                      onFailure(saved == true ? null : unknown);
                    },
              child: Text(l10n.taskEdit),
            ),
            TextButton(
              onPressed: off
                  ? null
                  : () async {
                      final failure = await act(
                        (api) => api.deleteSchedule(item.sourceId),
                      );
                      if (!context.mounted) return;
                      if (failure == null) onGone();
                    },
              child: Text(l10n.delete),
            ),
          ],
        ),
      ],
    );
  }

  static String _stateText(AppLocalizations l10n, String? state) =>
      switch (state) {
        'missed' => l10n.taskMissed,
        'planned' => l10n.taskPlanned,
        'paused' => l10n.taskPaused,
        'completed' => l10n.taskDone,
        'failed' => l10n.stepFailed,
        'running' || 'waiting_input' => l10n.stateRunning,
        _ => state ?? '',
      };
}
