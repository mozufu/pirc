import 'dart:math' as math;

import 'dart:async';

import 'package:flutter/material.dart' hide DrawerButton;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../cache/snapshot_reads.dart';
import '../connection/data.dart';
import '../diagnostics/shown_error.dart';
import '../shell/app_drawer.dart';
import '../format.dart';
import 'calendar_data.dart';
import 'calendar_forms.dart';
import 'calendar_month_chooser.dart';
import 'calendar_month_page.dart';
import 'calendar_weeks.dart';

/// Opens [item] in the content pane.
void openCalendarItem(BuildContext context, CalendarItem item) => context.go(
  Uri(path: '/calendar', queryParameters: {'open': item.id}).toString(),
);

/// The Calendar tab (D21–D24): month, week, day and list views, the time
/// zone under the title, marks by shape.
class CalendarScreen extends ConsumerStatefulWidget {
  const CalendarScreen({super.key});

  @override
  ConsumerState<CalendarScreen> createState() => _CalendarScreenState();
}

class _CalendarScreenState extends ConsumerState<CalendarScreen> {
  CalendarActionFailure? _failure;
  bool _checking = false;

  /// The month under the finger while the weeks move; null at rest.
  final _moving = ValueNotifier<DateTime?>(null);

  @override
  void dispose() {
    _moving.dispose();
    super.dispose();
  }

  bool get _actionBlocked => _checking || (_failure?.unknown ?? false);

  Future<void> _chooseMonth(BuildContext context) async {
    final chosen = await showCalendarMonthChooser(
      context,
      initial: switch (ref.read(calendarPositionProvider)) {
        CalendarPosition(top: _?, :final month) => month,
        CalendarPosition(:final anchor) => anchor,
      },
    );
    if (chosen == null || !context.mounted) return;
    ref
        .read(calendarPositionProvider.notifier)
        .showMonth(chosen.year, chosen.month);
  }

  void _clearFailure() {
    if (mounted && _failure != null) setState(() => _failure = null);
  }

  /// Starts a new personal event at [day] (and [hour], from a long press);
  /// only Save creates it.
  Future<void> _newEvent(DateTime day, {int? hour, int? endHour}) async {
    if (!mounted || _actionBlocked) return;
    final block = ref.read(calendarBlockProvider);
    if (block != null) {
      setState(
        () => _failure = CalendarActionFailure(
          message: _blockText(AppLocalizations.of(context), block),
          unknown: false,
        ),
      );
      return;
    }
    final start = DateTime(day.year, day.month, day.day, hour ?? 9);
    // A drag gives the end; 24 is the next midnight.
    final end = endHour != null && hour != null && endHour > hour
        ? DateTime(day.year, day.month, day.day, endHour)
        : start.add(const Duration(hours: 1));
    final timezone = ref.read(calendarZoneProvider).name;
    // One key for this form, so that saving again after a lost answer makes
    // no second event.
    final key = randomId();
    CalendarActionFailure? unknown;
    await _showForm(
      () => unknown,
      EventForm(
        timezone: timezone,
        initial: {
          'start': '${dateText(start)}T${timeText(start)}',
          'end': '${dateText(end)}T${timeText(end)}',
        },
        onSubmit: (form, change) async {
          var failure = await formAction(
            context,
            (api) => api.createEvent(key, change.after),
            ref,
          );
          if (failure != null) {
            if (failure.unknown) unknown = failure;
            if (failure.code == 'idempotency_conflict' && mounted) {
              failure = CalendarActionFailure(
                message: AppLocalizations.of(context).calendarAlreadySaved,
                unknown: false,
              );
            }
          }
          return (saved: failure == null, failure: failure);
        },
      ),
    );
  }

