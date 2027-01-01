import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:pirc_client/pirc_client.dart';

import '../../l10n/app_localizations.dart';
import '../cache/snapshot_reads.dart';
import '../connection/connection.dart';
import '../connection/data.dart';
import '../connection/hints.dart';
import '../format.dart';
import 'calendar_edit.dart';
import '../platform/time_zone.dart';
import '../preferences.dart';

enum CalendarView { month, week, day, list }

@immutable
class CalendarPosition {
  const CalendarPosition(this.view, this.anchor, [this.top]);
  final CalendarView view;

  /// A day in the shown range (local date, no time).
  final DateTime anchor;

  /// The first day of the month view after it was moved by weeks; null while
  /// it shows [anchor]'s month.
  final DateTime? top;

  /// The month that the title names.
  DateTime get month =>
      top == null ? DateTime(anchor.year, anchor.month) : monthOfWeeks(top!);
}

/// How many weeks the month view shows.
const monthWeeks = 6;

/// The first day of [day]'s week, which starts on [first] (a
/// [DateTime.weekday]).
DateTime weekOf(DateTime day, {int first = DateTime.sunday}) =>
    addDays(DateUtils.dateOnly(day), -((day.weekday - first) % 7));

/// The month that most days of the month view belong to when it starts on
/// [top].
DateTime monthOfWeeks(DateTime top) {
  final days = <(int, int), int>{};
  for (var i = 0; i < monthWeeks * 7; i++) {
    final day = addDays(top, i);
    days.update((day.year, day.month), (n) => n + 1, ifAbsent: () => 1);
  }
  final (year, month) = days.entries
      .reduce((a, b) => b.value > a.value ? b : a)
      .key;
  return DateTime(year, month);
}

final calendarPositionProvider =
    NotifierProvider<CalendarPositionNotifier, CalendarPosition>(
      CalendarPositionNotifier.new,
    );

class CalendarPositionNotifier extends Notifier<CalendarPosition> {
  @override
  CalendarPosition build() => CalendarPosition(
    CalendarView.month,
    DateUtils.dateOnly(ref.read(calendarZoneProvider).now()),
  );

  void show(CalendarView view) {
    final (from, to) = viewRange(state);
    final day = state.anchor;
    // Another view opens where the month view was moved to.
    final seen = !day.isBefore(from) && day.isBefore(to);
    state = CalendarPosition(view, seen ? day : state.month);
  }

  /// Selects [day] in the current view. Weeks the user moved to stay.
  void select(DateTime day) =>
      state = CalendarPosition(state.view, DateUtils.dateOnly(day), state.top);

  /// The month view stands still with the week of [top] first.
  void showWeeks(DateTime top) {
    if (state.view != CalendarView.month || viewRange(state).$1 == top) return;
    state = CalendarPosition(state.view, state.anchor, top);
  }

  void openDay(DateTime day) =>
      state = CalendarPosition(CalendarView.day, DateUtils.dateOnly(day));

  void today() => state = CalendarPosition(
    state.view,
    DateUtils.dateOnly(ref.read(calendarZoneProvider).now()),
  );

  /// Shows [year]/[month] in the current view, keeping the current day where
  /// that month has it and clamping it to the month's last day otherwise.
  void showMonth(int year, int month) {
    final a = state.anchor;
    final first = DateTime(year, month, 1);
    final day = a.day > _daysInMonth(first.year, first.month)
        ? _daysInMonth(first.year, first.month)
        : a.day;
    state = CalendarPosition(
      state.view,
      DateTime(first.year, first.month, day),
    );
  }

  /// The next (or, with [back], the previous) range.
  void step({bool back = false}) {
    final a = state.anchor;
    final sign = back ? -1 : 1;
    final next = switch (state.view) {
      CalendarView.month => DateTime(
        state.month.year,
        state.month.month + sign,
      ),
      CalendarView.week => addDays(a, 7 * sign),
      CalendarView.day => addDays(a, sign),
      CalendarView.list => addDays(a, 30 * sign),
    };
    state = CalendarPosition(state.view, DateUtils.dateOnly(next));
  }
}

int _daysInMonth(int year, int month) => DateTime(year, month + 1, 0).day;

/// The first and last+1 day a view shows. Weeks start on Sunday.
(DateTime, DateTime) viewRange(CalendarPosition position) {
  final a = position.anchor;
  final top = position.top ?? weekOf(DateTime(a.year, a.month));
  return switch (position.view) {
    CalendarView.month => (top, addDays(top, monthWeeks * 7)),
    CalendarView.week => (weekOf(a), addDays(weekOf(a), 7)),
    CalendarView.day => (a, addDays(a, 1)),
    CalendarView.list => (a, addDays(a, 30)),
  };
}

/// This device's offset as the Gateway reads a time zone (`+08:00`).
String zoneOffset(DateTime now) => offsetText(now.timeZoneOffset);

