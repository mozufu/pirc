import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_app/src/calendar/calendar_data.dart';
import 'package:pirc_app/src/calendar/calendar_detail.dart';
import 'package:pirc_app/src/calendar/calendar_edit.dart';
import 'package:pirc_app/src/calendar/calendar_month_swipe.dart';
import 'package:pirc_app/src/router.dart';
import 'package:pirc_app/src/calendar/calendar_screen.dart';
import 'package:pirc_app/src/connection/connection.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/platform/time_zone.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/harness.dart';
import 'support/session_fixture.dart';

const _menuKey = ValueKey<String>('pirc-select-menu');

/// Wednesday 25 November 2026, 11:00 local.
final _now = DateTime(2026, 11, 25, 11);
int _at(int day, int hour) =>
    DateTime(2026, 11, day, hour).millisecondsSinceEpoch;

Map<String, Object?> _event({bool recurring = false, int day = 25}) => {
  'id': 'event:e1:2026-11-${day}T14:00',
  'type': 'event',
  'sourceId': 'e1',
  'title': 'Dentist',
  'startAt': _at(day, 14),
  'endAt': _at(day, 15),
  'allDay': false,
  'timezone': '+08:00',
  'revision': 3,
  'originalStart': '2026-11-${day}T14:00',
  'event': {
    'id': 'e1',
    'title': 'Dentist',
    'start': '2026-11-${day}T14:00',
    'end': '2026-11-${day}T15:00',
    'timezone': '+08:00',
    'allDay': false,
    'recurrence': recurring ? {'frequency': 'weekly'} : null,
  },
};

final _allDay = {
  'id': 'event:e2:2026-11-26',
  'type': 'event',
  'sourceId': 'e2',
  'title': 'Holiday',
  'startAt': _at(26, 0),
  'endAt': _at(27, 0),
  'allDay': true,
  'startDate': '2026-11-26',
  'endDate': '2026-11-27',
  'revision': 1,
  'originalStart': '2026-11-26',
  'event': {'id': 'e2', 'title': 'Holiday', 'allDay': true},
};

Map<String, Object?> _task({String state = 'planned', bool missed = false}) => {
  'id': missed ? 'run:r1' : 'schedule:s1:${_at(25, 9)}',
  'type': 'schedule',
  'sourceId': 's1',
  'title': 'Check tests',
  'startAt': _at(25, 9),
  'endAt': _at(25, 9),
  'allDay': false,
  'state': missed ? 'missed' : state,
  'schedule': {'id': 's1', 'title': 'Check tests', 'cron': '0 9 * * *'},
  if (missed)
    'run': {
      'id': 'r1',
      'status': 'missed',
      'result': 'The gateway was not running at this time.',
    },
};

Map<String, Object?> _scheduleView({bool gone = false}) => {
  'schedule': {
    'id': 's1',
    'title': 'Check tests',
    'prompt': 'Run the tests',
    'cron': '0 9 * * *',
    'timezone': '-05:00',
    'status': gone ? 'paused' : 'active',
    'workspaceId': gone ? 'old:ws' : 'laptop:pirc',
    'workspace': gone
        ? {
            'id': 'old:ws',
            'name': 'old:ws',
            'kind': null,
            'node': null,
            'online': false,
          }
        : {
            'id': 'laptop:pirc',
            'name': 'pirc',
            'mode': 'default',
            'available': true,
          },
  },
  'runs': <Object?>[],
};

Future<FakeGateway> _calendar(
  WidgetTester tester, {
  List<Map<String, Object?>>? items,
  String location = '/calendar',
  bool gone = false,
  Map<String, Object> prefs = const {},
  Future<ApiResponse?> Function(ApiRequest request)? calendarResponse,
  bool settle = true,
  bool reduceMotion = false,
  String? deviceZone,
}) async {
  final g = FakeGateway();
  if (calendarResponse != null) {
    g.routes.add(
      (r) => r.method == 'GET' && r.path == '/api/calendar'
          ? calendarResponse(r)
          : null,
    );
  } else {
    g.json['GET /api/calendar'] = (_) => {
      'items': items ?? [_event(), _allDay, _task()],
      'nextCursor': null,
    };
  }
  // The series: the event of the first item, where it has one.
  final series = items?.first['event'] ?? _event(recurring: false)['event']!;
  g.json['GET /api/calendar/events/e1'] = (_) => {
    'event': {...(series as Map), 'revision': 3},
  };
  g.json['GET /api/schedules'] = (_) => {'schedules': <Object?>[]};
  g.json['GET /api/schedules/s1'] = (_) => _scheduleView(gone: gone);
  g.json['GET /api/workspaces'] = (_) => {
    'workspaces': [
      {'id': 'laptop:pirc', 'hostId': 'h', 'displayName': 'pirc'},
    ],
  };
  g.routes.add((r) {
    if (r.path.startsWith('/api/calendar/events') ||
        r.path.startsWith('/api/schedules')) {
      return reply(r.method == 'DELETE' ? 204 : 200, {
        'event': {'id': 'e1'},
        'schedule': {'id': 's1'},
        'run': {'id': 'r1'},
      });
    }
    return null;
  });
  await pumpApp(
    tester,
    gateway: g,
    width: 1300,
    location: location,
    saved: Saved(
      prefs: {PrefKeys.gatewayUrl: 'https://gateway.test/', ...prefs},
    ),
    overrides: [
      clockProvider.overrideWithValue(() => _now),
      initialDeviceZoneProvider.overrideWithValue(deviceZone),
    ],
    settle: settle,
    reduceMotion: reduceMotion,
  );
  return g;
}

/// The fourth day of a daily series that began on 22 November: the event of
/// the item keeps the series' own start, as the Gateway sends it.
Map<String, Object?> _fourthDay({String? moved}) => {
  ..._event(recurring: true),
  'start': moved ?? '2026-11-25T14:00',
  'end': moved == null ? '2026-11-25T15:00' : '2026-11-25T17:00',
  'event': {
    'id': 'e1',
    'title': 'Dentist',
    'start': '2026-11-22T14:00',
    'end': '2026-11-22T15:00',
    'timezone': '+08:00',
    'allDay': false,
    'recurrence': {'frequency': 'daily'},
  },
};

String _field(WidgetTester tester, String key) =>
    tester.widget<TextField>(find.byKey(Key(key))).controller!.text;