  Future<void> _newTask() async {
    if (!mounted || _actionBlocked) return;
    CalendarActionFailure? unknown;
    await _showForm(
      () => unknown,
      TaskForm(
        timezone: ref.read(calendarZoneProvider).name,
        onSubmit: (body) async {
          final failure = await formAction(
            context,
            (api) => api.createSchedule(body),
            ref,
          );
          if (failure?.unknown ?? false) unknown = failure;
          return (saved: failure == null, failure: failure);
        },
      ),
    );
  }

  /// Shows [form] until it has saved or the user leaves it, then reads the
  /// calendar again. A form left with an [unknown] outcome leaves its notice
  /// on the page.
  Future<void> _showForm(
    CalendarActionFailure? Function() unknown,
    Widget form,
  ) async {
    _clearFailure();
    final saved = await showPircDialog<bool>(
      form: true,
      context: context,
      barrierDismissible: false,
      builder: (_) => form,
    );
    if (!mounted) return;
    ref.invalidate(calendarItemsProvider);
    if (saved != true) setState(() => _failure = unknown());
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
    final text = Theme.of(context).textTheme;
    final colors = PircColorTokens.of(context);
    final position = ref.watch(calendarPositionProvider);
    ref.listen(calendarPositionProvider, (_, _) => _moving.value = null);
    final moves = ref.read(calendarPositionProvider.notifier);
    final items = ref.watch(calendarItemsProvider);
    final zone = ref.watch(calendarZoneProvider);
    final block = ref.watch(calendarBlockProvider);
    final blockReason = block == null ? null : _blockText(l10n, block);
    final (rangeFrom, rangeTo) = viewRange(position);
    final rangeKey =
        '${zone.epoch(rangeFrom)}:${zone.epoch(rangeTo)}:${zone.name}';
    final locale = Localizations.localeOf(context).toLanguageTag();
    String titleOf(DateTime? moving) => switch (position.view) {
      CalendarView.day => DateFormat.yMMMEd(locale).format(position.anchor),
      CalendarView.month => DateFormat.yMMMM(
        locale,
      ).format(moving ?? position.month),
      _ => DateFormat.yMMMM(locale).format(position.anchor),
    };
    return Scaffold(
      appBar: PircTopBar.appBar(
        leading: const DrawerButton(),
        centerTitle: true,
        title: l10n.tabCalendar,
        subtitle: zoneLabel(zone.name),
        textScaler: MediaQuery.textScalerOf(context),
        actions: [
          PircActionMenu<String>(
            tooltip: l10n.calendarNew,
            icon: LucideIcons.plus,
            enabled: !_actionBlocked,
            items: [
              for (final (value, label) in [
                ('event', l10n.eventNew),
                ('task', l10n.taskNew),
              ])
                PircSelectOption(
                  value: value,
                  label: label,
                  enabled: blockReason == null,
                  subtitle: blockReason,
                ),
            ],
            onSelected: (what) =>
                what == 'event' ? _newEvent(position.anchor) : _newTask(),
          ),
        ],
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
            child: Row(
              children: [
                Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: ValueListenableBuilder(
                      valueListenable: _moving,
                      builder: (context, moving, _) {
                        final title = titleOf(moving);
                        return Tooltip(
                          message: l10n.calendarChooseMonth,
                          child: Semantics(
                            button: true,
                            label: title,
                            hint: l10n.calendarChooseMonth,
                            onTap: () => _chooseMonth(context),
                            excludeSemantics: true,
                            child: InkWell(
                              key: const ValueKey('calendar-heading'),
                              borderRadius: BorderRadius.circular(
                                PircRadius.sm,
                              ),
                              onTap: () => _chooseMonth(context),
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(
                                  minHeight: PircSize.touchTargetMin,
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: PircSpacing.stackXs,
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Flexible(
                                        child: LayoutBuilder(
                                          builder: (context, space) => Text(
                                            title,
                                            style: space.maxWidth < 120
                                                ? text.titleSmall
                                                : text.titleLarge,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(
                                        width: PircSpacing.stackXs,
                                      ),
                                      Icon(
                                        LucideIcons.chevronDown,
                                        size: PircSize.iconInline,
                                        color: colors['text.muted'],
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
                IconButton(
                  tooltip: l10n.calendarPrevious,
                  icon: const Icon(LucideIcons.chevronLeft),
                  onPressed: () => moves.step(back: true),
                ),
                IconButton(
                  tooltip: l10n.calendarNext,
                  icon: const Icon(LucideIcons.chevronRight),
                  onPressed: moves.step,
                ),
                FilledButton.tonal(
                  onPressed: moves.today,
                  child: Text(l10n.calendarToday),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Segmented<CalendarView>(
              key: const ValueKey('calendar-view-switch'),
              touchMargin: PircSpacing.stackXs,
              items: [
                for (final (view, label) in [
                  (CalendarView.month, l10n.viewMonth),
                  (CalendarView.week, l10n.viewWeek),
                  (CalendarView.day, l10n.viewDay),
                  (CalendarView.list, l10n.viewList),
                ])
                  SegmentedItem(
                    view,
                    label,
                    key: ValueKey('calendar-view-${view.name}'),
                  ),
              ],
              selected: position.view,
              onSelected: moves.show,
            ),
          ),
          if (_failure != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
              child: PircInlineNotice(
                key: const ValueKey('calendar-action-error'),
                tone: _failure!.unknown
                    ? PircInlineNoticeTone.warning
                    : PircInlineNoticeTone.danger,
                text: _failure!.message,
                reference: requestReference(context, _failure!.requestId),
                actionLabel: l10n.checkStatus,
                actionKey: const ValueKey('calendar-action-check'),
                onAction: _checking ? null : _checkCalendar,
              ),
            ),
          Expanded(
            child: _CalendarBody(
              position: position,
              items: items,
              rangeKey: rangeKey,
              onMoving: (month) => _moving.value = month,
              onRest: (top) {
                _moving.value = null;
                moves.showWeeks(top);
              },
              onRetry: () => ref.invalidate(calendarItemsProvider),
              onNewEvent: _newEvent,
            ),
          ),
        ],
      ),
    );
  }
}

/// A mark by shape: dot (timed event), bar (all-day event), square (agent
/// task), warning square (missed run).
class CalendarMark extends StatelessWidget {
  const CalendarMark({super.key, required this.item});
  final CalendarItem item;

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final l10n = AppLocalizations.of(context);
    if (!item.isEvent) {
      return Semantics(
        label: item.missed
            ? l10n.taskMissed
            : item.paused
            ? l10n.taskPaused
            : l10n.taskMark,
        child: Container(
          width: 7,
          height: 7,
          color: item.missed
              ? colors['status.warning']
              : item.paused
              ? colors['text.faint']
              : colors['text.primary'],
        ),
      );
    }
    if (item.allDay) {
      return Container(
        width: 10,
        height: 4,
        decoration: BoxDecoration(
          color: colors['accent.default'],
          borderRadius: BorderRadius.circular(2),
        ),
      );
    }
    return Container(
      width: 6,
      height: 6,
      decoration: BoxDecoration(
        color: colors['accent.default'],
        shape: BoxShape.circle,
      ),
    );
  }
}

class _ItemRow extends ConsumerWidget {
  const _ItemRow({required this.item, this.dense = false});
  final CalendarItem item;
  final bool dense;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final locale = Localizations.localeOf(context).toLanguageTag();
    final time = itemTimeText(l10n, locale, item);
    final state = item.isEvent ? '' : _stateLabel(l10n, item.state);
    return ListTile(
      dense: true,
      visualDensity: dense ? VisualDensity.compact : null,
      // Keep task titles aligned with events in a mixed agenda.
      leading: item.isEvent
          ? CalendarMark(item: item)
          : const SizedBox.shrink(),
      minLeadingWidth: 12,
      title: Text(
        item.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        // A paused task stays, in grey (P88).
        style: item.paused ? TextStyle(color: colors['text.muted']) : null,
      ),
      subtitle: Text.rich(
        TextSpan(
          children: [
            TextSpan(text: time),
            if (!item.isEvent) ...[
              const TextSpan(text: ' · '),
              TextSpan(
                text: state,
                style: item.missed
                    ? TextStyle(color: colors['text.warning'])
                    : null,
              ),
            ],
          ],
        ),
      ),
      onTap: () => openCalendarItem(context, item),
    );
  }
}

String _blockText(AppLocalizations l10n, CalendarBlock block) =>
    switch (block) {
      CalendarBlock.offline => l10n.needsGateway,
      CalendarBlock.loading => l10n.calendarStillLoading,
    };

String _stateLabel(AppLocalizations l10n, String? state) => switch (state) {
  'missed' => l10n.taskMissed,
  'planned' => l10n.taskPlanned,
  'paused' => l10n.taskPaused,
  'running' || 'waiting_input' => l10n.stateRunning,
  'completed' => l10n.taskDone,
  'failed' => l10n.stepFailed,
  _ => state ?? '',
};

typedef _NewEvent =
    Future<void> Function(DateTime day, {int? hour, int? endHour});

/// Month (D21): a compact grid with marks by shape, a legend, then the
/// selected day's items. A tap selects a day; a long press opens a draft.
class _Month extends ConsumerWidget {
  const _Month({
    required this.position,
    required this.items,
    required this.onMoving,
    required this.onRest,
    required this.onNewEvent,
  });
  final CalendarPosition position;
  final List<CalendarItem> items;
  final ValueChanged<DateTime> onMoving;
  final ValueChanged<DateTime> onRest;
  final _NewEvent onNewEvent;

  @override
  Widget build(BuildContext context, WidgetRef ref) => LayoutBuilder(
    builder: (context, space) => _build(context, ref, space.maxHeight),
  );

  Widget _build(BuildContext context, WidgetRef ref, double height) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final text = Theme.of(context).textTheme;
    final (from, _) = viewRange(position);
    final today = DateUtils.dateOnly(ref.read(calendarZoneProvider).now());
    final locale = Localizations.localeOf(context).toLanguageTag();
    final selected = position.anchor;
    final selectedItems = items.where((i) => i.on(selected)).toList()
      ..sort((a, b) => a.start.compareTo(b.start));
    Widget legend(Widget mark, String label) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        mark,
        const SizedBox(width: 6),
        Text(label, style: text.bodySmall),
      ],
    );
    // The disc of a day number grows with large text, within its column.
    final dayDisc = math.max(
      30.0,
      math.min(
        44.0,
        MediaQuery.textScalerOf(context).scale(PircType.row.size) * 1.5,
      ),
    );
    final rowHeight = 56 + dayDisc - 30;
    // The page below the grid, and its weekdays, stay within reach.
    final movable =
        height >=
        monthWeeks * rowHeight +
            MediaQuery.textScalerOf(context).scale(20) +
            PircSize.touchTargetMin;
    return ListView(
      children: [
        Row(
          children: [
            for (var i = 0; i < 7; i++)
              Expanded(
                child: Center(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      DateFormat.E(locale).format(addDays(from, i)),
                      style: text.labelSmall,
                    ),
                  ),
                ),
              ),
          ],
        ),
        CalendarWeeks(
          top: from,
          rowHeight: rowHeight,
          movable: movable,
          onMoving: onMoving,
          onRest: onRest,
          week: (first, month) => Row(
            children: [
              for (var d = 0; d < 7; d++)
                Expanded(
                  child: Builder(
                    builder: (context) {
                      final day = addDays(first, d);
                      final dayItems = items.where((i) => i.on(day)).toList();
                      final inMonth = day.month == month.month;
                      final isSelected = day == selected;
                      void select() => ref
                          .read(calendarPositionProvider.notifier)
                          .select(day);
                      final cell = InkWell(
                        onTap: select,
                        onLongPress: () => onNewEvent(day),
                        child: SizedBox(
                          height: rowHeight,
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Container(
                                width: dayDisc,
                                height: dayDisc,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: isSelected
                                      ? colors['action.primary']
                                      : null,
                                ),
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(
                                    '${day.day}',
                                    style: text.bodyMedium?.copyWith(
                                      color: isSelected
                                          ? colors['action.onPrimary']
                                          : day == today
                                          ? colors['accent.default']
                                          : inMonth
                                          ? colors['text.primary']
                                          : colors['text.faint'],
                                      fontWeight: day == today || isSelected
                                          ? FontWeight.w600
                                          : null,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 4),
                              SizedBox(
                                height: 8,
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    for (final item in dayItems.take(3))
                                      Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 1.5,
                                        ),
                                        child: CalendarMark(item: item),
                                      ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                      // Read as the date with what it holds, and whether
                      // it is the chosen one.
                      return Semantics(
                        key: Key('day-${dateText(day)}'),
                        container: true,
                        button: true,
                        selected: isSelected,
                        label: l10n.calendarDayCount(
                          DateFormat.MMMEd(locale).format(day),
                          dayItems.length,
                        ),
                        excludeSemantics: true,
                        onTap: select,
                        onLongPress: () => onNewEvent(day),
                        child: cell,
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: Wrap(
            spacing: 16,
            runSpacing: 4,
            children: [
              legend(
                CalendarMark(item: CalendarItem(const {'type': 'event'})),
                l10n.legendEvent,
              ),
              legend(
                CalendarMark(
                  item: CalendarItem(const {'type': 'event', 'allDay': true}),
                ),
                l10n.eventAllDay,
              ),
              legend(
                CalendarMark(item: CalendarItem(const {'type': 'schedule'})),
                l10n.taskMark,
              ),
              legend(
                CalendarMark(
                  item: CalendarItem(const {
                    'type': 'schedule',
                    'state': 'missed',
                  }),
                ),
                l10n.taskMissed,
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Text(
            l10n.calendarDayCount(
              DateFormat.MMMEd(locale).format(selected),
              selectedItems.length,
            ),
            style: text.titleMedium,
          ),
        ),
        if (selectedItems.isEmpty)
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(l10n.emptyCalendar, style: text.bodySmall),
          ),
        for (final item in selectedItems) _ItemRow(item: item),
      ],
    );
  }
}

/// Week and list: one section per day.
class _Days extends StatelessWidget {
  const _Days({
    required this.days,
    required this.items,
    this.skipEmpty = false,
    this.emptyLabel,
  });
  final List<DateTime> days;
  final List<CalendarItem> items;
  final bool skipEmpty;
  final String? emptyLabel;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).toLanguageTag();
    final sections = [
      for (final day in days) (day, items.where((i) => i.on(day)).toList()),
    ].where((s) => !skipEmpty || s.$2.isNotEmpty).toList();
    if (sections.every((section) => section.$2.isEmpty)) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(PircSpacing.stackXl),
          child: Text(
            emptyLabel ?? l10n.emptyCalendar,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
      );
    }
    return ListView(
      children: [
        for (final (day, dayItems) in sections) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Text(
              DateFormat.MMMEd(locale).format(day),
              style: Theme.of(context).textTheme.labelMedium,
            ),
          ),
          for (final item in dayItems) _ItemRow(item: item, dense: true),
        ],
      ],
    );
  }
}

/// Day: all-day items and events of several days, then one row per hour. A long press on an hour opens
/// a draft there; holding and dragging across hours picks the range first
/// (shown while dragging), and the draft opens when the finger lifts. Only
/// Save in the draft creates the event.
class _Day extends ConsumerStatefulWidget {
  const _Day({
    required this.day,
    required this.items,
    required this.onNewEvent,
  });
  final DateTime day;
  final List<CalendarItem> items;
  final _NewEvent onNewEvent;

  @override
  ConsumerState<_Day> createState() => _DayState();
}

class _DayState extends ConsumerState<_Day> {
  final _rows = List.generate(24, (_) => GlobalKey());

  /// The hour the drag started on and the hour under the finger now.
  (int, int)? _range;

  /// The hour row under [global], or null between rows.
  int? _hourAt(Offset global) {
    for (var hour = 0; hour < 24; hour++) {
      final box = _rows[hour].currentContext?.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize) continue;
      final local = box.globalToLocal(global);
      if (local.dy >= 0 && local.dy < box.size.height) return hour;
    }
    return null;
  }

  bool _picked(int hour) {
    final range = _range;
    if (range == null) return false;
    final (a, b) = range;
    return hour >= (a < b ? a : b) && hour <= (a < b ? b : a);
  }

  void _start(int hour) => setState(() => _range = (hour, hour));

  void _move(Offset global) {
    final range = _range;
    final hour = _hourAt(global);
    if (range == null || hour == null || hour == range.$2) return;
    setState(() => _range = (range.$1, hour));
  }

  void _end() {
    final range = _range;
    setState(() => _range = null);
    if (range == null) return;
    final (a, b) = range;
    final first = a < b ? a : b;
    final last = a < b ? b : a;
    widget.onNewEvent(widget.day, hour: first, endHour: last + 1);
  }

  @override
  Widget build(BuildContext context) {
    final day = widget.day;
    final dayItems = widget.items.where((i) => i.on(day)).toList();
    bool atTop(CalendarItem item) => item.allDay || item.severalDays;
    final colors = PircColorTokens.of(context);
    return ListView(
      children: [
        for (final item in dayItems.where(atTop)) _ItemRow(item: item),
        for (var hour = 0; hour < 24; hour++)
          GestureDetector(
            key: Key('hour-$hour'),
            behavior: HitTestBehavior.opaque,
            onLongPressStart: (_) => _start(hour),
            onLongPressMoveUpdate: (details) => _move(details.globalPosition),
            onLongPressEnd: (_) => _end(),
            onLongPressCancel: () => setState(() => _range = null),
            child: Container(
              key: _rows[hour],
              constraints: const BoxConstraints(minHeight: 44),
              decoration: BoxDecoration(
                color: _picked(hour)
                    ? colors['accent.default'].withValues(alpha: 0.12)
                    : null,
                border: Border(top: BorderSide(color: colors['line.hairline'])),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 52,
                    child: Padding(
                      padding: const EdgeInsets.all(4),
                      child: Text(
                        '${hour.toString().padLeft(2, '0')}:00',
                        style: Theme.of(context).textTheme.labelSmall,
                      ),
                    ),
                  ),
                  Expanded(
                    child: Column(
                      children: [
                        for (final item in dayItems.where(
                          (i) => !atTop(i) && i.start.hour == hour,
                        ))
                          _ItemRow(item: item, dense: true),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/// The month/week/day/list body with the shared loading rules: a static
/// skeleton on the first load, a spinner only after 300 ms on a later
/// range load (keeping the previous content during the grace period), a
/// refresh keeping the original list, and a fast fade between view/empty
/// and content states.
class _CalendarBody extends StatefulWidget {
  const _CalendarBody({
    required this.position,
    required this.items,
    required this.rangeKey,
    required this.onMoving,
    required this.onRest,
    required this.onRetry,
    required this.onNewEvent,
  });

  final CalendarPosition position;
  final AsyncValue<List<CalendarItem>> items;
  final String rangeKey;
  final ValueChanged<DateTime> onMoving;
  final ValueChanged<DateTime> onRest;
  final VoidCallback onRetry;
  final _NewEvent onNewEvent;

  @override
  State<_CalendarBody> createState() => _CalendarBodyState();
}

class _CalendarBodyState extends State<_CalendarBody> {
  Timer? _spinnerTimer;
  bool _showSpinner = false;
  bool _loadedOnce = false;
  List<CalendarItem>? _cached;
  String? _cachedKey;

  /// What the month view has read: the weeks that come into view by a drag
  /// are read when it ends, and keep what is known of them until then.
  List<CalendarItem> _known = const [];

  /// The month the page slides with; moving by weeks is no new page.
  late DateTime _pageMonth = widget.position.anchor;

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(_CalendarBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  @override
  void dispose() {
    _spinnerTimer?.cancel();
    super.dispose();
  }

  void _cancelTimer() {
    _spinnerTimer?.cancel();
    _spinnerTimer = null;
  }

  void _learn(List<CalendarItem> items) {
    final (from, to) = viewRange(widget.position);
    final last = addDays(to, -1);
    final zone = items.firstOrNull?.zone ?? _known.firstOrNull?.zone;
    final read = {for (final item in items) item.id};
    _known = [
      for (final item in _known)
        if (item.zone?.name == zone?.name &&
            !read.contains(item.id) &&
            (item.days.$2.isBefore(from) || item.days.$1.isAfter(last)))
          item,
      ...items,
    ];
  }

  void _sync() {
    final position = widget.position;
    if (position.view != CalendarView.month || position.top == null) {
      _pageMonth = position.anchor;
    }
    final items = widget.items;
    final settled = items.hasValue && !items.isLoading && !items.hasError;
    if (settled) {
      if (!identical(_cached, items.value)) _learn(items.value!);
      _cached = items.value;
      _cachedKey = widget.rangeKey;
      _loadedOnce = true;
      _cancelTimer();
      _showSpinner = false;
      return;
    }
    final sameRange = _cachedKey == widget.rangeKey && _cached != null;
    if (sameRange) {
      // A refresh of the same range keeps the original list visible.
      _cancelTimer();
      _showSpinner = false;
      return;
    }
    final failed =
        items.hasError && !items.isLoading && items.error is! NotConnected;
    if (failed) {
      _cancelTimer();
      _showSpinner = false;
      return;
    }
    if (!_loadedOnce) {
      // First load: a static skeleton, never a delayed spinner.
      _cancelTimer();
      _showSpinner = false;
      return;
    }
    if (_showSpinner || _spinnerTimer != null) return;
    _spinnerTimer = Timer(const Duration(milliseconds: 300), () {
      if (!mounted) return;
      _spinnerTimer = null;
      setState(() => _showSpinner = true);
    });
  }

  List<DateTime> _daysOf(CalendarPosition position) {
    final (from, to) = viewRange(position);
    return [
      for (var d = from; d.isBefore(to); d = addDays(d, 1))
        DateUtils.dateOnly(d),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final position = widget.position;
    final items = widget.items;
    final sameRange = _cachedKey == widget.rangeKey && _cached != null;
    final failed =
        items.hasError && !items.isLoading && items.error is! NotConnected;
    final previous = _cached;
    final month = position.view == CalendarView.month;
    // Weeks that the finger brought in fill up where they are.
    final byWeeks = month && position.top != null;
    final showPrevious =
        previous != null && !sameRange && (!_showSpinner || byWeeks) && !failed;
    String contentKey(List<CalendarItem> items) => month
        ? 'content-month'
        : 'content-${position.view.name}-${items.isEmpty ? 'empty' : 'items'}';

    final policy = PircMotionPolicy.of(context);
    String stateKey;
    Widget child;

    if (sameRange) {
      stateKey = contentKey(_cached!);
      child = _views(context, position, month ? _known : _cached!);
    } else if (failed) {
      stateKey = 'error';
      child = Center(
        key: const ValueKey('calendar-error'),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextButton(
              onPressed: widget.onRetry,
              child: Text('${l10n.listFailed} ${l10n.retry}'),
            ),
            ...requestIdLines(shownRequestId(items.error)),
          ],
        ),
      );
    } else if (showPrevious) {
      // During the 300 ms grace period the previous range stays visible.
      stateKey = contentKey(previous);
      child = _views(context, position, month ? _known : previous);
    } else if (_showSpinner) {
      stateKey = 'spinner';
      child = const Center(
        key: ValueKey('calendar-spinner'),
        child: PircSpinner(size: PircProgressSize.block),
      );
    } else {
      stateKey = 'skeleton';
      child = const _CalendarSkeleton();
    }

    final body = policy.isOff
        ? child
        : _FastFade(key: ValueKey('calendar-state-$stateKey'), child: child);

    return CalendarMonthPage(month: _pageMonth, child: body);
  }

  Widget _views(
    BuildContext context,
    CalendarPosition position,
    List<CalendarItem> items,
  ) {
    final l10n = AppLocalizations.of(context);
    return switch (position.view) {
      CalendarView.month => _Month(
        position: position,
        items: items,
        onMoving: widget.onMoving,
        onRest: widget.onRest,
        onNewEvent: widget.onNewEvent,
      ),
      CalendarView.week => _Days(
        days: _daysOf(position),
        items: items,
        emptyLabel: l10n.calendarWeekEmpty,
      ),
      CalendarView.day => _Day(
        day: position.anchor,
        items: items,
        onNewEvent: widget.onNewEvent,
      ),
      CalendarView.list => _Days(
        days: _daysOf(position),
        items: items,
        skipEmpty: true,
      ),
    };
  }
}

/// A static month-grid placeholder: weekday bones and six rows of circles
/// and short bars. It never loops, so reduced motion and the first load
/// look the same.
class _CalendarSkeleton extends StatelessWidget {
  const _CalendarSkeleton();

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final bone = colors['surface.subtle'];
    Widget box(double width, double height, {bool circle = false}) => Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: bone,
        shape: circle ? BoxShape.circle : BoxShape.rectangle,
        borderRadius: circle ? null : BorderRadius.circular(height / 2),
      ),
    );
    return ExcludeSemantics(
      key: const ValueKey('calendar-skeleton'),
      child: ListView(
        physics: const NeverScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(8, 12, 8, 16),
        children: [
          Row(
            children: [
              for (var i = 0; i < 7; i++)
                Expanded(child: Center(child: box(20, 8))),
            ],
          ),
          const SizedBox(height: 12),
          for (var week = 0; week < 6; week++)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Row(
                children: [
                  for (var day = 0; day < 7; day++)
                    Expanded(
                      child: Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            box(30, 30, circle: true),
                            const SizedBox(height: 5),
                            box(14, 4),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// The 150 ms fade for calendar view, empty and content state changes:
/// the standard ease with full motion, linear under reduced motion. Off
/// returns the child without this wrapper.
class _FastFade extends StatefulWidget {
  const _FastFade({super.key, required this.child});

  final Widget child;

  @override
  State<_FastFade> createState() => _FastFadeState();
}

class _FastFadeState extends State<_FastFade>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: PircMotion.fast,
  );
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final policy = PircMotionPolicy.of(context);
    _controller.duration = policy.fadeDuration;
    if (!_started) {
      _started = true;
      if (policy.isOff) {
        _controller.value = 1;
      } else {
        _controller.forward(from: 0);
      }
    } else if (policy.isOff) {
      _controller.value = 1;
    } else if (!_controller.isAnimating && _controller.value < 1) {
      _controller.forward();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final policy = PircMotionPolicy.of(context);
    return AnimatedBuilder(
      animation: _controller,
      child: widget.child,
      builder: (context, child) => Opacity(
        opacity: policy.fadeCurve
            .transform(_controller.value.clamp(0.0, 1.0))
            .clamp(0.0, 1.0),
        child: child,
      ),
    );
  }
}
