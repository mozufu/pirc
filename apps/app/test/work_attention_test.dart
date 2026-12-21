import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/router.dart';
import 'package:pirc_app/src/work/work_data.dart';
import 'package:pirc_app/src/work/work_list_screen.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/harness.dart';
import 'support/work_fixtures.dart';

List<MethodCall> _recordHaptics(WidgetTester tester) {
  final calls = <MethodCall>[];
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'HapticFeedback.vibrate') calls.add(call);
    return null;
  });
  addTearDown(
    () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
  );
  return calls;
}

Finder _rowFor(String title) => find.byWidgetPredicate(
  (widget) => widget is WorkRow && widget.item.title == title,
);

Color _rowBackground(WidgetTester tester, String title) {
  final row = _rowFor(title);
  expect(row, findsOneWidget, reason: title);
  final flash = find.descendant(
    of: row,
    matching: find.byType(PircAttentionFlash),
  );
  expect(flash, findsOneWidget, reason: '$title attention wrapper');
  final background = find.descendant(
    of: flash,
    matching: find.byKey(PircAttentionFlash.defaultBackgroundKey),
  );
  return tester.widget<ColoredBox>(background).color;
}

Finder _needsYouRow(String id) => find.byWidgetPredicate(
  (widget) =>
      widget is WorkRow &&
      widget.item is SessionItem &&
      (widget.item as SessionItem).session.id == id &&
      widget.item.needsYou,
  skipOffstage: false,
);

Future<void> _makeWaiting(
  WidgetTester tester,
  FakeGateway gateway,
  WorkFixture fixture,
  String id,
) async {
  final session = fixture.sessions.firstWhere((item) => item['id'] == id);
  session['runStatus'] = 'waiting_input';
  gateway.socket('/api/hints')!.push({'type': 'sessions_changed'});
  for (var i = 0; i < 50; i++) {
    await tester.pump();
    if (_needsYouRow(id).evaluate().isNotEmpty) {
      // Let the ticker start at elapsed zero so the next controlled pump
      // lands on the requested frame.
      await tester.pump();
      return;
    }
  }
  fail('row $id did not become waiting');
}