/// The Gateway stops answering and the app reconnects in vain.
Future<void> _goOffline(WidgetTester tester, FakeGateway g) async {
  g.sendError = const TransportException('gone');
  final container = ProviderScope.containerOf(
    tester.element(find.byType(CalendarScreen)),
  );
  unawaited(container.read(connectionProvider.notifier).start());
  await tester.pumpAndSettle();
  expect(container.read(connectionProvider).phase, ConnectionPhase.offline);
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  appTest('editing a later occurrence starts from its own dates', (
    tester,
  ) async {
    await _calendar(
      tester,
      items: [_fourthDay()],
      location: '/calendar?open=event:e1:2026-11-25T14:00',
    );
    await _tap(tester, find.text('Edit'));
    expect(_field(tester, 'event-start-date'), '2026-11-25');
    expect(_field(tester, 'event-end-date'), '2026-11-25');
  });

  for (final (scope, label, start) in [
    ('occurrence', 'This one', '2026-11-25T14:00'),
    ('following', 'This and later ones', '2026-11-25T14:00'),
    ('series', 'The whole series', '2026-11-22T14:00'),
  ]) {
    appTest('a title changed from the fourth day keeps the $scope dates', (
      tester,
    ) async {
      final g = await _calendar(
        tester,
        items: [_fourthDay()],
        location: '/calendar?open=event:e1:2026-11-25T14:00',
      );
      await _tap(tester, find.text('Edit'));
      await tester.enterText(find.byKey(const Key('event-title')), 'Renamed');
      await _tap(tester, find.byKey(const ValueKey('event-save')));
      await _tap(tester, find.text(label));
      final sent = g.sent('PATCH', '/api/calendar/events/e1').single.json!;
      final event = (sent as Map)['event'] as Map;
      expect(sent['scope'], scope);
      expect(
        (event['title'], event['start'], event['end'], event['timezone']),
        ('Renamed', start, start.replaceFirst('T14', 'T15'), '+08:00'),
      );
    });
  }

  appTest('All from a moved occurrence leaves the series where it was', (
    tester,
  ) async {
    final g = await _calendar(
      tester,
      items: [_fourthDay(moved: '2026-11-25T16:00')],
      location: '/calendar?open=event:e1:2026-11-25T14:00',
    );
    await _tap(tester, find.text('Edit'));
    await tester.enterText(find.byKey(const Key('event-title')), 'Renamed');
    await _tap(tester, find.byKey(const ValueKey('event-save')));
    await _tap(tester, find.text('The whole series'));
    final sent = g.sent('PATCH', '/api/calendar/events/e1').single.json!;
    final event = (sent as Map)['event'] as Map;
    expect(
      (event['title'], event['start'], event['end']),
      ('Renamed', '2026-11-22T14:00', '2026-11-22T15:00'),
    );
  });

  test('a changed date, time or length reaches the series; the rest stays', () {
    const series = {
      'title': 'Dentist',
      'start': '2026-11-22T14:00',
      'end': '2026-11-22T15:00',
      'allDay': false,
    };
    const shown = {
      'title': 'Dentist',
      'start': '2026-11-25T16:00',
      'end': '2026-11-25T17:00',
      'allDay': false,
    };
    Map<String, Object?> edit(Map<String, Object?> changed) =>
        withChanges(series, shown, {...shown, ...changed});
    String times(Map<String, Object?> spec) =>
        '${spec['start']} ${spec['end']}';

    expect(
      times(edit({'start': '2026-11-26T16:00', 'end': '2026-11-26T17:00'})),
      '2026-11-23T14:00 2026-11-23T15:00',
    );
    expect(
      times(edit({'start': '2026-11-25T09:30', 'end': '2026-11-25T10:30'})),
      '2026-11-22T09:30 2026-11-22T10:30',
    );
    expect(
      times(edit({'end': '2026-11-25T18:00'})),
      '2026-11-22T14:00 2026-11-22T16:00',
    );
    expect(
      times(edit({'allDay': true, 'start': '2026-11-25', 'end': '2026-11-26'})),
      '2026-11-22 2026-11-23',
    );
    // Text that is no time is left for the Gateway to refuse.
    expect(times(edit({'start': 'soon'})), 'soon 2026-11-25T17:00');
  });

  appTest('an edit keeps the reminders, and the form sets one', (tester) async {
    final item = _event();
    final event = {
      ...item['event']! as Map<String, Object?>,
      'reminderMinutes': [30, 1440],
    };
    final g = await _calendar(
      tester,
      items: [
        {...item, 'event': event},
      ],
      location: '/calendar?open=event:e1:2026-11-25T14:00',
    );
    Future<List<Object?>> saved() async {
      await _tap(tester, find.byKey(const ValueKey('event-save')));
      final sent = g.sent('PATCH', '/api/calendar/events/e1').last.json!;
      return ((sent as Map)['event'] as Map)['reminderMinutes'] as List;
    }

    await _tap(tester, find.text('Edit'));
    expect(_field(tester, 'event-reminder-minutes-0'), '30');
    await tester.enterText(find.byKey(const Key('event-title')), 'Renamed');
    expect(await saved(), [30, 1440]);

    await _tap(tester, find.text('Edit'));
    await _tap(tester, find.byKey(const ValueKey('event-reminder-add')));
    await _tap(tester, find.text('None'));
    await _tap(tester, find.text('10 minutes before').last);
    expect(await saved(), [30, 1440, 10]);

    await _tap(tester, find.text('Edit'));
    await tester.enterText(
      find.byKey(const Key('event-reminder-minutes-0')),
      'soon',
    );
    await _tap(tester, find.byKey(const ValueKey('event-save')));
    expect(
      find.text('Enter a whole number of minutes from 0 to 43200.'),
      findsOneWidget,
    );
    expect(g.sent('PATCH', '/api/calendar/events/e1'), hasLength(2));
  });

  appTest('an event of several days heads each of its days', (tester) async {
    final trip = {
      ..._event(),
      'title': 'Trip',
      'startAt': _at(24, 14),
      'endAt': _at(26, 10),
    };
    final late = {
      ..._event(),
      'id': 'event:e3:2026-11-24T22:00',
      'sourceId': 'e3',
      'title': 'Late call',
      'startAt': _at(24, 22),
      'endAt': _at(25, 0),
    };
    final g = await _calendar(tester, items: [trip, late]);
    await _tap(tester, find.byKey(const ValueKey('calendar-view-day')));
    // The middle day: the trip stands above the hours, and the call that
    // ended at midnight belongs to the day before.
    expect(find.text('Trip'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Trip')).dy,
      lessThan(tester.getTopLeft(find.byKey(const Key('hour-0'))).dy),
    );
    expect(find.text('Late call'), findsNothing);
    await _tap(tester, find.text('Trip'));
    expect(find.text('Tue, Nov 24 14:00 – Thu, Nov 26 10:00'), findsWidgets);
    expect(g.sent('GET', '/api/calendar'), isNotEmpty);
  });

  appTest('an event of another zone says which zone the form is in', (
    tester,
  ) async {
    final item = _event();
    final g = await _calendar(
      tester,
      items: [
        {
          ...item,
          'start': '2026-11-25T01:00',
          'end': '2026-11-25T02:00',
          'event': {
            ...item['event']! as Map<String, Object?>,
            'timezone': 'America/New_York',
          },
        },
      ],
      location: '/calendar?open=event:e1:2026-11-25T14:00',
    );
    g.json['GET /api/calendar/events/e1'] = (_) => {
      'event': {
        ...item['event']! as Map<String, Object?>,
        'timezone': 'America/New_York',
        'revision': 3,
      },
    };
    expect(
      find.text('Time zone of this event: America/New_York'),
      findsOneWidget,
    );
    await _tap(tester, find.text('Edit'));
    expect(_field(tester, 'event-start-time'), '01:00');
    final note = tester
        .widget<Text>(find.byKey(const ValueKey('event-zone')))
        .data!;
    final zone = zoneOffset(_now);
    expect(
      note,
      'The times are in America/New_York.\n'
      'Saved time in your calendar (UTC$zone): Wed, Nov 25 14:00 – 15:00',
    );
  });

  appTest('an offset with the same clock times as the calendar is not named', (
    tester,
  ) async {
    // The offset of the zone the test runs in, on the day of the event.
    final offset = offsetText(DateTime(2026, 11, 25, 14).timeZoneOffset);
    final item = _event();
    final event = {
      ...item['event']! as Map<String, Object?>,
      'timezone': offset,
    };
    await _calendar(
      tester,
      deviceZone: 'Asia/Taipei',
      items: [
        {
          ...item,
          'start': '2026-11-25T14:00',
          'end': '2026-11-25T15:00',
          'event': event,
        },
      ],
      location: '/calendar?open=event:e1:2026-11-25T14:00',
    );
    expect(find.textContaining('Time zone of this event'), findsNothing);
    await _tap(tester, find.text('Edit'));
    expect(find.byKey(const ValueKey('event-zone')), findsNothing);
  });

  appTest('the device zone goes by its name in what the app makes', (
    tester,
  ) async {
    final g = await _calendar(tester, deviceZone: 'America/New_York');
    expect(
      g.sent('GET', '/api/calendar').first.query['timezone'],
      'America/New_York',
    );
    expect(find.text('America/New_York'), findsOneWidget);
    await _tap(tester, find.byTooltip('New'));
    await _tap(tester, find.widgetWithText(PircOptionRow, 'New event'));
    await tester.enterText(find.byKey(const Key('event-title')), 'Lunch');
    await _tap(tester, find.text('Save'));
    final sent = g.sent('POST', '/api/calendar/events').single.json! as Map;
    expect((sent['event'] as Map)['timezone'], 'America/New_York');
  });

  appTest('editing a task keeps the zone it was made in', (tester) async {
    final g = await _calendar(
      tester,
      deviceZone: 'Europe/London',
      location: '/calendar?open=schedule:s1:${_at(25, 9)}',
    );
    await _tap(tester, find.text('Edit task'));
    await tester.enterText(find.byKey(const Key('task-title')), 'Renamed');
    await _tap(tester, find.byKey(const Key('task-save')));
    final sent = g.sent('PATCH', '/api/schedules/s1').single.json! as Map;
    expect((sent['title'], sent['timezone']), ('Renamed', '-05:00'));
  });

  appTest('a fixed offset is offered as the zone, and only on asking', (
    tester,
  ) async {
    // The offset of the zone the test runs in, as the device's own.
    final offset = offsetText(DateTime(2026).timeZoneOffset);
    final item = _event();
    final event = {
      ...item['event']! as Map<String, Object?>,
      'timezone': offset,
    };
    final g = await _calendar(
      tester,
      deviceZone: 'Asia/Taipei',
      items: [
        {...item, 'event': event},
      ],
      location: '/calendar?open=event:e1:2026-11-25T14:00',
    );
    Future<Object?> saved() async {
      await _tap(tester, find.byKey(const ValueKey('event-save')));
      final sent = g.sent('PATCH', '/api/calendar/events/e1').last.json!;
      return ((sent as Map)['event'] as Map)['timezone'];
    }

    await _tap(tester, find.text('Edit'));
    expect(await saved(), offset);
    await _tap(tester, find.text('Edit'));
    await _tap(tester, find.text('Use Asia/Taipei'));
    expect(await saved(), 'Asia/Taipei');
  });

  test('view ranges: a 6-week month, a Sunday week, a day, 30 days', () {
    final day = DateTime(2026, 11, 25);
    final (mFrom, mTo) = viewRange(CalendarPosition(CalendarView.month, day));
    expect(mFrom, DateTime(2026, 11, 1));
    expect(mTo.difference(mFrom).inDays, 42);
    final (wFrom, _) = viewRange(CalendarPosition(CalendarView.week, day));
    expect(wFrom, DateTime(2026, 11, 22));
    final (lFrom, lTo) = viewRange(CalendarPosition(CalendarView.list, day));
    expect((lFrom, lTo.difference(lFrom).inDays), (day, 30));
    expect(zoneOffset(DateTime.utc(2026)), '+00:00');
  });

  appTest('the four views read the range and show items', (tester) async {
    final g = await _calendar(tester);
    final read = g.sent('GET', '/api/calendar').first;
    expect(
      read.query['from'],
      '${DateTime(2026, 11, 1).millisecondsSinceEpoch}',
    );
    expect(read.query['timezone'], zoneOffset(_now));
    // Month: marks by shape in the day cells.
    Finder marksOn(String day) => find.descendant(
      of: find.byKey(Key('day-$day')),
      matching: find.byType(CalendarMark),
    );
    expect(marksOn('2026-11-25'), findsNWidgets(2));
    expect(marksOn('2026-11-26'), findsOneWidget);
    // The selected day (today) lists its items under the legend.
    expect(find.text('Dentist'), findsOneWidget);
    expect(find.text('Check tests'), findsOneWidget);
    expect(find.textContaining('UTC'), findsOneWidget, reason: 'the time zone');
    await _tap(tester, find.text('Week'));
    expect(find.text('Dentist'), findsOneWidget);
    expect(find.text('Holiday'), findsOneWidget);
    await _tap(tester, find.text('Day'));
    expect(find.text('Dentist'), findsOneWidget);
    expect(find.text('Check tests'), findsOneWidget);
    await _tap(tester, find.text('List'));
    expect(find.text('Holiday'), findsOneWidget);
    // Tapping a day in the month opens that day.
    await _tap(tester, find.text('Month'));
    await _tap(tester, find.byKey(const Key('day-2026-11-26')));
    expect(find.text('Holiday'), findsOneWidget);
    expect(find.text('Dentist'), findsNothing);
  });

  appTest('task rows and details drop the diamond but keep missed state', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await _calendar(tester, items: [_event(), _task(missed: true)]);
    final colors = PircColorTokens.of(
      tester.element(find.byType(CalendarScreen)),
    );
    final warning = colors['text.warning'];
    // The month cells and legend mark tasks with an unrotated square, keeping
    // the planned and missed colors and labels.
    final taskMarks = tester
        .widgetList<CalendarMark>(find.byType(CalendarMark))
        .where((mark) => !mark.item.isEvent)
        .toList();
    expect(taskMarks, isNotEmpty);
    for (final mark in taskMarks) {
      final box = find.descendant(
        of: find.byWidget(mark),
        matching: find.byType(Container),
      );
      expect(box, findsOneWidget);
      expect(tester.getSize(box), const Size(7, 7));
      expect(
        tester.widget<Container>(box).color,
        mark.item.missed ? colors['status.warning'] : colors['text.primary'],
      );
      expect(
        find.descendant(
          of: find.byWidget(mark),
          matching: find.byType(Transform),
        ),
        findsNothing,
      );
    }
    Finder semanticsLabel(String label) => find.byWidgetPredicate(
      (widget) => widget is Semantics && widget.properties.label == label,
    );
    expect(
      find.descendant(
        of: find.byKey(const Key('day-2026-11-25')),
        matching: semanticsLabel('Missed'),
      ),
      findsOneWidget,
    );
    expect(semanticsLabel('Agent task'), findsWidgets);
    expect(semanticsLabel('Missed'), findsWidgets);
    // Task rows keep the missed state as warning text, without the decorative
    // diamond.
    final row = find.ancestor(
      of: find.text('Check tests'),
      matching: find.byType(ListTile),
    );
    expect(
      find.descendant(of: row, matching: find.byType(CalendarMark)),
      findsNothing,
    );
    final subtitle = tester
        .widgetList<RichText>(
          find.descendant(of: row, matching: find.byType(RichText)),
        )
        .singleWhere((text) => text.text.toPlainText().contains('Missed'));
    final offset = subtitle.text.toPlainText().indexOf('Missed');
    final stateSpan = subtitle.text.getSpanForPosition(
      TextPosition(offset: offset),
    );
    expect(stateSpan?.style?.color, warning);
    expect(
      tester.getTopLeft(find.text('Check tests')).dx,
      tester.getTopLeft(find.text('Dentist')).dx,
    );
    // The task detail does the same and has no diamond icon.
    await _tap(tester, find.text('Check tests'));
    expect(find.byType(CalendarDetail), findsOneWidget);
    expect(find.byIcon(LucideIcons.diamond), findsNothing);
    final missed = tester.widgetList<Text>(
      find.descendant(
        of: find.byType(CalendarDetail),
        matching: find.text('Missed'),
      ),
    );
    expect(missed, isNotEmpty);
    for (final label in missed) {
      expect(label.style?.color, warning);
    }
    semantics.dispose();
  });

  appTest('a long press opens a draft; only Save creates the event', (
    tester,
  ) async {
    final g = await _calendar(tester);
    await tester.longPress(find.byKey(const Key('day-2026-11-27')));
    await tester.pumpAndSettle();
    expect(find.text('New event'), findsOneWidget);
    await _tap(tester, find.text('Cancel'));
    expect(g.sent('POST', '/api/calendar/events'), isEmpty);
    await tester.longPress(find.byKey(const Key('day-2026-11-27')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('event-title')), 'Lunch');
    await _tap(tester, find.text('Save'));
    final create = g.sent('POST', '/api/calendar/events').single.json! as Map;
    expect(create['idempotencyKey'], isNotEmpty);
    expect(create['event'], {
      'title': 'Lunch',
      'start': '2026-11-27T09:00',
      'end': '2026-11-27T10:00',
      'timezone': zoneOffset(_now),
      'allDay': false,
      'recurrence': null,
      'location': '',
      'description': '',
      'reminderMinutes': <Object?>[],
    });
  });

  appTest('the all-day row and switch toggle once each', (tester) async {
    await _calendar(tester);
    await tester.longPress(find.byKey(const Key('day-2026-11-27')));
    await tester.pumpAndSettle();
    final row = find.byKey(const ValueKey('event-all-day'));
    final switchFinder = find.descendant(
      of: row,
      matching: find.byType(PircSwitch),
    );
    expect(tester.widget<PircSwitch>(switchFinder).value, isFalse);
    await tester.tap(row);
    await tester.pump();
    expect(tester.widget<PircSwitch>(switchFinder).value, isTrue);
    await tester.tapAt(tester.getCenter(switchFinder));
    await tester.pump();
    expect(tester.widget<PircSwitch>(switchFinder).value, isFalse);
    await tester.tap(find.byKey(const ValueKey('event-cancel')));
    await tester.pumpAndSettle();
  });

  appTest('a fixed time zone reads, shows and creates in that zone', (
    tester,
  ) async {
    // 14:00 at UTC+08:00 is 11:30 at UTC+05:30.
    final at = DateTime.utc(2026, 11, 25, 6).millisecondsSinceEpoch;
    final g = await _calendar(
      tester,
      items: [
        {
          ..._event(),
          'startAt': at,
          'endAt': at + const Duration(hours: 1).inMilliseconds,
        },
      ],
      prefs: {PrefKeys.timeZone: '+05:30'},
    );
    final read = g.sent('GET', '/api/calendar').last;
    expect(read.query['timezone'], '+05:30');
    expect(
      read.query['from'],
      '${DateTime.utc(2026, 11, 1).subtract(const Duration(hours: 5, minutes: 30)).millisecondsSinceEpoch}',
    );
    expect(find.text('UTC+05:30'), findsOneWidget);
    await _tap(tester, find.text('Day'));
    expect(
      find.descendant(
        of: find.byKey(const Key('hour-11')),
        matching: find.text('Dentist'),
      ),
      findsOneWidget,
    );
    await tester.scrollUntilVisible(
      find.byKey(const Key('hour-16')),
      200,
      scrollable: find.descendant(
        of: find.byType(ListView),
        matching: find.byType(Scrollable),
      ),
    );
    await tester.longPress(find.byKey(const Key('hour-16')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('event-title')), 'Tea');
    await _tap(tester, find.text('Save'));
    final create = g.sent('POST', '/api/calendar/events').single.json! as Map;
    expect((create['event']! as Map)['timezone'], '+05:30');
    expect((create['event']! as Map)['start'], '2026-11-25T16:00');
  });

  appTest('a drag across hours of the day view drafts that range', (
    tester,
  ) async {
    final g = await _calendar(tester);
    await _tap(tester, find.text('Day'));
    final from = tester.getCenter(find.byKey(const Key('hour-10')));
    final to = tester.getCenter(find.byKey(const Key('hour-12')));
    final gesture = await tester.startGesture(from);
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
    await gesture.moveTo(Offset(from.dx, (from.dy + to.dy) / 2));
    await tester.pump();
    await gesture.moveTo(to);
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(find.text('New event'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('event-title')), 'Review');
    await _tap(tester, find.text('Save'));
    final create = g.sent('POST', '/api/calendar/events').single.json! as Map;
    final event = create['event']! as Map;
    expect(event['start'], '2026-11-25T10:00');
    expect(event['end'], '2026-11-25T13:00');
  });

  appTest('editing a one-off event saves the series', (tester) async {
    final g = await _calendar(
      tester,
      location: '/calendar?open=event:e1:2026-11-25T14:00',
    );
    await _tap(tester, find.text('Edit'));
    await tester.enterText(
      find.byKey(const Key('event-title')),
      'Dentist (moved)',
    );
    await _tap(tester, find.text('Save'));
    final patch =
        g.sent('PATCH', '/api/calendar/events/e1').single.json! as Map;
    expect(patch['scope'], 'series');
    expect(patch['revision'], 3);
    expect((patch['event'] as Map)['title'], 'Dentist (moved)');
    expect(patch.containsKey('occurrence'), isFalse);
  });

  for (final (scope, label) in [
    ('occurrence', 'This one'),
    ('following', 'This and later ones'),
    ('series', 'The whole series'),
  ]) {
    appTest('a repeating event: edit and delete with scope $scope', (
      tester,
    ) async {
      final g = await _calendar(
        tester,
        items: [_event(recurring: true)],
        location: '/calendar?open=event:e1:2026-11-25T14:00',
      );
      await _tap(tester, find.text('Edit'));
      await _tap(tester, find.text('Save'));
      await _tap(tester, find.text(label));
      final patch =
          g.sent('PATCH', '/api/calendar/events/e1').single.json! as Map;
      expect(patch['scope'], scope);
      expect(
        patch['occurrence'],
        scope == 'series' ? null : '2026-11-25T14:00',
      );
      await _tap(tester, find.text('Delete'));
      await _tap(tester, find.text(label));
      final delete =
          g.sent('DELETE', '/api/calendar/events/e1').single.json! as Map;
      expect(delete['scope'], scope);
      expect(delete['revision'], 3);
    });
  }

  appTest('deleting a one-off event asks first', (tester) async {
    final g = await _calendar(
      tester,
      location: '/calendar?open=event:e1:2026-11-25T14:00',
    );
    await _tap(tester, find.text('Delete'));
    expect(find.text('Delete this event?'), findsOneWidget);
    await _tap(tester, find.widgetWithText(FilledButton, 'Delete'));
    expect(
      (g.sent('DELETE', '/api/calendar/events/e1').single.json!
          as Map)['scope'],
      'series',
    );
  });

  for (final view in [CalendarView.month, CalendarView.list]) {
    appTest('a task is paused and resumed from the ${view.name} view', (
      tester,
    ) async {
      var paused = false;
      final g = await _calendar(tester, items: [_task()]);
      g.json['GET /api/calendar'] = (_) => {
        'items': [
          {..._task(), if (paused) 'state': 'paused'},
        ],
        'nextCursor': null,
      };
      g.json['GET /api/schedules/s1'] = (_) {
        final read = _scheduleView(gone: false);
        (read['schedule'] as Map)['status'] = paused ? 'paused' : 'active';
        return read;
      };
      final container = ProviderScope.containerOf(
        tester.element(find.byType(CalendarScreen)),
      );
      container.read(calendarPositionProvider.notifier).show(view);
      container.read(calendarPositionProvider.notifier).select(_now);
      await tester.pumpAndSettle();
      for (final (button, status) in [
        ('Pause', 'paused'),
        ('Resume', 'active'),
      ]) {
        await _tap(tester, find.text('Check tests').first);
        await _tap(tester, find.widgetWithText(TextButton, button));
        final sent = g.sent('PATCH', '/api/schedules/s1').last;
        expect(sent.json, {'status': status});
        paused = status == 'paused';
        g.socket('/api/hints')!.push({'type': 'schedules_changed'});
        container.read(routerProvider).go('/calendar');
        await tester.pumpAndSettle();
        expect(
          find.textContaining('Paused', findRichText: true),
          paused ? findsWidgets : findsNothing,
        );
      }
    });
  }

  appTest('a missed run waits for a choice: run it now, or dismiss', (
    tester,
  ) async {
    final g = await _calendar(
      tester,
      items: [_task(missed: true)],
      location: '/calendar?open=run:r1',
    );
    expect(find.text('Missed'), findsWidgets);
    expect(
      g.requests.any((r) => r.path == '/api/schedules/s1/run'),
      isFalse,
      reason: 'never run again without a choice',
    );
    await _tap(tester, find.text('Run it now'));
    expect(g.sent('POST', '/api/schedules/s1/run').single.json, {
      'runId': 'r1',
    });
    await _tap(tester, find.text('Dismiss'));
    expect(g.sent('POST', '/api/schedules/s1/runs/r1/dismiss'), hasLength(1));
  });

  appTest('"Skip…" on a notification asks before it skips the missed run', (
    tester,
  ) async {
    final g = await _calendar(
      tester,
      items: [_task(missed: true)],
      location: '/calendar?open=run:r1&action=skip',
    );
    expect(find.text('Skip this missed run?'), findsOneWidget);
    expect(g.sent('POST', '/api/schedules/s1/runs/r1/dismiss'), isEmpty);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(g.sent('POST', '/api/schedules/s1/runs/r1/dismiss'), isEmpty);
    // Asked once: the location no longer says skip.
    expect(find.text('Skip this missed run?'), findsNothing);
    expect(find.text('Run it now'), findsOneWidget);
  });

  appTest('"Skip…" skips the missed run only once confirmed', (tester) async {
    final g = await _calendar(
      tester,
      items: [_task(missed: true)],
      location: '/calendar?open=run:r1&action=skip',
    );
    await tester.tap(find.byKey(const Key('confirm-skip')));
    await tester.pumpAndSettle();
    expect(g.sent('POST', '/api/schedules/s1/runs/r1/dismiss'), hasLength(1));
  });

  appTest('a task whose target is gone shows paused; Save waits for a new '
      'target', (tester) async {
    final g = await _calendar(
      tester,
      items: [_task()],
      location: '/calendar?open=schedule:s1:${_at(25, 9)}',
      gone: true,
    );
    expect(find.textContaining('its project is gone'), findsOneWidget);
    expect(find.text('Run now'), findsNothing);
    await _tap(tester, find.text('Edit task'));
    final save = tester.widget<FilledButton>(
      find.byKey(const Key('task-save')),
    );
    expect(save.onPressed, isNull);
    await _tap(tester, find.byKey(const Key('task-target')));
    await _tap(tester, find.text('pirc · laptop').last);
    await _tap(tester, find.byKey(const Key('task-save')));
    final patch = g.sent('PATCH', '/api/schedules/s1').single.json! as Map;
    expect(patch['workspaceId'], 'laptop:pirc');
    expect(patch['status'], 'active');
  });

  appTest('a new agent task target select cancels without a value and '
      'selects once', (tester) async {
    final g = await _calendar(tester);
    final semantics = tester.ensureSemantics();
    await _tap(tester, find.byTooltip('New'));
    expect(find.byKey(_menuKey), findsOneWidget);
    expect(find.widgetWithText(PircOptionRow, 'New event'), findsOneWidget);
    expect(
      find.widgetWithText(PircOptionRow, 'New agent task'),
      findsOneWidget,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byKey(_menuKey), findsNothing);
    expect(find.byType(AlertDialog), findsNothing);
    expect(
      FocusManager.instance.primaryFocus?.context
          ?.findAncestorWidgetOfExactType<PircActionMenu<String>>(),
      isNotNull,
    );

    await _tap(tester, find.byTooltip('New'));
    await _tap(tester, find.widgetWithText(PircOptionRow, 'New agent task'));
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.text('New agent task'), findsOneWidget);
    expect(g.sent('POST', '/api/schedules'), isEmpty);
    final field = find.byKey(const Key('task-target'));
    expect(find.bySemanticsLabel('Choose a project'), findsOneWidget);
    expect(
      tester.getSemantics(field),
      isSemantics(
        label: 'Choose a project',
        value: 'Choose a project',
        isButton: true,
        isEnabled: true,
        hasTapAction: true,
      ),
    );
    final save = find.byKey(const Key('task-save'));
    expect(tester.widget<FilledButton>(save).onPressed, isNull);
    await _tap(tester, field);
    expect(find.byKey(_menuKey), findsOneWidget);
    expect(find.widgetWithText(PircOptionRow, 'pirc · laptop'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byKey(_menuKey), findsNothing);
    expect(find.bySemanticsLabel('Choose a project'), findsOneWidget);
    expect(tester.widget<FilledButton>(save).onPressed, isNull);
    expect(
      FocusManager.instance.primaryFocus?.context
          ?.findAncestorWidgetOfExactType<PircSelectField<String>>(),
      isNotNull,
    );

    await tester.enterText(find.byKey(const Key('task-prompt')), 'Run tests');
    await tester.pump();
    await _tap(tester, field);
    await _tap(tester, find.widgetWithText(PircOptionRow, 'pirc · laptop'));
    expect(find.byKey(_menuKey), findsNothing);
    expect(find.text('pirc · laptop'), findsOneWidget);
    expect(
      tester.getSemantics(field),
      isSemantics(
        label: 'Choose a project',
        value: 'pirc · laptop',
        isButton: true,
        isEnabled: true,
        hasTapAction: true,
      ),
    );
    expect(
      FocusManager.instance.primaryFocus?.context
          ?.findAncestorWidgetOfExactType<PircSelectField<String>>(),
      isNotNull,
    );
    await _tap(tester, save);
    final create = g.sent('POST', '/api/schedules').single.json! as Map;
    expect(create['workspaceId'], 'laptop:pirc');
    expect(create['cron'], '0 9 * * *');
    expect(create['prompt'], 'Run tests');
    expect(g.sent('POST', '/api/schedules'), hasLength(1));
    semantics.dispose();
  });

  appTest('event repeat select cancels with focus, saves a choice once', (
    tester,
  ) async {
    final g = await _calendar(tester);
    final semantics = tester.ensureSemantics();
    await tester.longPress(find.byKey(const Key('day-2026-11-27')));
    await tester.pumpAndSettle();
    final field = find.byKey(const Key('event-repeat'));
    expect(find.bySemanticsLabel('Repeat'), findsOneWidget);
    expect(
      tester.getSemantics(field),
      isSemantics(
        label: 'Repeat',
        value: 'Does not repeat',
        isButton: true,
        isEnabled: true,
        hasTapAction: true,
      ),
    );
    await tester.tap(field);
    await tester.pumpAndSettle();
    expect(find.byKey(_menuKey), findsOneWidget);
    expect(
      tester.getSemantics(
        find.widgetWithText(PircOptionRow, 'Does not repeat'),
      ),
      isSemantics(
        label: 'Does not repeat',
        isButton: true,
        isEnabled: true,
        isSelected: true,
        isInMutuallyExclusiveGroup: true,
        hasTapAction: true,
      ),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byKey(_menuKey), findsNothing);
    expect(find.text('Does not repeat'), findsOneWidget);
    expect(
      FocusManager.instance.primaryFocus?.context
          ?.findAncestorWidgetOfExactType<PircSelectField<String>>(),
      isNotNull,
    );

    await tester.tap(field);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(PircOptionRow, 'Every day'));
    await tester.pumpAndSettle();
    expect(find.byKey(_menuKey), findsNothing);
    expect(find.text('Every day'), findsOneWidget);
    expect(
      tester.getSemantics(field),
      isSemantics(
        label: 'Repeat',
        value: 'Every day',
        isButton: true,
        isEnabled: true,
        hasTapAction: true,
      ),
    );
    expect(
      FocusManager.instance.primaryFocus?.context
          ?.findAncestorWidgetOfExactType<PircSelectField<String>>(),
      isNotNull,
    );
    await tester.enterText(find.byKey(const Key('event-title')), 'Lunch');
    await _tap(tester, find.text('Save'));
    final create = g.sent('POST', '/api/calendar/events').single.json! as Map;
    expect((create['event']! as Map)['recurrence'], {'frequency': 'daily'});
    expect(g.sent('POST', '/api/calendar/events'), hasLength(1));
    semantics.dispose();
  });

  appTest('clearing a repeat is not a cancel and clears the series', (
    tester,
  ) async {
    final g = await _calendar(
      tester,
      items: [_event(recurring: true)],
      location: '/calendar?open=event:e1:2026-11-25T14:00',
    );
    final semantics = tester.ensureSemantics();
    await _tap(tester, find.text('Edit'));
    final field = find.byKey(const Key('event-repeat'));
    expect(
      tester.getSemantics(field),
      isSemantics(label: 'Repeat', value: 'Every week'),
    );
    await tester.tap(field);
    await tester.pumpAndSettle();
    expect(find.byKey(_menuKey), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byKey(_menuKey), findsNothing);
    expect(
      tester.getSemantics(field),
      isSemantics(label: 'Repeat', value: 'Every week'),
    );
    expect(
      FocusManager.instance.primaryFocus?.context
          ?.findAncestorWidgetOfExactType<PircSelectField<String>>(),
      isNotNull,
    );
    await tester.tap(field);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(PircOptionRow, 'Does not repeat'));
    await tester.pumpAndSettle();
    expect(
      tester.getSemantics(field),
      isSemantics(label: 'Repeat', value: 'Does not repeat'),
    );
    await _tap(tester, find.text('Save'));
    await _tap(tester, find.text('The whole series'));
    final patch =
        g.sent('PATCH', '/api/calendar/events/e1').single.json! as Map;
    expect((patch['event']! as Map)['recurrence'], isNull);
    expect(g.sent('PATCH', '/api/calendar/events/e1'), hasLength(1));
    semantics.dispose();
  });

  appTest('a refused new event keeps the form, its text and the reason', (
    tester,
  ) async {
    final g = await _calendar(tester);
    g.json['POST /api/calendar/events'] = (_) =>
        apiError(400, 'invalid', 'Bad event');
    await _tap(tester, find.byTooltip('New'));
    await _tap(tester, find.widgetWithText(PircOptionRow, 'New event'));
    await tester.enterText(find.byKey(const Key('event-title')), 'Lunch');
    await _tap(tester, find.text('Save'));
    expect(find.byKey(const ValueKey('event-form')), findsOneWidget);
    expect(find.text('That did not work: Bad event'), findsOneWidget);
    expect(_field(tester, 'event-title'), 'Lunch');
    expect(g.sent('POST', '/api/calendar/events'), hasLength(1));
    await _tap(tester, find.byKey(const ValueKey('event-cancel')));
    // A known refusal leaves nothing to check on the page.
    expect(find.byKey(const ValueKey('calendar-action-error')), findsNothing);
    expect(g.sent('GET', '/api/calendar').length, greaterThan(1));
  });

  appTest('saving again after a lost answer makes no second event', (
    tester,
  ) async {
    final g = await _calendar(tester);
    var lost = true;
    g.json['POST /api/calendar/events'] = (_) {
      if (lost) throw const TransportException('response lost');
      return {
        'event': {'id': 'e9'},
      };
    };
    await _tap(tester, find.byTooltip('New'));
    await _tap(tester, find.widgetWithText(PircOptionRow, 'New event'));
    await tester.enterText(find.byKey(const Key('event-title')), 'Lunch');
    await _tap(tester, find.text('Save'));
    expect(find.byKey(const ValueKey('event-form')), findsOneWidget);
    lost = false;
    await _tap(tester, find.text('Save'));
    expect(find.byKey(const ValueKey('event-form')), findsNothing);
    final keys = [
      for (final post in g.sent('POST', '/api/calendar/events'))
        (post.json! as Map)['idempotencyKey'],
    ];
    expect(keys, hasLength(2));
    expect(keys.toSet(), hasLength(1));
  });

  appTest('a conflicting edit keeps the text and saves on the latest', (
    tester,
  ) async {
    final g = await _calendar(
      tester,
      location: '/calendar?open=event:e1:2026-11-25T14:00',
    );
    var revision = 3;
    g.json['GET /api/calendar/events/e1'] = (_) => {
      'event': {..._event()['event']! as Map, 'revision': revision},
    };
    g.json['PATCH /api/calendar/events/e1'] = (r) {
      if ((r.json! as Map)['revision'] != revision) {
        return apiError(409, 'calendar_conflict', 'Changed');
      }
      return {
        'event': {'id': 'e1'},
      };
    };
    await _tap(tester, find.text('Edit'));
    revision = 4;
    await tester.enterText(find.byKey(const Key('event-title')), 'Renamed');
    await _tap(tester, find.text('Save'));
    expect(find.byKey(const ValueKey('event-form')), findsOneWidget);
    expect(_field(tester, 'event-title'), 'Renamed');
    expect(
      find.text(
        'The calendar changed elsewhere. The latest calendar is shown; try '
        'again.',
      ),
      findsOneWidget,
    );
    await _tap(tester, find.text('Save'));
    expect(find.byKey(const ValueKey('event-form')), findsNothing);
    expect(
      (g.sent('PATCH', '/api/calendar/events/e1').last.json!
          as Map)['revision'],
      4,
    );
  });

  appTest('an all-day event is one full day, its last day included', (
    tester,
  ) async {
    final g = await _calendar(tester);
    g.json['POST /api/calendar/events'] = (_) => {
      'event': {'id': 'e9'},
    };
    await _tap(tester, find.byTooltip('New'));
    await _tap(tester, find.widgetWithText(PircOptionRow, 'New event'));
    await tester.enterText(find.byKey(const Key('event-title')), 'Holiday');
    await _tap(tester, find.byKey(const ValueKey('event-all-day')));
    expect(_field(tester, 'event-end-date'), '2026-11-25');
    await _tap(tester, find.text('Save'));
    final event =
        (g.sent('POST', '/api/calendar/events').single.json! as Map)['event']
            as Map;
    expect((event['start'], event['end']), ('2026-11-25', '2026-11-26'));
  });

  appTest('an all-day event is edited with its last day', (tester) async {
    await _calendar(
      tester,
      items: [
        {
          ..._allDay,
          'start': '2026-11-26',
          'end': '2026-11-29',
          'event': {
            'id': 'e2',
            'title': 'Holiday',
            'start': '2026-11-26',
            'end': '2026-11-29',
            'allDay': true,
          },
        },
      ],
      location: '/calendar?open=event:e2:2026-11-26',
    ).then((g) {
      g.json['GET /api/calendar/events/e2'] = (_) => {
        'event': {'id': 'e2', 'title': 'Holiday', 'allDay': true},
      };
    });
    await _tap(tester, find.text('Edit'));
    expect(_field(tester, 'event-end-date'), '2026-11-28');
  });

  appTest('a new task whose answer was lost is not sent again', (tester) async {
    final g = await _calendar(tester);
    g.json['POST /api/schedules'] = (_) =>
        throw const TransportException('response lost');
    await _tap(tester, find.byTooltip('New'));
    await _tap(tester, find.widgetWithText(PircOptionRow, 'New agent task'));
    await tester.enterText(find.byKey(const Key('task-prompt')), 'Run tests');
    await _tap(tester, find.byKey(const Key('task-target')));
    await _tap(tester, find.textContaining('pirc ·').last);
    await _tap(tester, find.byKey(const Key('task-save')));
    expect(find.byKey(const ValueKey('task-form')), findsOneWidget);
    await _tap(tester, find.byKey(const Key('task-save')));
    expect(g.sent('POST', '/api/schedules'), hasLength(1));
    await _tap(tester, find.byKey(const ValueKey('task-cancel')));
    expect(find.byKey(const ValueKey('calendar-action-check')), findsOneWidget);
  });

  appTest('before the calendar has loaded, nothing is offered to change', (
    tester,
  ) async {
    final pending = Completer<ApiResponse?>();
    await _calendar(
      tester,
      calendarResponse: (_) => pending.future,
      settle: false,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.byTooltip('New'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    final menu = find.byKey(_menuKey);
    expect(menu, findsOneWidget);
    expect(find.text('Waiting for the calendar to load.'), findsNWidgets(2));
    pending.complete(reply(200, {'items': <Object?>[], 'nextCursor': null}));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
  });

  appTest('offline, the buttons of an event are off and say why', (
    tester,
  ) async {
    final g = await _calendar(
      tester,
      location: '/calendar?open=event:e1:2026-11-25T14:00',
    );
    await _goOffline(tester, g);
    expect(
      find.text('Not connected to the Gateway. This needs a connection.'),
      findsOneWidget,
    );
    for (final label in ['Edit', 'Delete']) {
      expect(
        tester
            .widget<ButtonStyleButton>(
              find.ancestor(
                of: find.text(label),
                matching: find.bySubtype<ButtonStyleButton>(),
              ),
            )
            .enabled,
        isFalse,
        reason: label,
      );
    }
  });

  appTest('a form saved while offline keeps its text and says why', (
    tester,
  ) async {
    final g = await _calendar(tester);
    await _tap(tester, find.byTooltip('New'));
    await _tap(tester, find.widgetWithText(PircOptionRow, 'New event'));
    await tester.enterText(find.byKey(const Key('event-title')), 'Lunch');
    await _goOffline(tester, g);
    await _tap(tester, find.text('Save'));
    expect(_field(tester, 'event-title'), 'Lunch');
    expect(
      find.text('Not connected to the Gateway. This needs a connection.'),
      findsOneWidget,
    );
    expect(g.sent('POST', '/api/calendar/events'), isEmpty);
  });

  appTest(
    'an unknown new event says so, only checks the calendar and never resends',
    (tester) async {
      final g = await _calendar(tester);
      g.json['POST /api/calendar/events'] = (_) =>
          throw const TransportException('response lost');
      await _tap(tester, find.byTooltip('New'));
      await _tap(tester, find.widgetWithText(PircOptionRow, 'New event'));
      await tester.enterText(find.byKey(const Key('event-title')), 'Lunch');
      await _tap(tester, find.text('Save'));
      await _tap(tester, find.byKey(const ValueKey('event-cancel')));
      expect(
        find.byKey(const ValueKey('calendar-action-error')),
        findsOneWidget,
      );
      expect(
        find.text(
          'Not sure the change reached the Gateway. Check the calendar; it was '
          'not sent again.',
        ),
        findsOneWidget,
      );
      expect(find.text('Check status'), findsOneWidget);
      expect(find.text('Try again'), findsNothing);
      expect(find.byType(SnackBar), findsNothing);
      final posts = g.sent('POST', '/api/calendar/events').length;
      expect(posts, 1);
      final reads = g.sent('GET', '/api/calendar').length;
      await _tap(tester, find.byKey(const ValueKey('calendar-action-check')));
      expect(g.sent('GET', '/api/calendar').length, greaterThan(reads));
      expect(g.sent('POST', '/api/calendar/events').length, posts);
      expect(find.byKey(const ValueKey('calendar-action-error')), findsNothing);
    },
  );

  appTest(
    'an unknown event delete stays on the detail and never deletes twice',
    (tester) async {
      final g = await _calendar(
        tester,
        location: '/calendar?open=event:e1:2026-11-25T14:00',
      );
      g.json['DELETE /api/calendar/events/e1'] = (_) =>
          throw const TransportException('response lost');
      await _tap(tester, find.text('Delete'));
      expect(find.text('Delete this event?'), findsOneWidget);
      await _tap(tester, find.widgetWithText(FilledButton, 'Delete'));
      expect(find.byType(CalendarDetail), findsOneWidget);
      expect(
        find.byKey(const ValueKey('calendar-detail-error')),
        findsOneWidget,
      );
      expect(
        find.text(
          'Not sure the change reached the Gateway. Check the calendar; it was '
          'not sent again.',
        ),
        findsOneWidget,
      );
      expect(find.text('Check status'), findsOneWidget);
      expect(find.byType(SnackBar), findsNothing);
      final deletes = g.sent('DELETE', '/api/calendar/events/e1').length;
      expect(deletes, 1);
      final reads = g.sent('GET', '/api/calendar').length;
      await _tap(tester, find.byKey(const ValueKey('calendar-detail-check')));
      expect(g.sent('GET', '/api/calendar').length, greaterThan(reads));
      expect(g.sent('DELETE', '/api/calendar/events/e1').length, deletes);
      expect(find.byKey(const ValueKey('calendar-detail-error')), findsNothing);
    },
  );

  appTest(
    'an unknown calendar write keeps its notice while a delayed or failed check resolves',
    (tester) async {
      final g = await _calendar(tester);
      final originalRead = g.json.remove('GET /api/calendar')!;
      Completer<ApiResponse?>? heldRead;
      g.routes.insert(0, (request) {
        if (request.method == 'GET' && request.path == '/api/calendar') {
          final held = heldRead;
          return held != null ? held.future : reply(200, originalRead(request));
        }
        return null;
      });
      g.json['POST /api/calendar/events'] = (_) =>
          throw const TransportException('response lost');
      await _tap(tester, find.byTooltip('New'));
      await _tap(tester, find.widgetWithText(PircOptionRow, 'New event'));
      await tester.enterText(find.byKey(const Key('event-title')), 'Lunch');
      await _tap(tester, find.text('Save'));
      await _tap(tester, find.byKey(const ValueKey('event-cancel')));
      expect(
        find.byKey(const ValueKey('calendar-action-error')),
        findsOneWidget,
      );
      final posts = g.sent('POST', '/api/calendar/events').length;
      expect(posts, 1);
      final reads = g.sent('GET', '/api/calendar').length;
      final pending = Completer<ApiResponse?>();
      heldRead = pending;
      await tester.tap(find.byKey(const ValueKey('calendar-action-check')));
      await tester.pump();
      expect(g.sent('GET', '/api/calendar').length, reads + 1);
      expect(
        find.byKey(const ValueKey('calendar-action-error')),
        findsOneWidget,
      );
      expect(
        tester
            .widget<TextButton>(
              find.byKey(const ValueKey('calendar-action-check')),
            )
            .onPressed,
        isNull,
      );
      expect(
        tester
            .widget<PircActionMenu<String>>(find.byType(PircActionMenu<String>))
            .enabled,
        isFalse,
        reason: 'an unknown write is not sent again',
      );
      await tester.tap(
        find.byKey(const ValueKey('calendar-action-check')),
        warnIfMissed: false,
      );
      await tester.pump();
      expect(g.sent('GET', '/api/calendar').length, reads + 1);
      expect(g.sent('POST', '/api/calendar/events').length, posts);

      pending.completeError(const TransportException('still lost'));
      heldRead = null;
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('calendar-action-error')),
        findsOneWidget,
      );
      expect(
        tester
            .widget<TextButton>(
              find.byKey(const ValueKey('calendar-action-check')),
            )
            .onPressed,
        isNotNull,
      );
      expect(
        tester
            .widget<PircActionMenu<String>>(find.byType(PircActionMenu<String>))
            .enabled,
        isFalse,
      );
      expect(g.sent('POST', '/api/calendar/events').length, posts);

      await _tap(tester, find.byKey(const ValueKey('calendar-action-check')));
      expect(find.byKey(const ValueKey('calendar-action-error')), findsNothing);
      expect(g.sent('POST', '/api/calendar/events').length, posts);
      expect(
        tester
            .widget<PircActionMenu<String>>(find.byType(PircActionMenu<String>))
            .enabled,
        isTrue,
      );
    },
  );

  appTest(
    'an unknown event delete keeps its notice while a delayed or failed check resolves',
    (tester) async {
      final g = await _calendar(
        tester,
        location: '/calendar?open=event:e1:2026-11-25T14:00',
      );
      final originalRead = g.json.remove('GET /api/calendar')!;
      Completer<ApiResponse?>? heldRead;
      g.routes.insert(0, (request) {
        if (request.method == 'GET' && request.path == '/api/calendar') {
          final held = heldRead;
          return held != null ? held.future : reply(200, originalRead(request));
        }
        return null;
      });
      g.json['DELETE /api/calendar/events/e1'] = (_) =>
          throw const TransportException('response lost');
      await _tap(tester, find.text('Delete'));
      await _tap(tester, find.widgetWithText(FilledButton, 'Delete'));
      expect(
        find.byKey(const ValueKey('calendar-detail-error')),
        findsOneWidget,
      );
      final deletes = g.sent('DELETE', '/api/calendar/events/e1').length;
      expect(deletes, 1);
      final reads = g.sent('GET', '/api/calendar').length;
      final pending = Completer<ApiResponse?>();
      heldRead = pending;
      await tester.tap(find.byKey(const ValueKey('calendar-detail-check')));
      await tester.pump();
      expect(g.sent('GET', '/api/calendar').length, reads + 1);
      expect(
        find.byKey(const ValueKey('calendar-detail-error')),
        findsOneWidget,
      );
      expect(
        tester
            .widget<TextButton>(
              find.byKey(const ValueKey('calendar-detail-check')),
            )
            .onPressed,
        isNull,
      );
      expect(
        tester
            .widget<TextButton>(find.widgetWithText(TextButton, 'Delete'))
            .onPressed,
        isNull,
        reason: 'an unknown delete is not sent again',
      );
      await tester.tap(
        find.byKey(const ValueKey('calendar-detail-check')),
        warnIfMissed: false,
      );
      await tester.pump();
      expect(g.sent('GET', '/api/calendar').length, reads + 1);
      expect(g.sent('DELETE', '/api/calendar/events/e1').length, deletes);

      pending.completeError(const TransportException('still lost'));
      heldRead = null;
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('calendar-detail-error')),
        findsOneWidget,
      );
      expect(
        tester
            .widget<TextButton>(
              find.byKey(const ValueKey('calendar-detail-check')),
            )
            .onPressed,
        isNotNull,
      );
      expect(
        tester
            .widget<TextButton>(find.widgetWithText(TextButton, 'Delete'))
            .onPressed,
        isNull,
      );
      expect(g.sent('DELETE', '/api/calendar/events/e1').length, deletes);

      await _tap(tester, find.byKey(const ValueKey('calendar-detail-check')));
      expect(find.byKey(const ValueKey('calendar-detail-error')), findsNothing);
      expect(g.sent('DELETE', '/api/calendar/events/e1').length, deletes);
      expect(
        tester
            .widget<TextButton>(find.widgetWithText(TextButton, 'Delete'))
            .onPressed,
        isNotNull,
      );
    },
  );

  appTest('an unknown calendar write does not buzz', (tester) async {
    final calls = <MethodCall>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'HapticFeedback.vibrate') calls.add(call);
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    final g = await _calendar(tester);
    g.json['POST /api/calendar/events'] = (_) =>
        throw const TransportException('response lost');
    await _tap(tester, find.byTooltip('New'));
    await _tap(tester, find.widgetWithText(PircOptionRow, 'New event'));
    await tester.enterText(find.byKey(const Key('event-title')), 'Lunch');
    await _tap(tester, find.text('Save'));
    expect(calls, isEmpty);
    await _tap(tester, find.byKey(const ValueKey('event-cancel')));
    expect(find.byKey(const ValueKey('calendar-action-error')), findsOneWidget);
  });

  appTest(
    'a calendar write disposed while its request is pending ignores the failure',
    (tester) async {
      final g = await _calendar(tester);
      g.json.remove('POST /api/calendar/events');
      final pending = Completer<ApiResponse?>();
      g.routes.insert(0, (request) {
        if (request.method == 'POST' &&
            request.path == '/api/calendar/events') {
          return pending.future;
        }
        return null;
      });
      await _tap(tester, find.byTooltip('New'));
      await _tap(tester, find.widgetWithText(PircOptionRow, 'New event'));
      await tester.enterText(find.byKey(const Key('event-title')), 'Lunch');
      await _tap(tester, find.text('Save'));
      expect(g.sent('POST', '/api/calendar/events'), hasLength(1));
      await disposeApp(tester);
      pending.completeError(const TransportException('response lost'));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(g.sent('POST', '/api/calendar/events'), hasLength(1));
    },
  );

  appTest('a refused task run stays on the detail with its reason', (
    tester,
  ) async {
    final g = await _calendar(
      tester,
      location: '/calendar?open=schedule:s1:${_at(25, 9)}',
    );
    g.json['POST /api/schedules/s1/run'] = (_) =>
        apiError(400, 'invalid', 'The task changed');
    await _tap(tester, find.text('Run now'));
    expect(find.byKey(const ValueKey('calendar-detail-error')), findsOneWidget);
    expect(find.text('That did not work: The task changed'), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);
    expect(g.sent('POST', '/api/schedules/s1/run'), hasLength(1));
  });

  appTest("an agent's calendar proposal is a question with the before and "
      'after text', (tester) async {
    final session = FixtureSession('joined-mid-stream.json');
    session.snapshot['interactions'] = [
      {
        'id': 'calendar:p1:1',
        'kind': 'confirm',
        'runnerEpoch': 0,
        'status': 'pending',
        'request': {
          'title': 'Save these event changes?',
          'message':
              'Current event: Dentist 14:00\nAfter approval: Dentist 16:00',
          'confirmLabel': 'Save',
          'cancelLabel': "Don't",
        },
      },
    ];
    final g = session.install();
    g.routes.add(
      (r) => r.path.endsWith('/answer')
          ? reply(200, {'status': 'answered'})
          : null,
    );
    await pumpApp(tester, gateway: g, location: '/work?open=s2');
    expect(find.text('Save these event changes?'), findsOneWidget);
    expect(
      find.textContaining('After approval: Dentist 16:00'),
      findsOneWidget,
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();
    final answer = g.requests.lastWhere((r) => r.path.endsWith('/answer'));
    expect((answer.json! as Map)['answer'], {'confirmed': true});
  });

  group('calendar loading states', () {
    List<Map<String, Object?>> pageItems() => [_event(), _allDay, _task()];
    Map<String, Object?> page(List<Map<String, Object?>> items) => {
      'items': items,
      'nextCursor': null,
    };

    appTest('first load shows a static skeleton and never a spinner', (
      tester,
    ) async {
      final hold = Completer<ApiResponse?>();
      await _calendar(
        tester,
        calendarResponse: (_) => hold.future,
        settle: false,
        reduceMotion: true,
      );
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const ValueKey('calendar-skeleton')), findsOneWidget);
      expect(find.byType(PircProgress), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byKey(const ValueKey('calendar-skeleton')), findsOneWidget);
      expect(find.byType(PircProgress), findsNothing);
      hold.complete(reply(200, page([_event()])));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('calendar-skeleton')), findsNothing);
      expect(find.text('Dentist'), findsOneWidget);
    });

    appTest('a later load keeps the previous content for 300 ms, then shows '
        'the spinner', (tester) async {
      var calls = 0;
      final hold = Completer<ApiResponse?>();
      await _calendar(
        tester,
        calendarResponse: (_) {
          if (calls++ == 0) return Future.value(reply(200, page(pageItems())));
          return hold.future;
        },
        reduceMotion: true,
      );
      expect(find.text('Dentist'), findsOneWidget);
      final swipeState = tester.state(find.byType(CalendarMonthSwipe));
      await tester.tap(find.text('Week'));
      await tester.pump();
      await tester.pump();
      // During the grace period the previous content stays and no spinner
      // or skeleton appears.
      expect(find.text('Dentist'), findsOneWidget);
      expect(find.byType(PircProgress), findsNothing);
      expect(find.byKey(const ValueKey('calendar-skeleton')), findsNothing);
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('Dentist'), findsOneWidget);
      expect(find.byType(PircProgress), findsNothing);
      await tester.pump(const Duration(milliseconds: 60));
      await tester.pump();
      expect(find.byKey(const ValueKey('calendar-spinner')), findsOneWidget);
      expect(find.byType(PircProgress), findsOneWidget);
      hold.complete(reply(200, page(pageItems())));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('calendar-spinner')), findsNothing);
      expect(find.text('Dentist'), findsOneWidget);
      expect(tester.state(find.byType(CalendarMonthSwipe)), same(swipeState));
    });

    appTest('a short later load completes without flashing the spinner', (
      tester,
    ) async {
      var calls = 0;
      final hold = Completer<ApiResponse?>();
      await _calendar(
        tester,
        calendarResponse: (_) {
          if (calls++ == 0) return Future.value(reply(200, page(pageItems())));
          return hold.future;
        },
        reduceMotion: true,
      );
      await tester.tap(find.text('Week'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byType(PircProgress), findsNothing);
      hold.complete(reply(200, page(pageItems())));
      await tester.pumpAndSettle();
      expect(find.byType(PircProgress), findsNothing);
      expect(find.text('Dentist'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(PircProgress), findsNothing);
    });

    appTest('a refresh keeps the original list and reuses the same swipe '
        'state', (tester) async {
      var calls = 0;
      final hold = Completer<ApiResponse?>();
      final g = await _calendar(
        tester,
        calendarResponse: (_) {
          if (calls++ == 0) return Future.value(reply(200, page(pageItems())));
          return hold.future;
        },
        reduceMotion: true,
      );
      expect(find.text('Dentist'), findsOneWidget);
      final swipeState = tester.state(find.byType(CalendarMonthSwipe));
      final requests = g.sent('GET', '/api/calendar').length;
      g.socket('/api/hints')!.push({'type': 'schedules_changed'});
      for (
        var i = 0;
        i < 30 && g.sent('GET', '/api/calendar').length == requests;
        i++
      ) {
        await tester.pump(const Duration(milliseconds: 10));
      }
      expect(g.sent('GET', '/api/calendar').length, requests + 1);
      await tester.pump();
      expect(find.text('Dentist'), findsOneWidget);
      expect(find.byType(PircProgress), findsNothing);
      expect(find.byKey(const ValueKey('calendar-skeleton')), findsNothing);
      hold.complete(
        reply(
          200,
          page([
            {..._event(), 'title': 'Cleaned'},
          ]),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Cleaned'), findsOneWidget);
      expect(find.text('Dentist'), findsNothing);
      expect(tester.state(find.byType(CalendarMonthSwipe)), same(swipeState));
    });

    appTest('view and empty changes fade over fast, and off skips the fade', (
      tester,
    ) async {
      await _calendar(tester, reduceMotion: true);
      await tester.tap(find.text('Week'));
      await tester.pump();
      final fades = find.descendant(
        of: find.byType(CalendarMonthPage),
        matching: find.byType(Opacity),
      );
      expect(fades, findsWidgets);
      await tester.pumpAndSettle();
      expect(find.text('Dentist'), findsOneWidget);
    });

    appTest('view and empty changes are immediate with motion off', (
      tester,
    ) async {
      await _calendar(
        tester,
        prefs: {PrefKeys.motion: PircMotionPreference.off.name},
        reduceMotion: true,
      );
      await tester.tap(find.text('Week'));
      await tester.pump();
      expect(find.text('Dentist'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(CalendarMonthPage),
          matching: find.byType(Opacity),
        ),
        findsNothing,
      );
    });
  });

  group('day long-press time selection', () {
    Color? hourTint(WidgetTester tester, int hour) {
      final container = tester.widget<Container>(
        find
            .descendant(
              of: find.byKey(Key('hour-$hour')),
              matching: find.byType(Container),
            )
            .first,
      );
      return (container.decoration as BoxDecoration?)?.color;
    }

    appTest('a short tap adds no event and does not tint a slot', (
      tester,
    ) async {
      final g = await _calendar(tester);
      await _tap(tester, find.text('Day'));
      await tester.tap(find.byKey(const Key('hour-10')));
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('New event'), findsNothing);
      expect(g.sent('POST', '/api/calendar/events'), isEmpty);
      for (var hour = 10; hour <= 12; hour++) {
        expect(hourTint(tester, hour), isNull, reason: 'hour $hour');
      }
    });

    appTest('a vertical drag scrolls the day list without drafting', (
      tester,
    ) async {
      final g = await _calendar(tester);
      await _tap(tester, find.text('Day'));
      final scrollable = find
          .descendant(
            of: find.byType(CalendarScreen),
            matching: find.byType(Scrollable),
          )
          .last;
      final before = tester.state<ScrollableState>(scrollable).position.pixels;
      await tester.drag(
        find.byKey(const Key('hour-10')),
        const Offset(0, -260),
      );
      await tester.pumpAndSettle();
      final after = tester.state<ScrollableState>(scrollable).position.pixels;
      expect(after, greaterThan(before));
      expect(find.text('New event'), findsNothing);
      expect(g.sent('POST', '/api/calendar/events'), isEmpty);
    });

    appTest('cancelling a long-press drag clears the tint without a draft', (
      tester,
    ) async {
      final g = await _calendar(tester);
      await _tap(tester, find.text('Day'));
      final colors = PircColorTokens.of(
        tester.element(find.byType(CalendarScreen)),
      );
      final tint = colors['accent.default'].withValues(alpha: 0.12);
      final from = tester.getCenter(find.byKey(const Key('hour-10')));
      final to = tester.getCenter(find.byKey(const Key('hour-12')));
      final gesture = await tester.startGesture(from);
      await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
      expect(hourTint(tester, 10), tint);
      expect(hourTint(tester, 11), isNull);
      await gesture.moveTo(to);
      await tester.pump();
      for (var hour = 10; hour <= 12; hour++) {
        expect(hourTint(tester, hour), tint, reason: 'hour $hour');
      }
      await gesture.cancel();
      await tester.pumpAndSettle();
      for (var hour = 10; hour <= 12; hour++) {
        expect(hourTint(tester, hour), isNull, reason: 'hour $hour');
      }
      expect(find.text('New event'), findsNothing);
      expect(g.sent('POST', '/api/calendar/events'), isEmpty);
    });

    appTest('a long press without moving drafts a single hour on lift', (
      tester,
    ) async {
      final g = await _calendar(tester);
      await _tap(tester, find.text('Day'));
      await tester.longPress(find.byKey(const Key('hour-11')));
      await tester.pumpAndSettle();
      expect(find.text('New event'), findsOneWidget);
      await _tap(tester, find.byKey(const Key('event-title')));
      await tester.enterText(find.byKey(const Key('event-title')), 'Standup');
      await _tap(tester, find.text('Save'));
      final create = g.sent('POST', '/api/calendar/events').single.json! as Map;
      final event = create['event']! as Map;
      expect(event['start'], '2026-11-25T11:00');
      expect(event['end'], '2026-11-25T12:00');
    });
  });
}
