import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_app/l10n/app_localizations.dart';
import 'package:pirc_app/src/calendar/calendar_data.dart';
import 'package:pirc_app/src/calendar/calendar_month_chooser.dart';
import 'package:pirc_app/src/calendar/calendar_month_swipe.dart';
import 'package:pirc_app/src/calendar/calendar_screen.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_app/src/shell/app_drawer.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/harness.dart';

final _now = DateTime(2026, 11, 25, 11);

Map<String, Object?> _event(int day, {String title = 'Dentist'}) => {
  'id': 'event:e1:2026-11-${day.toString().padLeft(2, '0')}T14:00',
  'type': 'event',
  'sourceId': 'e1',
  'title': title,
  'startAt': DateTime(2026, 11, day, 14).millisecondsSinceEpoch,
  'endAt': DateTime(2026, 11, day, 15).millisecondsSinceEpoch,
  'allDay': false,
  'timezone': zoneOffset(_now),
  'revision': 1,
  'originalStart': '2026-11-${day.toString().padLeft(2, '0')}T14:00',
};

String _monthLabel(int month, {String locale = 'en', bool full = false}) =>
    (full ? DateFormat.MMMM(locale) : DateFormat.MMM(locale)).format(
      DateTime(2000, month),
    );

int _monthNumber(String fullLabel) =>
    [
      for (var month = 1; month <= 12; month++) _monthLabel(month, full: true),
    ].indexOf(fullLabel) +
    1;