void main() {
  final accentSoft = PircTheme.colors(Brightness.light)['accent.soft']!;

  appTest(
    'a work row that newly needs attention flashes accent.soft once, never '
    'replays history and never buzzes',
    (tester) async {
      final calls = _recordHaptics(tester);
      final fixture = WorkFixture();
      final gateway = fixture.install();
      await pumpApp(
        tester,
        gateway: gateway,
        width: 375,
        height: 812,
        location: '/work',
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
      );
      expect(find.byType(WorkRow), findsAtLeastNWidgets(5));
      expect(_rowBackground(tester, 'Check the nightly test').a, 0);
      expect(_rowBackground(tester, 'Fix the login keyboard').a, 0);
      expect(_rowBackground(tester, 'Compare three API specs').a, 0);
      await tester.pump(const Duration(milliseconds: 250));
      expect(_rowBackground(tester, 'Check the nightly test').a, 0);
      expect(tester.binding.transientCallbackCount, 0);
      expect(calls, isEmpty);

      await _makeWaiting(tester, gateway, fixture, 's-fix');
      expect(_rowFor('Fix the login keyboard'), findsOneWidget);
      expect(_rowBackground(tester, 'Fix the login keyboard').a, 0);

      await tester.pump(const Duration(milliseconds: 250));
      expect(_rowBackground(tester, 'Fix the login keyboard'), accentSoft);
      expect(
        _rowBackground(tester, 'Check the nightly test').a,
        0,
        reason: 'an already waiting row does not replay',
      );
      expect(calls, isEmpty, reason: 'attention never uses haptics');

      await tester.pump(const Duration(milliseconds: 600));
      expect(_rowBackground(tester, 'Fix the login keyboard').a, 0);
      await tester.pump(const Duration(milliseconds: 1));
      expect(tester.binding.transientCallbackCount, 0);
      await tester.pump(const Duration(seconds: 1));
      expect(_rowBackground(tester, 'Fix the login keyboard').a, 0);
      expect(tester.binding.transientCallbackCount, 0);
      expect(calls, isEmpty);
    },
  );

  appTest('filters and a real hint-socket reconnect do not replay the flash', (
    tester,
  ) async {
    final calls = _recordHaptics(tester);
    final fixture = WorkFixture();
    final gateway = fixture.install();
    final container = await pumpApp(
      tester,
      gateway: gateway,
      width: 375,
      height: 812,
      location: '/work',
      overrides: [clockProvider.overrideWithValue(() => fixedNow)],
    );

    container.read(workFilterProvider.notifier).select(WorkFilter.needsYou);
    await tester.pump();
    expect(find.byType(WorkRow), findsNWidgets(2));
    await tester.pump(const Duration(milliseconds: 250));
    expect(_rowBackground(tester, 'Check the nightly test').a, 0);
    expect(_rowBackground(tester, 'Compare three API specs').a, 0);
    expect(tester.binding.transientCallbackCount, 0);

    container.read(workFilterProvider.notifier).select(WorkFilter.all);
    await tester.pump();
    expect(find.byType(WorkRow), findsAtLeastNWidgets(5));
    await tester.pump(const Duration(milliseconds: 250));
    expect(_rowBackground(tester, 'Check the nightly test').a, 0);
    expect(_rowBackground(tester, 'Fix the login keyboard').a, 0);
    expect(tester.binding.transientCallbackCount, 0);

    int hintSockets() => gateway.sockets
        .where((socket) => socket.target.path == '/api/hints')
        .length;
    expect(hintSockets(), 1);
    gateway.socket('/api/hints')!.serverClose(4400);
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    await tester.pump();
    expect(hintSockets(), 2);
    expect(find.byType(WorkRow), findsAtLeastNWidgets(5));
    expect(_rowBackground(tester, 'Check the nightly test').a, 0);
    expect(_rowBackground(tester, 'Compare three API specs').a, 0);
    await tester.pump(const Duration(milliseconds: 250));
    expect(_rowBackground(tester, 'Check the nightly test').a, 0);
    expect(_rowBackground(tester, 'Fix the login keyboard').a, 0);
    await tester.pumpAndSettle();
    expect(tester.binding.transientCallbackCount, 0);
    expect(calls, isEmpty);
  });

  for (final mode in ['reduced', 'off']) {
    appTest(
      '$mode motion ${mode == 'reduced' ? 'pulses for 150 ms' : 'skips the flash'} '
      'without haptics',
      (tester) async {
        final calls = _recordHaptics(tester);
        final fixture = WorkFixture();
        final gateway = fixture.install();
        await pumpApp(
          tester,
          gateway: gateway,
          width: 375,
          height: 812,
          location: '/work',
          saved: Saved(
            prefs: {
              PrefKeys.gatewayUrl: 'https://gateway.test/',
              PrefKeys.motion: mode,
            },
          ),
          overrides: [clockProvider.overrideWithValue(() => fixedNow)],
        );
        expect(_rowBackground(tester, 'Fix the login keyboard').a, 0);

        await _makeWaiting(tester, gateway, fixture, 's-fix');
        expect(_rowBackground(tester, 'Fix the login keyboard').a, 0);
        await tester.pump(const Duration(milliseconds: 75));
        if (mode == 'reduced') {
          expect(_rowBackground(tester, 'Fix the login keyboard'), accentSoft);
          await tester.pump(const Duration(milliseconds: 75));
        } else {
          expect(_rowBackground(tester, 'Fix the login keyboard').a, 0);
          await tester.pump(const Duration(milliseconds: 75));
          expect(_rowBackground(tester, 'Fix the login keyboard').a, 0);
        }
        expect(_rowBackground(tester, 'Fix the login keyboard').a, 0);
        expect(calls, isEmpty);
        await tester.pump(const Duration(milliseconds: 1));
        expect(tester.binding.transientCallbackCount, 0);
      },
    );
  }

  appTest('a work row changing while its tab is hidden never ticks and shows '
      'rest when the tab returns', (tester) async {
    final calls = _recordHaptics(tester);
    final fixture = WorkFixture();
    final gateway = fixture.install();
    final container = await pumpApp(
      tester,
      gateway: gateway,
      width: 375,
      height: 812,
      location: '/work',
      overrides: [clockProvider.overrideWithValue(() => fixedNow)],
    );

    container.read(routerProvider).go('/chat');
    await tester.pumpAndSettle();
    expect(find.byType(WorkListScreen, skipOffstage: false), findsOneWidget);

    final session = fixture.sessions.firstWhere(
      (item) => item['id'] == 's-fix',
    );
    session['runStatus'] = 'waiting_input';
    gateway.socket('/api/hints')!.push({'type': 'sessions_changed'});
    for (var i = 0; i < 50; i++) {
      await tester.pump();
      final list = container.read(workListProvider).value;
      final updated =
          list != null &&
          list.groups.any(
            (group) => group.items.any(
              (item) =>
                  item is SessionItem &&
                  item.session.id == 's-fix' &&
                  item.needsYou,
            ),
          );
      if (updated) break;
    }
    await tester.pump(const Duration(milliseconds: 250));

    container.read(routerProvider).go('/work');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(_rowFor('Fix the login keyboard'), findsOneWidget);
    expect(_rowBackground(tester, 'Fix the login keyboard').a, 0);
    await tester.pump(const Duration(milliseconds: 250));
    expect(_rowBackground(tester, 'Fix the login keyboard').a, 0);
    expect(calls, isEmpty);
  });
}
