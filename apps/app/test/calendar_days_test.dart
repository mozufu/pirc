// Days counted around a clock change. The clock changes are those of the zone
// the test process runs in; CI runs this file in New York and in London, where
// the dates below are those changes.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/l10n/app_localizations.dart';
import 'package:pirc_app/src/activity/activity_screen.dart';
import 'package:pirc_app/src/calendar/calendar_data.dart';
import 'package:pirc_app/src/calendar/calendar_forms.dart';
import 'package:pirc_app/src/chat/thread_view.dart';
import 'package:pirc_app/src/format.dart';

import 'support/harness.dart';

/// The days each zone's clocks change on: New York, then London.
final _changes = [
  DateTime(2027, 3, 14),
  DateTime(2027, 11, 7),
  DateTime(2027, 3, 28),
  DateTime(2027, 10, 31),
];

void main() {
  test('a month shows 42 different days in order', () {
    for (final month in [DateTime(2027, 10), DateTime(2027, 11)]) {
      final (from, to) = viewRange(CalendarPosition(CalendarView.month, month));
      final days = [for (var i = 0; i < 42; i++) addDays(from, i)];
      expect(to, addDays(from, 42), reason: '$month');
      expect(days.map((d) => (d.month, d.day)).toSet(), hasLength(42));
      expect(days.every((d) => d.hour == 0), isTrue, reason: '$month');
    }
  });

  test('a week has seven days and Next goes one day on', () {
    for (final change in _changes) {
      final (from, to) = viewRange(CalendarPosition(CalendarView.week, change));
      expect(daysBetween(from, to), 7, reason: '$change');
      expect((to.weekday, to.hour), (DateTime.sunday, 0), reason: '$change');
      for (final view in CalendarView.values) {
        final (start, end) = viewRange(CalendarPosition(view, change));
        expect((start.hour, end.hour), (0, 0), reason: '$view $change');
      }
    }
  });

  for (final month in [DateTime(2027, 10), DateTime(2027, 11)]) {
    appTest('the month view shows each day of ${month.month}/2027 once', (
      tester,
    ) async {
      final g = FakeGateway();
      g.json['GET /api/calendar'] = (_) => {
        'items': <Object?>[],
        'nextCursor': null,
      };
      final container = await pumpApp(
        tester,
        gateway: g,
        location: '/calendar',
      );
      container.read(calendarPositionProvider.notifier).select(month);
      await tester.pumpAndSettle();
      final (from, _) = viewRange(container.read(calendarPositionProvider));
      for (var i = 0; i < 42; i++) {
        final day = dateText(addDays(from, i));
        expect(find.byKey(Key('day-$day')), findsOneWidget, reason: day);
      }
    });
  }

  testWidgets('yesterday is yesterday after the clocks change', (tester) async {
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (inner) {
            context = inner;
            return const SizedBox();
          },
        ),
      ),
    );
    for (final change in _changes) {
      final then = DateTime(change.year, change.month, change.day, 18);
      final next = addDays(change, 1).add(const Duration(hours: 9));
      final millis = then.millisecondsSinceEpoch;
      expect(
        listTime(context, millis, now: next),
        'Yesterday',
        reason: 'lists, $change',
      );
      expect(
        dayLine(context, millis, next),
        'Yesterday 18:00',
        reason: 'chat, $change',
      );
      expect(
        activityDayLabel(context, then, next),
        'Yesterday',
        reason: 'activity, $change',
      );
    }
  });
}
