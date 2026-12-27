/// What the calendar sends when an event is edited: the form starts from one
/// occurrence, and only what the user changed there goes to what is saved.
library;

import 'dart:convert';

/// The fields of an event the Gateway takes; it refuses any other.
const eventFields = [
  'title',
  'description',
  'location',
  'start',
  'end',
  'timezone',
  'allDay',
  'recurrence',
  'reminderMinutes',
];

/// [event] as the Gateway takes it back.
Map<String, Object?> eventSpec(Map<String, Object?> event) => {
  for (final field in eventFields)
    if (event.containsKey(field)) field: event[field],
};

/// A date (`YYYY-MM-DD`) or date and time (`YYYY-MM-DDTHH:mm`) of an event,
/// as a UTC [DateTime] so that no clock change gets into the arithmetic.
/// Null when [text] is not exactly that.
DateTime? wallTime(Object? text) {
  final match = RegExp(
    r'^(\d{4})-(\d{2})-(\d{2})(?:T(\d{2}):(\d{2}))?$',
  ).firstMatch('${text ?? ''}');
  if (match == null) return null;
  int part(int i) => int.parse(match[i] ?? '0');
  final time = DateTime.utc(part(1), part(2), part(3), part(4), part(5));
  return wallText(time, allDay: match[4] == null) == text ? time : null;
}

String wallText(DateTime time, {required bool allDay}) {
  String two(int n) => n.toString().padLeft(2, '0');
  final date = '${time.year}-${two(time.month)}-${two(time.day)}';
  return allDay ? date : '${date}T${two(time.hour)}:${two(time.minute)}';
}

/// [text] moved by [days] calendar days; [text] itself when it is not a date.
String shiftDays(String text, int days) {
  final time = wallTime(text);
  if (time == null) return text;
  return wallText(time.add(Duration(days: days)), allDay: text.length == 10);
}

/// The series [event] as its rule gives the occurrence that starts at
/// [start]: what "This and following" starts from.
Map<String, Object?> seriesAt(Map<String, Object?> event, String start) {
  final spec = eventSpec(event);
  final first = wallTime(spec['start']);
  final last = wallTime(spec['end']);
  final at = wallTime(start);
  if (first == null || last == null || at == null) return spec;
  return {
    ...spec,
    'start': start,
    'end': wallText(at.add(last.difference(first)), allDay: start.length == 10),
  };
}

bool _same(Object? a, Object? b) => jsonEncode(a) == jsonEncode(b);

/// [base] with the difference between [before], what the form showed, and
/// [after], what it holds now.
///
/// A new date moves [base] by as many days; a new time of day replaces its
/// time; a new length replaces its length. What the user left alone stays as
/// [base] has it, also where the form showed something else, as for an
/// occurrence that was moved by itself.
Map<String, Object?> withChanges(
  Map<String, Object?> base,
  Map<String, Object?> before,
  Map<String, Object?> after,
) {
  final result = eventSpec(base);
  for (final field in eventFields) {
    if (field == 'start' || field == 'end') continue;
    if (!_same(before[field], after[field])) result[field] = after[field];
  }
  if (before['start'] == after['start'] &&
      before['end'] == after['end'] &&
      before['allDay'] == after['allDay']) {
    return result;
  }
  final was = wallTime(before['start']);
  final wasEnd = wallTime(before['end']);
  final now = wallTime(after['start']);
  final nowEnd = wallTime(after['end']);
  final start = wallTime(base['start']);
  final end = wallTime(base['end']);
  if (was == null ||
      wasEnd == null ||
      now == null ||
      nowEnd == null ||
      start == null ||
      end == null) {
    // Something the user typed is not a time: the Gateway says so.
    return {...result, 'start': after['start'], 'end': after['end']};
  }
  final kind = before['allDay'] != after['allDay'];
  DateTime date(DateTime t) => DateTime.utc(t.year, t.month, t.day);
  final day = date(start).add(date(now).difference(date(was)));
  final clock = kind || now.difference(date(now)) != was.difference(date(was))
      ? now
      : start;
  final moved = day.add(clock.difference(date(clock)));
  final length = kind || nowEnd.difference(now) != wasEnd.difference(was)
      ? nowEnd.difference(now)
      : end.difference(start);
  final allDay = after['allDay'] == true;
  return {
    ...result,
    'start': wallText(moved, allDay: allDay),
    'end': wallText(moved.add(length), allDay: allDay),
  };
}
