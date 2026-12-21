import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/calendar/calendar_data.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_client/pirc_client.dart';

import 'fonts.dart';
import 'harness.dart';

final _now = DateTime(2026, 11, 25, 11);

FakeGateway _gateway(Future<ApiResponse?> Function() calendar) {
  final g = FakeGateway();
  g.routes.add((r) {
    if (r.method == 'GET' && r.path == '/api/calendar') return calendar();
    if (r.method == 'GET' && r.path == '/api/schedules') {
      return reply(200, {'schedules': <Object?>[]});
    }
    return null;
  });
  return g;
}

Future<ProviderContainer> _open(
  WidgetTester tester,
  FakeGateway gateway,
  ThemeMode mode, {
  required double width,
  required bool chinese,
  bool settle = false,
}) async {
  final container = await pumpApp(
    tester,
    gateway: gateway,
    width: width,
    height: goldenHeight(width),
    location: '/calendar',
    saved: Saved(
      prefs: {
        PrefKeys.gatewayUrl: 'https://gateway.test/',
        if (chinese) PrefKeys.language: 'zh-TW',
      },
    ),
    reduceMotion: true,
    settle: settle,
    overrides: [clockProvider.overrideWithValue(() => _now)],
  );
  container.read(themeModeProvider.notifier).select(mode);
  await tester.pump();
  await tester.pump();
  return container;
}

/// Calendar loading states across every supported width, brightness and
/// language: the static first-load skeleton and the delayed spinner.
void runCalendarLoadingGoldens({required bool chinese}) {
  final suffix = chinese ? '_zh' : '';
  for (final width in goldenWidths) {
    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      testWidgets('calendar first-load skeleton${chinese ? ' zh-TW' : ''} '
          '${width.toInt()} ${mode.name}', (tester) async {
        await tester.runAsync(
          () => loadGoldenFonts(
            textFont: chinese
                ? cjkGoldenFont
                : '/System/Library/Fonts/SFNS.ttf',
          ),
        );
        final hold = Completer<ApiResponse?>();
        await _open(
          tester,
          _gateway(() => hold.future),
          mode,
          width: width,
          chinese: chinese,
        );
        // Let the 150 ms reduced-motion state fade settle so the skeleton
        // bones are visible in the golden.
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.byKey(const ValueKey('calendar-skeleton')), findsOneWidget);
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile(
            'goldens/calendar_skeleton${suffix}_${width.toInt()}_'
            '${mode.name}.png',
          ),
        );
        hold.complete(reply(200, {'items': <Object?>[], 'nextCursor': null}));
        await tester.pumpAndSettle();
        await disposeApp(tester);
      }, tags: const ['golden']);

      testWidgets('calendar delayed spinner${chinese ? ' zh-TW' : ''} '
          '${width.toInt()} ${mode.name}', (tester) async {
        await tester.runAsync(
          () => loadGoldenFonts(
            textFont: chinese
                ? cjkGoldenFont
                : '/System/Library/Fonts/SFNS.ttf',
          ),
        );
        var calls = 0;
        final hold = Completer<ApiResponse?>();
        final container = await _open(
          tester,
          _gateway(() {
            if (calls++ == 0) {
              return Future.value(
                reply(200, {'items': <Object?>[], 'nextCursor': null}),
              );
            }
            return hold.future;
          }),
          mode,
          width: width,
          chinese: chinese,
          settle: true,
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('calendar-skeleton')), findsNothing);
        expect(find.byKey(const ValueKey('calendar-error')), findsNothing);
        container
            .read(calendarPositionProvider.notifier)
            .show(CalendarView.week);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 310));
        await tester.pump(const Duration(milliseconds: 160));
        expect(find.byKey(const ValueKey('calendar-spinner')), findsOneWidget);
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile(
            'goldens/calendar_spinner${suffix}_${width.toInt()}_'
            '${mode.name}.png',
          ),
        );
        hold.complete(reply(200, {'items': <Object?>[], 'nextCursor': null}));
        await tester.pumpAndSettle();
        await disposeApp(tester);
      }, tags: const ['golden']);
    }
  }
}
