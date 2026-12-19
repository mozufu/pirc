import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/harness.dart';

final _now = DateTime(2026, 11, 25, 11);

Map<String, Object?> _event({bool recurring = false}) => {
  'id': 'event:e1:2026-11-25T14:00',
  'type': 'event',
  'sourceId': 'e1',
  'title': 'Dentist',
  'startAt': DateTime(2026, 11, 25, 14).millisecondsSinceEpoch,
  'endAt': DateTime(2026, 11, 25, 15).millisecondsSinceEpoch,
  'allDay': false,
  'timezone': '+08:00',
  'revision': 3,
  'originalStart': '2026-11-25T14:00',
  'event': {
    'id': 'e1',
    'title': 'Dentist',
    'start': '2026-11-25T14:00',
    'end': '2026-11-25T15:00',
    'timezone': '+08:00',
    'allDay': false,
    'recurrence': recurring ? {'frequency': 'weekly'} : null,
  },
};

Map<String, Object?> _scheduleView() => {
  'schedule': {
    'id': 's1',
    'title': 'Check tests',
    'prompt': 'Run the tests',
    'cron': '0 9 * * *',
    'status': 'active',
    'workspaceId': 'laptop:pirc',
    'workspace': {
      'id': 'laptop:pirc',
      'name': 'pirc',
      'mode': 'default',
      'available': true,
    },
  },
  'runs': <Object?>[],
};

Future<FakeGateway> _pumpProject(
  WidgetTester tester, {
  double width = 375,
  double height = 700,
  double textScale = 1,
}) async {
  final g = FakeGateway();
  g.json['GET /api/sessions'] = (_) => {'sessions': <Object?>[]};
  g.json['GET /api/nodes'] = (_) => {
    'nodes': [
      {'id': 'laptop', 'workspaces': <Object?>[]},
    ],
  };
  g.json['POST /api/workspaces'] = (_) => reply(201, {
    'workspace': {
      'id': 'laptop:app',
      'hostId': 'h',
      'displayName': 'app',
      'mode': 'directory',
    },
  });
  final container = await pumpApp(
    tester,
    gateway: g,
    width: width,
    height: height,
    location: '/work',
    overrides: [clockProvider.overrideWithValue(() => _now)],
  );
  if (textScale != 1) {
    container.read(textScaleProvider.notifier).select(textScale);
    await tester.pumpAndSettle();
  }
  await _tap(tester, find.byTooltip('New project'));
  return g;
}

Future<FakeGateway> _pumpCalendar(
  WidgetTester tester, {
  List<Map<String, Object?>>? items,
  String location = '/calendar',
  double width = 375,
  double height = 700,
  double textScale = 1,
}) async {
  final g = FakeGateway();
  g.json['GET /api/calendar'] = (_) => {
    'items': items ?? <Map<String, Object?>>[],
    'nextCursor': null,
  };
  g.json['GET /api/calendar/events/e1'] = (_) => {
    'event': {...(_event()['event']! as Map), 'revision': 3},
  };
  g.json['GET /api/schedules'] = (_) => {'schedules': <Object?>[]};
  g.json['GET /api/schedules/s1'] = (_) => _scheduleView();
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
  final container = await pumpApp(
    tester,
    gateway: g,
    width: width,
    height: height,
    location: location,
    saved: Saved(prefs: {PrefKeys.gatewayUrl: 'https://gateway.test/'}),
    overrides: [clockProvider.overrideWithValue(() => _now)],
  );
  if (textScale != 1) {
    container.read(textScaleProvider.notifier).select(textScale);
    await tester.pumpAndSettle();
  }
  return g;
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _openNewEvent(WidgetTester tester) async {
  await _tap(tester, find.byTooltip('New'));
  await _tap(tester, find.widgetWithText(PircOptionRow, 'New event'));
}

Future<void> _openNewTask(WidgetTester tester) async {
  await _tap(tester, find.byTooltip('New'));
  await _tap(tester, find.widgetWithText(PircOptionRow, 'New agent task'));
}

/// A focused field stays inside the scroll viewport below the fixed header
/// and above the keyboard, with the header actions still on screen.
void _expectReachable(
  WidgetTester tester,
  Finder field, {
  required double height,
  required double keyboard,
}) {
  expect(find.byKey(const ValueKey('pirc-form-header')), findsOneWidget);
  final header = tester.getRect(find.byKey(const ValueKey('pirc-form-header')));
  final rect = tester.getRect(field);
  expect(header.top, greaterThanOrEqualTo(0));
  expect(rect.top, greaterThanOrEqualTo(header.bottom - 0.01));
  expect(rect.bottom, lessThanOrEqualTo(height - keyboard + 0.01));
  expect(find.byKey(const ValueKey('pirc-form-title')), findsOneWidget);
  expect(tester.takeException(), isNull);
}

void _expectFullScreen(WidgetTester tester) {
  expect(find.byKey(const ValueKey('pirc-form-fullscreen')), findsOneWidget);
  expect(find.byType(AlertDialog), findsNothing);
}

void _expectCenteredDialog(WidgetTester tester, double width) {
  expect(find.byKey(const ValueKey('pirc-form-dialog')), findsOneWidget);
  expect(find.byKey(const ValueKey('pirc-form-fullscreen')), findsNothing);
  final rect = tester.getRect(
    find
        .descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(Material),
        )
        .first,
  );
  expect(rect.width, lessThanOrEqualTo(520));
  expect(rect.center.dx, closeTo(width / 2, 0.5));
  expect(rect.left, greaterThanOrEqualTo(PircSpacing.stackXl));
  expect(rect.right, lessThanOrEqualTo(width - PircSpacing.stackXl));
  expect(tester.takeException(), isNull);
}

