// what the old screen shows and sends once control has moved.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/work/panels/terminal_panel.dart';

import 'support/second_tab_session.dart';
import 'support/harness.dart';

const _base = '/api/sessions/s2';

/// Pumps up to [seconds] without waiting for endless animations.
Future<void> _wait(WidgetTester tester, int seconds) async {
  for (var i = 0; i < seconds; i++) {
    await tester.pump(const Duration(seconds: 1));
  }
}

void main() {
  group('a terminal under a lease that a second window replaced', () {
    Future<(ControlledSession, FakeEventSocket)> terminal(
      WidgetTester tester,
    ) async {
      final s = ControlledSession(tester);
      await s.open();
      final navigator = Navigator.of(
        tester.element(ControlledSession.composer),
        rootNavigator: true,
      );
      unawaited(
        navigator.push(
          MaterialPageRoute<void>(
            builder: (_) => const TerminalPage(
              sessionId: 's2',
              terminalId: 't1',
              title: 'bash',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final socket = s.gateway.socket('$_base/terminals/t1/stream')!;
      return (s, socket);
    }

    /// Types Esc and answers as the Node does (`terminal_error` in
    /// crates/pirc-node/src/streams.rs).
    Future<bool> typed(
      WidgetTester tester,
      ControlledSession s,
      FakeEventSocket socket,
    ) async {
      final before = socket.sent.length;
      final key = find.widgetWithText(TextButton, 'Esc');
      if (tester.widget<TextButton>(key).onPressed == null) return false;
      await tester.tap(key);
      await tester.pump();
      if (socket.sent.length == before) return false;
      final frame = socket.sent.last! as Map;
      final held =
          s.node?.clientId == frame['clientId'] &&
          s.node?.generation == frame['generation'];
      if (!held) {
        socket.push({
          'type': 'error',
          'code': 'lost_control',
          'message': 'Take control to type here',
        });
        await tester.pump();
        await tester.pump();
      }
      return held;
    }

    appTest('typing works, or the page offers to take control', (tester) async {
      final (s, socket) = await terminal(tester);
      expect(await typed(tester, s, socket), isTrue);
      // The second window of this browser opens the session and stays open.
      s.acquire(thisApp);
      for (var i = 0; i < 3; i++) {
        await _wait(tester, 10);
        expect(s.heartbeat(thisApp, s.mirror!.generation), isTrue);
      }
      final works = await typed(tester, s, socket);
      final offers = find.text('Take control').evaluate().isNotEmpty;
      final says = find.text('Take control to type here').evaluate().isNotEmpty;
      expect(
        works || offers,
        isTrue,
        reason:
            'terminal: the input is refused, the page says '
            '"Take control to type here": $says, a button to do so: $offers',
      );
    });

    appTest('control: another device leaves the button to take control', (
      tester,
    ) async {
      final (s, socket) = await terminal(tester);
      s.acquire('other-phone', force: true);
      await _wait(tester, 2);
      expect(await typed(tester, s, socket), isFalse);
      await tester.tap(find.text('Take control'));
      await _wait(tester, 2);
      expect(s.mirror!.clientId, thisApp);
      expect(await typed(tester, s, socket), isTrue);
    });
  });
}
