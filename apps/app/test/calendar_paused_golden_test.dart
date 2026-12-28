@Tags(['golden'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/calendar/calendar_data.dart';
import 'package:pirc_app/src/calendar/calendar_screen.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/preferences.dart';

import 'support/fonts.dart';
import 'support/harness.dart';

/// A paused task beside one that runs, in the month and the list view.
final _now = DateTime(2026, 11, 25, 8);

Map<String, Object?> _task(String id, String title, int hour, String state) => {
  'id': id,
  'type': 'schedule',
  'sourceId': id,
  'title': title,
  'startAt': DateTime(2026, 11, 25, hour).millisecondsSinceEpoch,
  'endAt': DateTime(2026, 11, 25, hour).millisecondsSinceEpoch,
  'allDay': false,
  'state': state,
};

void main() {
  for (final view in [CalendarView.month, CalendarView.list]) {
    for (final width in [375.0, 1300.0]) {
      for (final mode in [ThemeMode.light, ThemeMode.dark]) {
        final name =
            'calendar_paused_${view.name}_${width.toInt()}_${mode.name}';
        appTest(name, (tester) async {
          await tester.runAsync(loadGoldenFonts);
          final gateway = FakeGateway();
          gateway.json['GET /api/calendar'] = (_) => {
            'items': [
              _task('s1', 'Check the build', 9, 'planned'),
              _task('s2', 'Weekly report', 10, 'paused'),
            ],
            'nextCursor': null,
          };
          gateway.json['GET /api/schedules'] = (_) => {
            'schedules': <Object?>[],
          };
          final container = await pumpApp(
            tester,
            gateway: gateway,
            location: '/calendar',
            width: width,
            height: goldenHeight(width),
            reduceMotion: true,
            overrides: [clockProvider.overrideWithValue(() => _now)],
          );
          container.read(themeModeProvider.notifier).select(mode);
          final position = ProviderScope.containerOf(
            tester.element(find.byType(CalendarScreen)),
          ).read(calendarPositionProvider.notifier);
          position.show(view);
          position.select(_now);
          await tester.pumpAndSettle();
          await expectLater(
            find.byType(MaterialApp),
            matchesGoldenFile('goldens/$name.png'),
          );
        });
      }
    }
  }
}
