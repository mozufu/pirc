import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/l10n/app_localizations.dart';
import 'package:pirc_app/src/calendar/calendar_data.dart';
import 'package:pirc_app/src/calendar/calendar_screen.dart';
import 'package:pirc_app/src/connection/connection.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/platform/time_zone.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_client/pirc_client.dart';

import 'fonts.dart';
import 'harness.dart';

final _now = DateTime(2026, 11, 25, 11);
int _at(int day, int hour) =>
    DateTime(2026, 11, day, hour).millisecondsSinceEpoch;

Map<String, Object?> _item(
  String id,
  String title,
  String start,
  String end,
  int startAt,
  int endAt, {
  Map<String, Object?> extra = const {},
}) => {
  'id': 'event:$id:$start',
  'type': 'event',
  'sourceId': id,
  'title': title,
  'startAt': startAt,
  'endAt': endAt,
  'start': start,
  'end': end,
  'allDay': false,
  'timezone': '+08:00',
  'revision': 3,
  'originalStart': start,
  'event': {
    'id': id,
    'title': title,
    'start': start,
    'end': end,
    'timezone': '+08:00',
    'allDay': false,
    'recurrence': null,
    'reminderMinutes': [10, 45],
    ...extra,
  },
};

/// With [abroad], the dentist is in New York: 01:00 there is 14:00 here.
FakeGateway _gateway({bool abroad = false}) {
  final dentist = _item(
    'e1',
    'Dentist',
    '2026-11-25T14:00',
    '2026-11-25T15:00',
    _at(25, 14),
    _at(25, 15),
  );
  if (abroad) {
    dentist['start'] = '2026-11-25T01:00';
    dentist['end'] = '2026-11-25T02:00';
    dentist['timezone'] = 'America/New_York';
    dentist['event'] = {
      ...(dentist['event']! as Map<String, Object?>),
      'start': '2026-11-25T01:00',
      'end': '2026-11-25T02:00',
      'timezone': 'America/New_York',
    };
  }
  final trip = _item(
    'e2',
    'Conference trip',
    '2026-11-24T18:00',
    '2026-11-27T10:00',
    _at(24, 18),
    _at(27, 10),
  );
  final g = FakeGateway();
  g.json['GET /api/calendar'] = (_) => {
    'items': [trip, dentist],
    'nextCursor': null,
  };
  g.json['GET /api/calendar/events/e1'] = (_) => {
    'event': {...(dentist['event']! as Map), 'revision': 3},
  };
  g.json['GET /api/schedules'] = (_) => {'schedules': <Object?>[]};
  g.routes.add(
    (r) => r.method == 'PATCH'
        ? reply(400, {
            'error': {
              'code': 'invalid_request',
              'message': 'End must be after start',
            },
          })
        : null,
  );
  return g;
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _offline(WidgetTester tester, FakeGateway g) async {
  g.sendError = const TransportException('gone');
  final container = ProviderScope.containerOf(
    tester.element(find.byType(MaterialApp)),
  );
  unawaited(container.read(connectionProvider.notifier).start());
  await tester.pumpAndSettle();
}

/// The calendar's day view with an event of several days, its event form
/// (a menu open, a refusal shown) and what is off without the Gateway, for
/// a phone and a wide window, both brightnesses.
void runCalendarFormGoldens({required bool chinese}) {
  final suffix = chinese ? '_zh' : '';
  const event = '/calendar?open=event:e1:2026-11-25T14:00';
  final l10n = lookupAppLocalizations(
    chinese ? const Locale('zh', 'TW') : const Locale('en'),
  );
  final scenes =
      <String, (String, Future<void> Function(WidgetTester, FakeGateway))>{
        'day': (
          '/calendar',
          (tester, g) async {
            ProviderScope.containerOf(
                  tester.element(find.byType(CalendarScreen)),
                )
                .read(calendarPositionProvider.notifier)
                .openDay(DateTime(2026, 11, 25));
            await tester.pumpAndSettle();
          },
        ),
        'form': (
          event,
          (tester, g) async {
            await _tap(tester, find.text(l10n.eventEdit));
          },
        ),
        'other_zone': (
          event,
          (tester, g) async {
            await _tap(tester, find.text(l10n.eventEdit));
          },
        ),
        'reminder_menu': (
          event,
          (tester, g) async {
            await _tap(tester, find.text(l10n.eventEdit));
            await _tap(tester, find.text(l10n.reminder10Minutes));
          },
        ),
        'refused': (
          event,
          (tester, g) async {
            await _tap(tester, find.text(l10n.eventEdit));
            await _tap(tester, find.byKey(const ValueKey('event-save')));
          },
        ),
        'offline_menu': (
          '/calendar',
          (tester, g) async {
            await _offline(tester, g);
            await _tap(tester, find.byTooltip(l10n.calendarNew));
          },
        ),
        'offline_detail': (
          event,
          (tester, g) async {
            await _offline(tester, g);
          },
        ),
      };
  for (final MapEntry(key: name, value: (location, act)) in scenes.entries) {
    for (final width in [375.0, 1300.0]) {
      for (final mode in [ThemeMode.light, ThemeMode.dark]) {
        appTest('calendar $name$suffix ${width.toInt()} ${mode.name}', (
          tester,
        ) async {
          await tester.runAsync(
            () => loadGoldenFonts(
              textFont: chinese
                  ? cjkGoldenFont
                  : '/System/Library/Fonts/SFNS.ttf',
            ),
          );
          final g = _gateway(abroad: name == 'other_zone');
          final container = await pumpApp(
            tester,
            gateway: g,
            width: width,
            height: goldenHeight(width),
            location: location,
            saved: Saved(
              prefs: {
                PrefKeys.gatewayUrl: 'https://gateway.test/',
                if (chinese) PrefKeys.language: 'zh-TW',
              },
            ),
            reduceMotion: true,
            overrides: [
              clockProvider.overrideWithValue(() => _now),
              initialDeviceZoneProvider.overrideWithValue('Asia/Taipei'),
            ],
          );
          container.read(themeModeProvider.notifier).select(mode);
          await tester.pumpAndSettle();
          await act(tester, g);
          await expectLater(
            find.byType(MaterialApp),
            matchesGoldenFile(
              'goldens/calendar_$name${suffix}_${width.toInt()}_'
              '${mode.name}.png',
            ),
          );
        });
      }
    }
  }
}