/// [offset] as the Gateway reads a time zone (`+08:00`, `-03:30`).
String offsetText(Duration offset) {
  final sign = offset.isNegative ? '-' : '+';
  final minutes = offset.inMinutes.abs();
  String two(int n) => n.toString().padLeft(2, '0');
  return '$sign${two(minutes ~/ 60)}:${two(minutes % 60)}';
}

/// `+05:30` as a duration; null when it is not an offset.
Duration? parseOffset(String text) {
  final match = RegExp(r'^([+-])(\d{2}):(\d{2})$').firstMatch(text);
  if (match == null) return null;
  final minutes = int.parse(match[2]!) * 60 + int.parse(match[3]!);
  return Duration(minutes: match[1] == '-' ? -minutes : minutes);
}

/// The calendar's time zone (the general setting): the device's own, or a
/// fixed offset. The device's own goes by its IANA name, so that what is made
/// in it follows its clock changes. Times are shown as "wall" [DateTime]s in that zone: local
/// [DateTime] values whose fields are the zone's date and clock time.
@immutable
class CalendarZone {
  const CalendarZone(this.fixed, this.clock, [this.device]);

  /// The fixed offset, or null for the device's time zone.
  final Duration? fixed;
  final DateTime Function() clock;

  /// The IANA name of the device's zone, where it is known.
  final String? device;

  /// The zone as the Gateway reads it.
  String get name =>
      fixed == null ? device ?? zoneOffset(clock()) : offsetText(fixed!);

  /// The instant [millis] as a wall time in this zone.
  DateTime wall(int millis) {
    if (fixed == null) return DateTime.fromMillisecondsSinceEpoch(millis);
    final t = DateTime.fromMillisecondsSinceEpoch(
      millis,
      isUtc: true,
    ).add(fixed!);
    return DateTime(t.year, t.month, t.day, t.hour, t.minute, t.second);
  }

  /// The instant of the wall time [wall] in this zone.
  int epoch(DateTime wall) => fixed == null
      ? wall.millisecondsSinceEpoch
      : DateTime.utc(
          wall.year,
          wall.month,
          wall.day,
          wall.hour,
          wall.minute,
          wall.second,
        ).subtract(fixed!).millisecondsSinceEpoch;

  /// The current wall time in this zone.
  DateTime now() => wall(clock().millisecondsSinceEpoch);
}

final calendarZoneProvider = Provider<CalendarZone>((ref) {
  final saved = ref.watch(timeZoneProvider);
  return CalendarZone(
    saved == null ? null : parseOffset(saved),
    ref.watch(clockProvider),
    saved == null ? ref.watch(deviceZoneProvider) : null,
  );
});

/// One calendar item: a personal event occurrence or an agent task run.
@immutable
class CalendarItem {
  const CalendarItem(this.json, [this.zone]);
  final Map<String, Object?> json;

  /// The zone its times are shown in; null is the device's.
  final CalendarZone? zone;

  String get id => '${json['id']}';
  bool get isEvent => json['type'] == 'event';
  String get sourceId => '${json['sourceId']}';
  String get title => '${json['title'] ?? ''}';
  bool get allDay => json['allDay'] == true;
  String? get originalStart => json['originalStart'] as String?;
  int? get revision => (json['revision'] as num?)?.toInt();
  DateTime get start => _wall(json['startAt']);
  DateTime get end => _wall(json['endAt']);

  DateTime _wall(Object? millis) {
    final value = (millis as num?)?.toInt() ?? 0;
    return zone?.wall(value) ?? DateTime.fromMillisecondsSinceEpoch(value);
  }

  /// Run state for tasks: planned, running, waiting_input, completed,
  /// failed, missed, dismissed, skipped.
  String? get state => json['state'] as String?;
  bool get missed => state == 'missed';
  bool get paused => state == 'paused';
  Map<String, Object?>? get schedule =>
      (json['schedule'] as Map?)?.cast<String, Object?>();
  Map<String, Object?>? get run =>
      (json['run'] as Map?)?.cast<String, Object?>();
  Map<String, Object?>? get event =>
      (json['event'] as Map?)?.cast<String, Object?>();
  bool get recurring => event?['recurrence'] != null;

  /// This occurrence as an event: [event] holds the start and end of the
  /// series, so they are replaced by the occurrence's own.
  Map<String, Object?> get occurrenceEvent => {
    ...?event,
    'start': ?(json['start'] as String?),
    'end': ?(json['end'] as String?),
  };