Future<(FakeGateway, ProviderContainer)> _calendar(
  WidgetTester tester, {
  List<Map<String, Object?>>? items,
  double width = 1300,
  double height = 900,
  bool reduceMotion = false,
  Map<String, Object> prefs = const {},
}) async {
  final g = FakeGateway();
  g.json['GET /api/calendar'] = (_) => {
    'items': items ?? const <Object?>[],
    'nextCursor': null,
  };
  g.json['GET /api/schedules'] = (_) => {'schedules': <Object?>[]};
  final container = await pumpApp(
    tester,
    gateway: g,
    width: width,
    height: height,
    location: '/calendar',
    saved: Saved(
      prefs: {PrefKeys.gatewayUrl: 'https://gateway.test/', ...prefs},
    ),
    overrides: [clockProvider.overrideWithValue(() => _now)],
    reduceMotion: reduceMotion,
  );
  return (g, container);
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _setPosition(
  WidgetTester tester,
  ProviderContainer container,
  CalendarView view,
  DateTime anchor,
) async {
  final moves = container.read(calendarPositionProvider.notifier);
  moves.show(view);
  moves.select(anchor);
  await tester.pumpAndSettle();
}

Future<void> _swipeGesture(
  WidgetTester tester, {
  required bool left,
  bool settle = true,
}) async {
  final finder = find.byKey(const ValueKey('calendar-swipe'));
  final rect = tester.getRect(finder);
  final start = Offset(rect.center.dx + (left ? 60 : -60), rect.center.dy);
  final direction = left ? -1.0 : 1.0;
  final gesture = await tester.startGesture(start);
  await gesture.moveBy(Offset(20 * direction, 0));
  await tester.pump(const Duration(milliseconds: 16));
  await gesture.moveBy(Offset(100 * direction, 0));
  await tester.pump(const Duration(milliseconds: 16));
  await gesture.up();
  await tester.pump();
  if (settle) await tester.pumpAndSettle();
}

Future<void> _swipeLeft(WidgetTester tester) =>
    _swipeGesture(tester, left: true);

Future<void> _swipeRight(WidgetTester tester) =>
    _swipeGesture(tester, left: false);

const _sheetKey = ValueKey('pirc-sheet');
const _headingKey = ValueKey('calendar-heading');
const _chooserKey = ValueKey('calendar-month-chooser');
const _bandKey = ValueKey('calendar-chooser-band');
const _yearWheelKey = ValueKey('calendar-chooser-year-wheel');
const _monthWheelKey = ValueKey('calendar-chooser-month-wheel');
const _cancelKey = ValueKey('calendar-cancel');
const _confirmKey = ValueKey('calendar-confirm');

double _wheelExtent(WidgetTester tester, Key key) {
  final wheel = tester.widget<ListWheelScrollView>(
    find.descendant(
      of: find.byKey(key),
      matching: find.byType(ListWheelScrollView),
    ),
  );
  return wheel.itemExtent;
}

Future<void> _focusWheel(WidgetTester tester, Key key) async {
  await tester.tap(find.byKey(key));
  await tester.pumpAndSettle();
}

Future<void> _pressKey(
  WidgetTester tester,
  LogicalKeyboardKey key, {
  int times = 1,
  bool settle = true,
}) async {
  for (var i = 0; i < times; i++) {
    await tester.sendKeyEvent(key);
    if (settle) {
      await tester.pumpAndSettle();
    } else {
      await tester.pump();
    }
  }
}

Future<void> _scrollWheel(WidgetTester tester, Key key, int steps) async {
  final extent = _wheelExtent(tester, key);
  await tester.sendEventToBinding(
    PointerScrollEvent(
      position: tester.getCenter(find.byKey(key)),
      scrollDelta: Offset(0, extent * steps),
    ),
  );
  await tester.pumpAndSettle();
}

String _wheelValue(WidgetTester tester, Key key) =>
    tester.getSemantics(find.byKey(key)).value;

Future<void> _selectYearByKeys(WidgetTester tester, int delta) async {
  await _focusWheel(tester, _yearWheelKey);
  await _pressKey(
    tester,
    delta > 0 ? LogicalKeyboardKey.arrowDown : LogicalKeyboardKey.arrowUp,
    times: delta.abs(),
  );
}

Future<void> _selectMonthByKeys(WidgetTester tester, int delta) async {
  await _focusWheel(tester, _monthWheelKey);
  await _pressKey(
    tester,
    delta > 0 ? LogicalKeyboardKey.arrowDown : LogicalKeyboardKey.arrowUp,
    times: delta.abs(),
  );
}

void main() {
  appTest('a screen reader hears the chosen day and the days with events', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await _calendar(
      tester,
      items: [
        {
          'type': 'event',
          'sourceId': 'e1',
          'title': 'Review',
          'startAt': DateTime(2026, 11, 27, 10).millisecondsSinceEpoch,
          'endAt': DateTime(2026, 11, 27, 11).millisecondsSinceEpoch,
          'allDay': false,
          'revision': 1,
        },
      ],
      width: 375,
      height: 812,
    );
    final day = find.byKey(const Key('day-2026-11-27'));
    expect(
      tester.getSemantics(day),
      isSemantics(label: 'Fri, Nov 27 · 1 item', isSelected: false),
    );
    tester.semantics.tap(find.semantics.byLabel('Fri, Nov 27 · 1 item'));
    await tester.pumpAndSettle();
    expect(
      tester.getSemantics(day),
      isSemantics(isSelected: true, hasTapAction: true, isButton: true),
    );
    semantics.dispose();
  });

  appTest('empty week has a localized state and no empty day headers', (
    tester,
  ) async {
    final (_, container) = await _calendar(tester);
    container.read(calendarPositionProvider.notifier).show(CalendarView.week);
    await tester.pumpAndSettle();

    expect(find.text('Nothing scheduled this week'), findsOneWidget);
    for (var day = 22; day <= 28; day++) {
      final header = DateFormat.MMMEd('en').format(DateTime(2026, 11, day));
      expect(find.text(header), findsNothing, reason: 'no empty header $day');
    }
    expect(find.byType(CalendarMark), findsNothing);
  });

  appTest('a populated week keeps its daily headings', (tester) async {
    final (_, container) = await _calendar(tester, items: [_event(25)]);
    container.read(calendarPositionProvider.notifier).show(CalendarView.week);
    await tester.pumpAndSettle();

    expect(find.text('Nothing scheduled this week'), findsNothing);
    expect(find.text('Dentist'), findsOneWidget);
    for (var day = 22; day <= 28; day++) {
      final header = DateFormat.MMMEd('en').format(DateTime(2026, 11, day));
      expect(find.text(header), findsOneWidget);
    }
  });

  appTest('the view switch takes a touch over 44 of height', (tester) async {
    final (_, container) = await _calendar(tester);
    final track = find
        .descendant(
          of: find.byKey(const ValueKey('calendar-view-switch')),
          matching: find.byType(Container),
        )
        .first;
    final drawn = tester.getRect(track);
    expect(drawn.height, 42, reason: 'the switch looks as before');
    final week = tester.getCenter(
      find.byKey(const ValueKey('calendar-view-week')),
    );
    CalendarView view() => container.read(calendarPositionProvider).view;

    await tester.tapAt(Offset(week.dx, drawn.top - 3));
    await tester.pumpAndSettle();
    expect(view(), CalendarView.week);
    container.read(calendarPositionProvider.notifier).show(CalendarView.month);
    await tester.pumpAndSettle();
    await tester.tapAt(Offset(week.dx, drawn.bottom + 3));
    await tester.pumpAndSettle();
    expect(view(), CalendarView.week);
  });

  appTest('the view switch has no dividers and keeps rounded selected '
      'semantics and keyboard focus', (tester) async {
    final semantics = tester.ensureSemantics();
    final (_, container) = await _calendar(tester);
    final colors = PircColorTokens.of(
      tester.element(find.byType(CalendarScreen)),
    );
    final switchRoot = find.byKey(const ValueKey('calendar-view-switch'));
    final track = tester.widget<Container>(
      find.descendant(of: switchRoot, matching: find.byType(Container)).first,
    );
    final trackDecoration = track.decoration! as BoxDecoration;
    expect(trackDecoration.color, colors['fill.hover']);
    expect(trackDecoration.borderRadius, BorderRadius.circular(PircRadius.md));
    expect(track.padding, const EdgeInsets.all(3));
    final screen = find.byType(CalendarScreen);
    expect(
      find.descendant(
        of: screen,
        matching: find.byType(SegmentedButton<CalendarView>),
      ),
      findsNothing,
    );
    expect(find.byType(Segmented<CalendarView>), findsOneWidget);
    expect(
      find.descendant(of: screen, matching: find.byType(Divider)),
      findsNothing,
    );
    expect(
      find.descendant(of: screen, matching: find.byType(VerticalDivider)),
      findsNothing,
    );
    expect(find.byIcon(LucideIcons.check), findsNothing);

    final indicator = find.byKey(const ValueKey('segmented-indicator'));
    final indicatorDecoration =
        tester
                .widget<DecoratedBox>(
                  find
                      .descendant(
                        of: indicator,
                        matching: find.byType(DecoratedBox),
                      )
                      .first,
                )
                .decoration
            as BoxDecoration;
    expect(indicatorDecoration.color, colors['surface.layer']);
    expect(
      indicatorDecoration.borderRadius,
      BorderRadius.circular(PircRadius.md - 2),
    );
    expect(indicatorDecoration.boxShadow, hasLength(1));

    BoxDecoration segmentDecoration(String view) =>
        tester
                .widget<AnimatedContainer>(
                  find
                      .descendant(
                        of: find.byKey(ValueKey('calendar-view-$view')),
                        matching: find.byType(AnimatedContainer),
                      )
                      .first,
                )
                .decoration!
            as BoxDecoration;

    final unselected = segmentDecoration('week');
    expect(unselected.color, Colors.transparent);
    expect(unselected.boxShadow, isNull);

    final month = find.byKey(const ValueKey('calendar-view-month'));
    expect(
      tester.getSemantics(month),
      isSemantics(
        label: 'Month',
        isButton: true,
        isEnabled: true,
        isChecked: true,
        isInMutuallyExclusiveGroup: true,
        hasTapAction: true,
      ),
    );
    expect(
      tester.getSemantics(find.byKey(const ValueKey('calendar-view-week'))),
      isSemantics(
        label: 'Week',
        isButton: true,
        isEnabled: true,
        isChecked: false,
        isInMutuallyExclusiveGroup: true,
        hasTapAction: true,
      ),
    );

    final slider = tester.widget<AnimatedPositioned>(indicator);
    expect(slider.duration, PircMotion.standard);
    expect(slider.curve, PircMotion.ease);

    Focus.of(tester.element(find.text('Week'))).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(Focus.of(tester.element(find.text('Day'))).hasPrimaryFocus, isTrue);
    final dayBox = tester.widget<AnimatedContainer>(
      find
          .descendant(
            of: find.byKey(const ValueKey('calendar-view-day')),
            matching: find.byType(AnimatedContainer),
          )
          .first,
    );
    final focusBorder =
        (dayBox.foregroundDecoration! as BoxDecoration).border! as Border;
    expect(focusBorder.top.color, colors['accent.default']);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(container.read(calendarPositionProvider).view, CalendarView.day);
    expect(
      tester.getSemantics(find.byKey(const ValueKey('calendar-view-day'))),
      isSemantics(
        label: 'Day',
        isButton: true,
        isEnabled: true,
        isChecked: true,
        isInMutuallyExclusiveGroup: true,
        hasTapAction: true,
      ),
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(container.read(calendarPositionProvider).view, CalendarView.day);
    Focus.of(tester.element(find.text('List'))).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(container.read(calendarPositionProvider).view, CalendarView.list);
    semantics.dispose();
  });

  appTest('the view switch follows motion and fits a narrow large-text '
      'screen', (tester) async {
    final (_, container) = await _calendar(
      tester,
      width: 375,
      height: 812,
      reduceMotion: true,
    );
    container.read(textScaleProvider.notifier).select(1.3);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    AnimatedPositioned indicator() => tester.widget<AnimatedPositioned>(
      find.byKey(const ValueKey('segmented-indicator')),
    );
    expect(indicator().duration, Duration.zero);
    expect(indicator().curve, Curves.linear);
    for (final label in ['Month', 'Week', 'Day', 'List']) {
      final segment = find.byKey(
        ValueKey('calendar-view-${label.toLowerCase()}'),
      );
      expect(segment.hitTestable(), findsOneWidget);
      expect(tester.getRect(segment).right, lessThanOrEqualTo(375));
    }
    await _tap(tester, find.text('Week'));
    expect(container.read(calendarPositionProvider).view, CalendarView.week);

    container
        .read(motionPreferenceProvider.notifier)
        .select(PircMotionPreference.off);
    await tester.pumpAndSettle();
    expect(indicator().duration, Duration.zero);
    expect(indicator().curve, Curves.linear);
    expect(tester.takeException(), isNull);
  });

  appTest('the heading opens the wheel chooser in every view; cancel keeps '
      'the view, date and selection', (tester) async {
    final semantics = tester.ensureSemantics();
    final (_, container) = await _calendar(tester);
    final colors = PircColorTokens.of(
      tester.element(find.byType(CalendarScreen)),
    );

    for (final view in CalendarView.values) {
      container.read(calendarPositionProvider.notifier).show(view);
      await tester.pumpAndSettle();
      expect(find.byKey(_headingKey).hitTestable(), findsOneWidget);

      await _tap(tester, find.byKey(_headingKey));
      expect(find.byKey(_sheetKey), findsOneWidget);
      expect(find.byKey(_chooserKey), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(_sheetKey),
          matching: find.text('Choose month'),
        ),
        findsOneWidget,
      );
      expect(find.byIcon(LucideIcons.check), findsNothing);

      // The shared band sits behind both wheels at their centered selection.
      final band = find.byKey(_bandKey);
      final bandDecoration =
          tester.widget<DecoratedBox>(band).decoration as BoxDecoration;
      expect(bandDecoration.color, colors['surface.subtle']);
      expect(bandDecoration.borderRadius, BorderRadius.circular(PircRadius.lg));
      final bandRect = tester.getRect(band);
      final yearRect = tester.getRect(find.byKey(_yearWheelKey));
      final monthRect = tester.getRect(find.byKey(_monthWheelKey));
      expect(bandRect.left, lessThanOrEqualTo(yearRect.left));
      expect(bandRect.right, greaterThanOrEqualTo(monthRect.right));
      expect(bandRect.center.dy, closeTo(yearRect.center.dy, 0.5));
      expect(bandRect.center.dy, closeTo(monthRect.center.dy, 0.5));
      expect(yearRect.right, lessThanOrEqualTo(monthRect.left));

      // Both wheels start on the current selection and expose adjustable
      // semantics with the next and previous values.
      expect(
        tester.getSemantics(find.byKey(_yearWheelKey)),
        isSemantics(
          label: 'Year',
          value: '2026',
          increasedValue: '2027',
          decreasedValue: '2025',
          isSlider: true,
          isFocusable: true,
          hasIncreaseAction: true,
          hasDecreaseAction: true,
        ),
      );
      expect(
        tester.getSemantics(find.byKey(_monthWheelKey)),
        isSemantics(
          label: 'Month',
          value: _monthLabel(11, full: true),
          increasedValue: _monthLabel(12, full: true),
          decreasedValue: _monthLabel(10, full: true),
          isSlider: true,
          isFocusable: true,
          hasIncreaseAction: true,
          hasDecreaseAction: true,
        ),
      );

      await _tap(tester, find.byKey(_cancelKey));
      expect(find.byKey(_sheetKey), findsNothing);
      expect(container.read(calendarPositionProvider).view, view);
      expect(
        container.read(calendarPositionProvider).anchor,
        DateTime(2026, 11, 25),
      );
    }
    semantics.dispose();
  });

  appTest('month wheel loops across both boundaries without changing the '
      'year; only Done applies the pick', (tester) async {
    final semantics = tester.ensureSemantics();
    final (_, container) = await _calendar(tester);
    final moves = container.read(calendarPositionProvider.notifier);

    await _setPosition(
      tester,
      container,
      CalendarView.month,
      DateTime(2026, 12, 15),
    );
    await _tap(tester, find.byKey(_headingKey));
    expect(_wheelValue(tester, _yearWheelKey), '2026');
    expect(_wheelValue(tester, _monthWheelKey), _monthLabel(12, full: true));

    await _focusWheel(tester, _monthWheelKey);
    expect(
      tester.getSemantics(find.byKey(_monthWheelKey)),
      isSemantics(isFocused: true),
    );
    // December steps forward to January and keeps the same year.
    await _pressKey(tester, LogicalKeyboardKey.arrowDown);
    expect(_wheelValue(tester, _yearWheelKey), '2026');
    expect(_wheelValue(tester, _monthWheelKey), _monthLabel(1, full: true));
    expect(
      container.read(calendarPositionProvider).anchor,
      DateTime(2026, 12, 15),
    );

    // January steps back to December, still without changing the year.
    await _pressKey(tester, LogicalKeyboardKey.arrowUp);
    expect(_wheelValue(tester, _yearWheelKey), '2026');
    expect(_wheelValue(tester, _monthWheelKey), _monthLabel(12, full: true));
    await _pressKey(tester, LogicalKeyboardKey.arrowDown);
    expect(_wheelValue(tester, _monthWheelKey), _monthLabel(1, full: true));

    await _tap(tester, find.byKey(_cancelKey));
    expect(find.byKey(_sheetKey), findsNothing);
    expect(
      container.read(calendarPositionProvider).anchor,
      DateTime(2026, 12, 15),
    );
    expect(find.text('December 2026'), findsOneWidget);

    // Confirming the forward wrap applies January in the same year.
    await _tap(tester, find.byKey(_headingKey));
    await _focusWheel(tester, _monthWheelKey);
    await _pressKey(tester, LogicalKeyboardKey.arrowDown);
    expect(_wheelValue(tester, _yearWheelKey), '2026');
    expect(_wheelValue(tester, _monthWheelKey), _monthLabel(1, full: true));
    expect(
      container.read(calendarPositionProvider).anchor,
      DateTime(2026, 12, 15),
    );
    await _tap(tester, find.byKey(_confirmKey));
    expect(find.byKey(_sheetKey), findsNothing);
    expect(
      container.read(calendarPositionProvider).anchor,
      DateTime(2026, 1, 15),
    );
    expect(find.text('January 2026'), findsOneWidget);

    // And the backward wrap applies December in the same year.
    moves.select(DateTime(2026, 1, 15));
    await tester.pumpAndSettle();
    await _tap(tester, find.byKey(_headingKey));
    await _focusWheel(tester, _monthWheelKey);
    await _pressKey(tester, LogicalKeyboardKey.arrowUp);
    expect(_wheelValue(tester, _yearWheelKey), '2026');
    expect(_wheelValue(tester, _monthWheelKey), _monthLabel(12, full: true));
    await _tap(tester, find.byKey(_confirmKey));
    expect(
      container.read(calendarPositionProvider).anchor,
      DateTime(2026, 12, 15),
    );
    expect(find.text('December 2026'), findsOneWidget);
    semantics.dispose();
  });

  appTest('wheel drag, fling, mouse wheel and keyboard move year and month '
      'independently', (tester) async {
    final semantics = tester.ensureSemantics();
    final (_, container) = await _calendar(tester);
    await _tap(tester, find.byKey(_headingKey));
    expect(_wheelValue(tester, _yearWheelKey), '2026');
    expect(_wheelValue(tester, _monthWheelKey), _monthLabel(11, full: true));

    // Desktop mouse wheel: one item on month, then one on year.
    await _scrollWheel(tester, _monthWheelKey, 1);
    expect(_wheelValue(tester, _monthWheelKey), _monthLabel(12, full: true));
    expect(_wheelValue(tester, _yearWheelKey), '2026');
    await _scrollWheel(tester, _yearWheelKey, 1);
    expect(_wheelValue(tester, _yearWheelKey), '2027');
    expect(_wheelValue(tester, _monthWheelKey), _monthLabel(12, full: true));

    // Drag the year wheel and fling the month wheel.
    final yearExtent = _wheelExtent(tester, _yearWheelKey);
    await tester.drag(find.byKey(_yearWheelKey), Offset(0, yearExtent * 1.5));
    await tester.pumpAndSettle();
    final draggedYear = _wheelValue(tester, _yearWheelKey);
    expect(int.parse(draggedYear), isNot(2027));
    expect(_wheelValue(tester, _monthWheelKey), _monthLabel(12, full: true));

    await tester.fling(find.byKey(_monthWheelKey), const Offset(0, 160), 1200);
    await tester.pumpAndSettle();
    expect(_wheelValue(tester, _yearWheelKey), draggedYear);
    expect(
      _wheelValue(tester, _monthWheelKey),
      isNot(_monthLabel(12, full: true)),
    );

    // Keyboard arrows step each wheel without moving the other.
    final beforeYear = int.parse(_wheelValue(tester, _yearWheelKey));
    await _focusWheel(tester, _yearWheelKey);
    await _pressKey(tester, LogicalKeyboardKey.arrowUp);
    expect(int.parse(_wheelValue(tester, _yearWheelKey)), beforeYear - 1);
    final yearBeforeMonthKey = _wheelValue(tester, _yearWheelKey);
    final monthBefore = _wheelValue(tester, _monthWheelKey);
    await _focusWheel(tester, _monthWheelKey);
    await _pressKey(tester, LogicalKeyboardKey.arrowDown);
    expect(_wheelValue(tester, _monthWheelKey), isNot(monthBefore));
    expect(_wheelValue(tester, _yearWheelKey), yearBeforeMonthKey);

    // Page keys jump ten years and three months without moving the other
    // wheel.
    final yearBeforeJump = int.parse(_wheelValue(tester, _yearWheelKey));
    await _focusWheel(tester, _yearWheelKey);
    await _pressKey(tester, LogicalKeyboardKey.pageDown);
    expect(int.parse(_wheelValue(tester, _yearWheelKey)), yearBeforeJump + 10);
    await _pressKey(tester, LogicalKeyboardKey.pageUp);
    expect(int.parse(_wheelValue(tester, _yearWheelKey)), yearBeforeJump);
    final monthBeforeJump = _monthNumber(_wheelValue(tester, _monthWheelKey));
    final yearBeforeMonthJump = _wheelValue(tester, _yearWheelKey);
    await _focusWheel(tester, _monthWheelKey);
    await _pressKey(tester, LogicalKeyboardKey.pageDown);
    expect(
      _monthNumber(_wheelValue(tester, _monthWheelKey)),
      ((monthBeforeJump - 1 + 3) % 12) + 1,
    );
    await _pressKey(tester, LogicalKeyboardKey.pageUp);
    expect(_monthNumber(_wheelValue(tester, _monthWheelKey)), monthBeforeJump);
    expect(_wheelValue(tester, _yearWheelKey), yearBeforeMonthJump);
    expect(
      container.read(calendarPositionProvider).anchor,
      DateTime(2026, 11, 25),
    );
    await _tap(tester, find.byKey(_cancelKey));
    semantics.dispose();
  });

  appTest('wheel pick and end-of-month clamp keep the view', (tester) async {
    final (g, container) = await _calendar(tester);
    final moves = container.read(calendarPositionProvider.notifier);

    // Pick February 2036 with keyboard steps across the month loop boundary.
    await _tap(tester, find.byKey(_headingKey));
    await _selectYearByKeys(tester, 10);
    expect(_wheelValue(tester, _yearWheelKey), '2036');
    expect(_wheelValue(tester, _monthWheelKey), _monthLabel(11, full: true));
    await _selectMonthByKeys(tester, 3);
    expect(_wheelValue(tester, _monthWheelKey), _monthLabel(2, full: true));
    await _tap(tester, find.byKey(_confirmKey));
    expect(find.byKey(_sheetKey), findsNothing);
    expect(container.read(calendarPositionProvider).view, CalendarView.month);
    expect(
      container.read(calendarPositionProvider).anchor,
      DateTime(2036, 2, 25),
    );
    expect(find.text('February 2036'), findsOneWidget);
    expect(g.sent('GET', '/api/calendar'), isNotEmpty);

    final cases = <(CalendarView, DateTime, int, int, DateTime)>[
      (
        CalendarView.month,
        DateTime(2026, 1, 31),
        2026,
        2,
        DateTime(2026, 2, 28),
      ),
      (
        CalendarView.week,
        DateTime(2026, 3, 31),
        2026,
        4,
        DateTime(2026, 4, 30),
      ),
      (CalendarView.day, DateTime(2024, 3, 31), 2024, 2, DateTime(2024, 2, 29)),
      (
        CalendarView.list,
        DateTime(2026, 7, 31),
        2026,
        6,
        DateTime(2026, 6, 30),
      ),
    ];
    for (final (view, anchor, year, month, expected) in cases) {
      final semantics = tester.ensureSemantics();
      moves.show(view);
      moves.select(anchor);
      await tester.pumpAndSettle();
      await _tap(tester, find.byKey(_headingKey));
      await _selectYearByKeys(tester, year - anchor.year);
      await _selectMonthByKeys(tester, month - anchor.month);
      expect(_wheelValue(tester, _yearWheelKey), '$year');
      expect(
        _wheelValue(tester, _monthWheelKey),
        _monthLabel(month, full: true),
      );
      await _tap(tester, find.byKey(_confirmKey));
      final state = container.read(calendarPositionProvider);
      expect(state.view, view);
      expect(state.anchor, expected);
      if (view == CalendarView.day) {
        expect(find.byKey(const Key('hour-0')), findsOneWidget);
        expect(
          find.text(DateFormat.yMMMEd('en').format(expected)),
          findsOneWidget,
        );
      } else if (view == CalendarView.list) {
        expect(
          find.text(DateFormat.yMMMM('en').format(expected)),
          findsOneWidget,
        );
      }
      semantics.dispose();
    }
  });

  appTest('swipe changes the month in month, week and day views and clamps '
      'the day at month end', (tester) async {
    final (_, container) = await _calendar(tester);

    await _setPosition(
      tester,
      container,
      CalendarView.month,
      DateTime(2026, 1, 31),
    );
    await _swipeLeft(tester);
    expect(container.read(calendarPositionProvider).view, CalendarView.month);
    expect(
      container.read(calendarPositionProvider).anchor,
      DateTime(2026, 2, 28),
    );
    expect(find.text('February 2026'), findsOneWidget);
    await _swipeRight(tester);
    expect(
      container.read(calendarPositionProvider).anchor,
      DateTime(2026, 1, 28),
    );
    expect(find.text('January 2026'), findsOneWidget);

    await _setPosition(
      tester,
      container,
      CalendarView.week,
      DateTime(2026, 1, 31),
    );
    await _swipeLeft(tester);
    expect(container.read(calendarPositionProvider).view, CalendarView.week);
    expect(
      container.read(calendarPositionProvider).anchor,
      DateTime(2026, 2, 28),
    );
    expect(find.text('February 2026'), findsOneWidget);

    await _setPosition(
      tester,
      container,
      CalendarView.day,
      DateTime(2026, 1, 31),
    );
    await _swipeLeft(tester);
    expect(container.read(calendarPositionProvider).view, CalendarView.day);
    expect(
      container.read(calendarPositionProvider).anchor,
      DateTime(2026, 2, 28),
    );
    expect(find.byKey(const Key('hour-0')), findsOneWidget);
    expect(
      find.text(DateFormat.yMMMEd('en').format(DateTime(2026, 2, 28))),
      findsOneWidget,
    );

    await _setPosition(
      tester,
      container,
      CalendarView.list,
      DateTime(2026, 1, 31),
    );
    await _swipeLeft(tester);
    expect(container.read(calendarPositionProvider).view, CalendarView.list);
    expect(
      container.read(calendarPositionProvider).anchor,
      DateTime(2026, 1, 31),
    );
  });

  appTest('existing arrows keep their step behavior in every view', (
    tester,
  ) async {
    final (_, container) = await _calendar(tester);
    final moves = container.read(calendarPositionProvider.notifier);
    final anchor = DateTime(2026, 1, 31);
    final cases = <(CalendarView, DateTime, DateTime)>[
      (CalendarView.month, DateTime(2026, 2, 1), DateTime(2025, 12, 1)),
      (CalendarView.week, DateTime(2026, 2, 7), DateTime(2026, 1, 24)),
      (CalendarView.day, DateTime(2026, 2, 1), DateTime(2026, 1, 30)),
      (CalendarView.list, DateTime(2026, 3, 2), DateTime(2026, 1, 1)),
    ];
    for (final (view, next, previous) in cases) {
      moves.show(view);
      moves.select(anchor);
      await tester.pumpAndSettle();
      await _tap(tester, find.byTooltip('Next'));
      expect(container.read(calendarPositionProvider).anchor, next);
      await _setPosition(tester, container, view, anchor);
      await _tap(tester, find.byTooltip('Previous'));
      expect(container.read(calendarPositionProvider).anchor, previous);
    }
  });

  appTest('month swipe follows full, reduced and off motion', (tester) async {
    final (_, container) = await _calendar(tester);
    await _setPosition(
      tester,
      container,
      CalendarView.month,
      DateTime(2026, 11, 25),
    );
    await _swipeGesture(tester, left: true, settle: false);
    expect(
      container.read(calendarPositionProvider).anchor,
      DateTime(2026, 12, 25),
    );
    expect(find.byKey(const ValueKey('calendar-month-slide')), findsOneWidget);
    expect(find.byKey(const ValueKey('calendar-month-fade')), findsOneWidget);
    final fullTween = tester.widget<TweenAnimationBuilder<double>>(
      find.descendant(
        of: find.byType(CalendarMonthPage),
        matching: find.byType(TweenAnimationBuilder<double>),
      ),
    );
    expect(fullTween.duration, PircMotion.standard);
    expect(fullTween.curve, PircMotion.ease);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('calendar-month-slide')), findsOneWidget);
  });

  appTest('month swipe under reduced motion fades only', (tester) async {
    final (_, container) = await _calendar(tester, reduceMotion: true);
    await _setPosition(
      tester,
      container,
      CalendarView.month,
      DateTime(2026, 11, 25),
    );
    await _swipeGesture(tester, left: true, settle: false);
    expect(
      container.read(calendarPositionProvider).anchor,
      DateTime(2026, 12, 25),
    );
    expect(find.byKey(const ValueKey('calendar-month-slide')), findsNothing);
    expect(find.byKey(const ValueKey('calendar-month-fade')), findsOneWidget);
    final reducedTween = tester.widget<TweenAnimationBuilder<double>>(
      find.descendant(
        of: find.byType(CalendarMonthPage),
        matching: find.byType(TweenAnimationBuilder<double>),
      ),
    );
    expect(reducedTween.duration, PircMotion.fast);
    expect(reducedTween.curve, Curves.linear);
    await tester.pumpAndSettle();
  });

  appTest('month swipe with motion off changes instantly', (tester) async {
    final (_, container) = await _calendar(tester);
    container
        .read(motionPreferenceProvider.notifier)
        .select(PircMotionPreference.off);
    await _setPosition(
      tester,
      container,
      CalendarView.month,
      DateTime(2026, 11, 25),
    );
    await _swipeGesture(tester, left: true, settle: false);
    expect(
      container.read(calendarPositionProvider).anchor,
      DateTime(2026, 12, 25),
    );
    expect(find.text('December 2026'), findsOneWidget);
    expect(find.byKey(const ValueKey('calendar-month-slide')), findsNothing);
    expect(find.byKey(const ValueKey('calendar-month-fade')), findsNothing);
    expect(
      find.descendant(
        of: find.byType(CalendarMonthPage),
        matching: find.byType(TweenAnimationBuilder<double>),
      ),
      findsNothing,
    );
    await tester.pumpAndSettle();
  });

  appTest('swipe does not take the drawer or back edge gestures', (
    tester,
  ) async {
    final (_, container) = await _calendar(tester, width: 375, height: 812);
    final before = container.read(calendarPositionProvider).anchor;
    final swipeRect = tester.getRect(
      find.byKey(const ValueKey('calendar-swipe')),
    );

    await tester.flingFrom(
      Offset(369, swipeRect.center.dy),
      const Offset(-160, 0),
      1200,
    );
    await tester.pumpAndSettle();
    expect(container.read(calendarPositionProvider).anchor, before);
    expect(container.read(drawerOpenProvider), isFalse);

    await tester.flingFrom(
      Offset(8, swipeRect.center.dy),
      const Offset(160, 0),
      1200,
    );
    await tester.pumpAndSettle();
    expect(container.read(drawerOpenProvider), isTrue);
    expect(container.read(calendarPositionProvider).anchor, before);
  });

  appTest('vertical scroll and day long-press drag stay with the content', (
    tester,
  ) async {
    final (g, container) = await _calendar(tester);
    await _setPosition(
      tester,
      container,
      CalendarView.day,
      DateTime(2026, 11, 25),
    );
    final scrollable = find.descendant(
      of: find.byType(CalendarScreen),
      matching: find.byType(Scrollable),
    );
    expect(scrollable, findsOneWidget);
    await tester.drag(
      find.byKey(const ValueKey('calendar-swipe')),
      const Offset(0, -220),
    );
    await tester.pumpAndSettle();
    expect(
      container.read(calendarPositionProvider).anchor,
      DateTime(2026, 11, 25),
    );
    expect(
      tester.state<ScrollableState>(scrollable).position.pixels,
      greaterThan(0),
    );

    // A day long press drag still drafts the picked hour range.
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
    await _tap(tester, find.text('Cancel'));
    expect(g.sent('POST', '/api/calendar/events'), isEmpty);
  });

  appTest('full phone screen shows the chooser, swipe and empty week', (
    tester,
  ) async {
    final (_, container) = await _calendar(
      tester,
      width: 375,
      height: 812,
      items: [],
    );
    expect(find.byKey(_headingKey).hitTestable(), findsOneWidget);
    await _tap(tester, find.byKey(_headingKey));
    expect(find.byKey(_chooserKey).hitTestable(), findsOneWidget);
    expect(find.byKey(_cancelKey).hitTestable(), findsOneWidget);
    expect(find.byKey(_confirmKey).hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _selectYearByKeys(tester, 10);
    await _selectMonthByKeys(tester, 4);
    await _tap(tester, find.byKey(_confirmKey));
    expect(find.byKey(_sheetKey), findsNothing);
    expect(find.text('March 2036'), findsOneWidget);

    container.read(calendarPositionProvider.notifier).show(CalendarView.week);
    await tester.pumpAndSettle();
    expect(find.text('Nothing scheduled this week'), findsOneWidget);
    await _swipeLeft(tester);
    expect(container.read(calendarPositionProvider).view, CalendarView.week);
    expect(
      container.read(calendarPositionProvider).anchor,
      DateTime(2036, 4, 25),
    );
    expect(find.text('April 2036'), findsOneWidget);
    expect(find.text('Nothing scheduled this week'), findsOneWidget);
  });

  testWidgets('month chooser fits a small screen with large text and dark '
      'theme', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 480);
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    await tester.pumpWidget(
      MaterialApp(
        theme: PircTheme.of(Brightness.dark),
        locale: const Locale('en'),
        supportedLocales: const [Locale('en'), Locale('zh', 'TW')],
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: FilledButton(
                key: const ValueKey('open-chooser'),
                onPressed: () => showCalendarMonthChooser(
                  context,
                  initial: DateTime(2026, 11, 25),
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('open-chooser')));
    await tester.pumpAndSettle();
    expect(find.byKey(_chooserKey), findsOneWidget);
    expect(tester.takeException(), isNull);
    final chooser = tester.element(find.byKey(_chooserKey));
    expect(Theme.of(chooser).brightness, Brightness.dark);
    final colors = PircColorTokens.of(chooser);
    final bandDecoration =
        tester.widget<DecoratedBox>(find.byKey(_bandKey)).decoration
            as BoxDecoration;
    expect(bandDecoration.color, colors['surface.subtle']);
    final yearRect = tester.getRect(find.byKey(_yearWheelKey));
    final monthRect = tester.getRect(find.byKey(_monthWheelKey));
    expect(yearRect.right, lessThanOrEqualTo(monthRect.left));
    expect(monthRect.right, lessThanOrEqualTo(320));
    expect(find.byKey(_monthWheelKey).hitTestable(), findsOneWidget);

    // Touch drags still turn the wheel while the sheet itself can scroll.
    final monthBefore = _wheelValue(tester, _monthWheelKey);
    await tester.drag(find.byKey(_monthWheelKey), const Offset(0, 90));
    await tester.pumpAndSettle();
    expect(_wheelValue(tester, _monthWheelKey), isNot(monthBefore));
    expect(tester.takeException(), isNull);

    // At 200% text on a 320x480 window the sheet scrolls to its actions.
    await tester.ensureVisible(find.byKey(_confirmKey));
    await tester.pumpAndSettle();
    expect(find.byKey(_confirmKey).hitTestable(), findsOneWidget);
    expect(find.byKey(_cancelKey).hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _tap(tester, find.byKey(_cancelKey));
    expect(find.byKey(_sheetKey), findsNothing);
  });

  appTest('chooser follows reduced and off motion without checks', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final (_, container) = await _calendar(tester, reduceMotion: true);
    await _tap(tester, find.byKey(_headingKey));
    expect(find.byKey(_chooserKey), findsOneWidget);
    expect(find.byIcon(LucideIcons.check), findsNothing);
    final reducedFocus = tester.widget<AnimatedContainer>(
      find.byKey(const ValueKey('calendar-chooser-year-focus')),
    );
    expect(reducedFocus.duration, PircMotion.fast);
    expect(reducedFocus.curve, Curves.linear);
    await _focusWheel(tester, _yearWheelKey);
    await _pressKey(tester, LogicalKeyboardKey.arrowDown, settle: false);
    expect(_wheelValue(tester, _yearWheelKey), '2027');
    expect(
      find.descendant(
        of: find.byKey(_chooserKey),
        matching: find.byType(SlideTransition),
      ),
      findsNothing,
    );
    await _tap(tester, find.byKey(_cancelKey));

    container
        .read(motionPreferenceProvider.notifier)
        .select(PircMotionPreference.off);
    await tester.pumpAndSettle();
    await _tap(tester, find.byKey(_headingKey));
    expect(find.byKey(_chooserKey), findsOneWidget);
    final offFocus = tester.widget<AnimatedContainer>(
      find.byKey(const ValueKey('calendar-chooser-year-focus')),
    );
    expect(offFocus.duration, Duration.zero);
    await _focusWheel(tester, _yearWheelKey);
    await _pressKey(tester, LogicalKeyboardKey.arrowDown, settle: false);
    expect(_wheelValue(tester, _yearWheelKey), '2027');
    expect(
      find.descendant(
        of: find.byKey(_chooserKey),
        matching: find.byType(SlideTransition),
      ),
      findsNothing,
    );
    semantics.dispose();
  });

  appTest('zh-TW localizes the empty week and month chooser', (tester) async {
    final semantics = tester.ensureSemantics();
    final (_, container) = await _calendar(
      tester,
      width: 375,
      height: 812,
      items: [],
    );
    container.read(languageProvider.notifier).select('zh-TW');
    container.read(calendarPositionProvider.notifier).show(CalendarView.week);
    await tester.pumpAndSettle();

    expect(find.text('這週沒有排程'), findsOneWidget);
    for (var day = 22; day <= 28; day++) {
      final header = DateFormat.MMMEd('zh_TW').format(DateTime(2026, 11, day));
      expect(find.text(header), findsNothing, reason: 'no empty header $day');
    }

    await _tap(tester, find.byKey(_headingKey));
    expect(
      find.descendant(of: find.byKey(_sheetKey), matching: find.text('選擇月份')),
      findsOneWidget,
    );
    expect(find.byTooltip('上一年'), findsNothing);
    expect(find.byTooltip('下一年'), findsNothing);
    expect(
      tester.getSemantics(find.byKey(_yearWheelKey)),
      isSemantics(label: '年份', value: '2026'),
    );
    expect(
      tester.getSemantics(find.byKey(_monthWheelKey)),
      isSemantics(
        label: '月份',
        value: _monthLabel(11, locale: 'zh_TW', full: true),
      ),
    );
    expect(
      find.descendant(
        of: find.byKey(_monthWheelKey),
        matching: find.text(_monthLabel(11, locale: 'zh_TW')),
      ),
      findsOneWidget,
    );
    expect(find.text('完成'), findsOneWidget);
    expect(find.byIcon(LucideIcons.check), findsNothing);
    await _tap(tester, find.text('取消'));
    expect(find.byKey(_sheetKey), findsNothing);
    expect(container.read(calendarPositionProvider).view, CalendarView.week);
    expect(
      container.read(calendarPositionProvider).anchor,
      DateTime(2026, 11, 25),
    );
    semantics.dispose();
  });
}