void main() {
  appTest('phone project form is full-screen and keeps the focused path '
      'above the IME', (tester) async {
    final g = await _pumpProject(tester);
    _expectFullScreen(tester);
    expect(find.byKey(const Key('project-cancel')), findsOneWidget);
    expect(find.byKey(const Key('project-create')), findsOneWidget);
    expect(find.text('New project'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('project-name')), 'app');
    await tester.enterText(find.byKey(const Key('project-path')), '~/code/app');
    await tester.pump();
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    _expectReachable(
      tester,
      find.byKey(const Key('project-path')),
      height: 700,
      keyboard: 300,
    );
    expect(find.text('~/code/app'), findsOneWidget);
    expect(g.sent('POST', '/api/workspaces'), isEmpty);

    await tester.tap(find.byKey(const Key('project-cancel')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('project-form')), findsNothing);
    expect(g.sent('POST', '/api/workspaces'), isEmpty);
  });

  appTest('phone event form is full-screen and keeps the focused notes '
      'above the IME', (tester) async {
    final g = await _pumpCalendar(tester);
    await _openNewEvent(tester);
    _expectFullScreen(tester);
    expect(find.byKey(const Key('event-cancel')), findsOneWidget);
    expect(find.byKey(const Key('event-save')), findsOneWidget);
    expect(find.byKey(const Key('event-start-date')), findsOneWidget);
    expect(find.byKey(const Key('event-start-time')), findsOneWidget);
    expect(find.byKey(const Key('event-location')), findsOneWidget);
    expect(find.byKey(const Key('event-notes')), findsOneWidget);

    await tester.enterText(find.byKey(const Key('event-title')), 'Lunch');
    await tester.enterText(find.byKey(const Key('event-notes')), 'Window seat');
    await tester.pump();
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    _expectReachable(
      tester,
      find.byKey(const Key('event-notes')),
      height: 700,
      keyboard: 300,
    );
    expect(find.text('Window seat'), findsOneWidget);
    expect(g.sent('POST', '/api/calendar/events'), isEmpty);

    await tester.tap(find.byKey(const Key('event-cancel')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('event-form')), findsNothing);
    expect(g.sent('POST', '/api/calendar/events'), isEmpty);
  });

  appTest('phone agent task form is full-screen and keeps the focused cron '
      'field above the IME', (tester) async {
    final g = await _pumpCalendar(tester);
    await _openNewTask(tester);
    _expectFullScreen(tester);
    expect(find.byKey(const Key('task-cancel')), findsOneWidget);
    expect(find.byKey(const Key('task-save')), findsOneWidget);
    expect(find.byKey(const Key('task-title')), findsOneWidget);
    expect(find.byKey(const Key('task-prompt')), findsOneWidget);
    expect(find.byKey(const Key('task-target')), findsOneWidget);
    expect(find.byKey(const Key('task-cron')), findsOneWidget);
    expect(
      tester.widget<FilledButton>(find.byKey(const Key('task-save'))).onPressed,
      isNull,
    );

    await tester.enterText(find.byKey(const Key('task-prompt')), 'Run tests');
    await tester.enterText(find.byKey(const Key('task-cron')), '0 8 * * 1-5');
    await tester.pump();
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    _expectReachable(
      tester,
      find.byKey(const Key('task-cron')),
      height: 700,
      keyboard: 300,
    );
    expect(find.text('0 8 * * 1-5'), findsOneWidget);
    expect(g.sent('POST', '/api/schedules'), isEmpty);

    await tester.tap(find.byKey(const Key('task-cancel')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('task-form')), findsNothing);
    expect(g.sent('POST', '/api/schedules'), isEmpty);
  });

  appTest('tablet and desktop forms use the centred limited-width dialog', (
    tester,
  ) async {
    await _pumpProject(tester, width: 1300, height: 900);
    _expectCenteredDialog(tester, 1300);
    await tester.tap(find.byKey(const Key('project-cancel')));
    await tester.pumpAndSettle();

    await _pumpCalendar(tester, width: 700, height: 900);
    await _openNewEvent(tester);
    _expectCenteredDialog(tester, 700);
    await tester.tap(find.byKey(const Key('event-cancel')));
    await tester.pumpAndSettle();

    await _openNewTask(tester);
    _expectCenteredDialog(tester, 700);
    await tester.tap(find.byKey(const Key('task-cancel')));
    await tester.pumpAndSettle();
  });

  appTest('limited-height landscape keeps project form reachable above the '
      'IME', (tester) async {
    final g = await _pumpProject(tester, width: 812, height: 500);
    _expectFullScreen(tester);
    expect(find.byKey(const Key('project-cancel')), findsOneWidget);
    expect(find.byKey(const Key('project-create')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('project-name')), 'app');
    await tester.enterText(find.byKey(const Key('project-path')), '~/code/app');
    await tester.pump();
    tester.view.viewInsets = const FakeViewPadding(bottom: 120);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    _expectReachable(
      tester,
      find.byKey(const Key('project-path')),
      height: 500,
      keyboard: 120,
    );
    await tester.tap(find.byKey(const Key('project-cancel')));
    await tester.pumpAndSettle();
    expect(g.sent('POST', '/api/workspaces'), isEmpty);
  });

  appTest('large text keeps event and task forms usable on a phone', (
    tester,
  ) async {
    final g = await _pumpCalendar(tester, textScale: 2);
    await _openNewEvent(tester);
    _expectFullScreen(tester);
    expect(find.byKey(const Key('event-start-date')), findsOneWidget);
    expect(find.byKey(const Key('event-start-time')), findsOneWidget);
    expect(find.byKey(const Key('event-end-date')), findsOneWidget);
    expect(find.byKey(const Key('event-end-time')), findsOneWidget);
    expect(find.byKey(const Key('event-cancel')), findsOneWidget);
    expect(find.byKey(const Key('event-save')), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(const Key('event-cancel')));
    await tester.pumpAndSettle();

    await _openNewTask(tester);
    _expectFullScreen(tester);
    expect(find.byKey(const Key('task-cancel')), findsOneWidget);
    expect(find.byKey(const Key('task-save')), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.enterText(find.byKey(const Key('task-prompt')), 'Run tests');
    await tester.pumpAndSettle();
    expect(find.text('Run tests'), findsOneWidget);
    await tester.tap(find.byKey(const Key('task-cancel')));
    await tester.pumpAndSettle();
    expect(g.sent('POST', '/api/schedules'), isEmpty);
  });

  appTest(
    'phone edit event keeps its values, keys and cancels without patching',
    (tester) async {
      final g = await _pumpCalendar(
        tester,
        items: [_event()],
        location: '/calendar?open=event:e1:2026-11-25T14:00',
      );
      await _tap(tester, find.text('Edit'));
      _expectFullScreen(tester);
      expect(find.text('Edit'), findsWidgets);
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('event-title')))
            .controller!
            .text,
        'Dentist',
      );
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('event-start-date')))
            .controller!
            .text,
        '2026-11-25',
      );
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('event-start-time')))
            .controller!
            .text,
        '14:00',
      );
      await tester.enterText(find.byKey(const Key('event-title')), 'Changed');
      await tester.pump();
      tester.view.viewInsets = const FakeViewPadding(bottom: 280);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      expect(find.text('Changed'), findsOneWidget);
      await tester.tap(find.byKey(const Key('event-cancel')));
      await tester.pumpAndSettle();
      expect(g.sent('PATCH', '/api/calendar/events/e1'), isEmpty);
      expect(g.sent('POST', '/api/calendar/events'), isEmpty);
    },
  );

  appTest('phone edit task keeps its values, keys and cancels without patching', (
    tester,
  ) async {
    final g = await _pumpCalendar(
      tester,
      items: [
        {
          'id':
              'schedule:s1:${DateTime(2026, 11, 25, 9).millisecondsSinceEpoch}',
          'type': 'schedule',
          'sourceId': 's1',
          'title': 'Check tests',
          'startAt': DateTime(2026, 11, 25, 9).millisecondsSinceEpoch,
          'endAt': DateTime(2026, 11, 25, 9).millisecondsSinceEpoch,
          'allDay': false,
          'state': 'planned',
          'schedule': {'id': 's1', 'title': 'Check tests', 'cron': '0 9 * * *'},
        },
      ],
      location:
          '/calendar?open=schedule:s1:${DateTime(2026, 11, 25, 9).millisecondsSinceEpoch}',
    );
    await _tap(tester, find.text('Edit task'));
    _expectFullScreen(tester);
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('task-title')))
          .controller!
          .text,
      'Check tests',
    );
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('task-prompt')))
          .controller!
          .text,
      'Run the tests',
    );
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('task-cron')))
          .controller!
          .text,
      '0 9 * * *',
    );
    await tester.enterText(find.byKey(const Key('task-prompt')), 'Changed');
    await tester.pump();
    tester.view.viewInsets = const FakeViewPadding(bottom: 280);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    expect(find.text('Changed'), findsOneWidget);
    await tester.tap(find.byKey(const Key('task-cancel')));
    await tester.pumpAndSettle();
    expect(g.sent('PATCH', '/api/schedules/s1'), isEmpty);
    expect(g.sent('POST', '/api/schedules'), isEmpty);
  });
}
