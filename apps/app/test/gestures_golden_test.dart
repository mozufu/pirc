@Tags(['golden'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/preferences.dart';

import 'support/chat_fixtures.dart';
import 'support/fonts.dart';
import 'support/harness.dart';

final _now = DateTime(2026, 11, 25, 11);

Map<String, Object?> _event(DateTime start, String title) => {
  'id': 'event:${start.toIso8601String()}',
  'type': 'event',
  'sourceId': title,
  'title': title,
  'startAt': start.millisecondsSinceEpoch,
  'endAt': start.add(const Duration(hours: 1)).millisecondsSinceEpoch,
  'timeZone': 'Asia/Taipei',
  'allDay': false,
};

FakeGateway _gateway() {
  final gateway = ChatFixture().install();
  gateway.json['GET /api/schedules'] = (_) => {'schedules': <Object?>[]};
  gateway.json['GET /api/calendar'] = (_) => {
    'items': [
      _event(DateTime(2026, 11, 25, 14), 'Dentist'),
      _event(DateTime(2026, 12, 16, 9), 'Review'),
      _event(DateTime(2026, 12, 31, 20), 'Dinner'),
    ],
    'nextCursor': null,
  };
  return gateway;
}

void main() {
  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    Future<void> pump(WidgetTester tester, String location) async {
      await tester.runAsync(loadGoldenFonts);
      final container = await pumpApp(
        tester,
        gateway: _gateway(),
        width: 375,
        height: goldenHeight(375),
        location: location,
        overrides: [clockProvider.overrideWithValue(() => _now)],
        settle: false,
      );
      container.read(themeModeProvider.notifier).select(mode);
      // The list of chats never settles: a pot works in it.
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
    }

    Future<void> shot(String name) => expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/${name}_375_${mode.name}.png'),
    );

    appTest('a tab under the finger, ${mode.name}', (tester) async {
      await pump(tester, '/chat');
      final gesture = await tester.startGesture(const Offset(300, 450));
      await gesture.moveBy(const Offset(-20, 0));
      for (var i = 0; i < 5; i++) {
        await gesture.moveBy(const Offset(-30, 0));
        await tester.pump(const Duration(milliseconds: 60));
      }
      await shot('tab_swipe');
      await gesture.up();
      await tester.pump(const Duration(seconds: 1));
    });

    appTest('a month between two weeks and at rest, ${mode.name}', (
      tester,
    ) async {
      await pump(tester, '/calendar');
      final grid = tester.getRect(find.byKey(const ValueKey('calendar-weeks')));
      final gesture = await tester.startGesture(
        grid.bottomCenter.translate(0, -8),
      );
      await gesture.moveBy(const Offset(0, -20));
      await gesture.moveBy(const Offset(0, -56 * 3.5));
      await tester.pump();
      await shot('calendar_weeks_moving');
      await gesture.moveBy(const Offset(0, -56 * .3));
      await tester.pump(const Duration(milliseconds: 200));
      await gesture.up();
      await tester.pumpAndSettle();
      await shot('calendar_weeks');
    });
  }
}