  /// The first and last day it stands on. An all-day `endDate` is
  /// exclusive, and midnight belongs to the day before.
  (DateTime, DateTime) get days {
    if (allDay && json['startDate'] is String && json['endDate'] is String) {
      final s = DateTime.parse('${json['startDate']}');
      final e = DateTime.parse('${json['endDate']}');
      return (s, DateTime(e.year, e.month, e.day - 1));
    }
    final first = DateUtils.dateOnly(start);
    final last = end.isAfter(start)
        ? DateUtils.dateOnly(end.subtract(const Duration(seconds: 1)))
        : first;
    return (first, last);
  }

  bool get severalDays => days.$1 != days.$2;

  bool on(DateTime day) {
    final d = DateUtils.dateOnly(day);
    final (first, last) = days;
    return !d.isBefore(first) && !d.isAfter(last);
  }
}

/// The device's zone, offered for something saved with a fixed offset that is
/// one of that zone's own in [year]. Null where there is nothing to offer: the
/// times on the clock would move with any other zone.
String? zoneOffer(Object? saved, CalendarZone zone, int year) {
  final offset = parseOffset('${saved ?? ''}');
  final own = zone.fixed == null ? zone.device : null;
  if (offset == null || own == null) return null;
  final used = [
    DateTime(year, 1, 1).timeZoneOffset,
    DateTime(year, 7, 1).timeZoneOffset,
  ];
  return used.contains(offset) ? own : null;
}

/// A time zone name as it is shown: `UTC+08:00`, `America/New_York`.
String zoneLabel(String name) => parseOffset(name) == null ? name : 'UTC$name';

/// The time zone of a timed event whose clock times are not the calendar's:
/// `+08:00` in an `Asia/Taipei` calendar is not named.
String? foreignZone(CalendarItem item, CalendarZone zone) {
  final own = item.event?['timezone'] as String?;
  if (item.allDay || own == null || own == zone.name) return null;
  // The occurrence's times in its own zone, against the same instants here.
  final same =
      item.json['start'] == wallText(item.start, allDay: false) &&
      item.json['end'] == wallText(item.end, allDay: false);
  return same ? null : own;
}

/// When [item] happens, with both dates when it lasts several days.
String itemTimeText(AppLocalizations l10n, String locale, CalendarItem item) {
  final date = DateFormat.MMMEd(locale);
  if (item.allDay) {
    final (first, last) = item.days;
    return first == last
        ? l10n.eventAllDay
        : l10n.eventAllDaySpan(date.format(first), date.format(last));
  }
  if (!item.severalDays) return DateFormat.Hm(locale).format(item.start);
  String at(DateTime t) =>
      '${date.format(t)} ${DateFormat.Hm(locale).format(t)}';
  return '${at(item.start)} – ${at(item.end)}';
}

/// The items of the shown range; read again on `schedules_changed` (which
/// the Gateway also sends for calendar changes).
final calendarItemsProvider = FutureProvider<List<CalendarItem>>((ref) async {
  watchHint(ref, 'schedules_changed');
  final (from, to) = ref.watch(calendarPositionProvider.select(viewRange));
  final zone = ref.watch(calendarZoneProvider);
  final items = await snapshotRead(
    ref,
    key: SnapshotKeys.calendar(zone.epoch(from), zone.epoch(to), zone.name),
    keep: savedCalendarRanges,
    read: (api) => CalendarApi(
      api,
    ).items(from: zone.epoch(from), to: zone.epoch(to), timezone: zone.name),
  );
  return [for (final item in items) CalendarItem(item, zone)];
});

/// Why nothing in the calendar can be changed now; null when it can.
enum CalendarBlock { offline, loading }

/// The calendar takes changes while the Gateway is reachable and the shown
/// range is its live answer.
final calendarBlockProvider = Provider<CalendarBlock?>((ref) {
  final online = ref.watch(
    connectionProvider.select((s) => s.phase == ConnectionPhase.online),
  );
  if (!online) return CalendarBlock.offline;
  final (from, to) = ref.watch(calendarPositionProvider.select(viewRange));
  final zone = ref.watch(calendarZoneProvider);
  final loaded = ref.watch(calendarItemsProvider.select((v) => v.hasValue));
  final stale = ref.watch(
    snapshotStaleProvider(
      SnapshotKeys.calendar(zone.epoch(from), zone.epoch(to), zone.name),
    ),
  );
  return !loaded || stale ? CalendarBlock.loading : null;
});

/// Agent tasks, for the task list and forms; read again on
/// `schedules_changed`.
final schedulesProvider = FutureProvider<List<Map<String, Object?>>>((ref) {
  watchHint(ref, 'schedules_changed');
  return CalendarApi(requireApi(ref)).schedules();
});

/// A task whose target project is gone: the Gateway pauses it and lists its
/// workspace without `mode`/`available`.
bool targetGone(Map<String, Object?>? schedule) {
  final workspace = schedule?['workspace'];
  return workspace == null ||
      (workspace is Map &&
          (!workspace.containsKey('available') ||
              workspace['available'] == false));
}
