import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_client/pirc_client.dart';

import 'support/harness.dart';
import 'support/second_tab_session.dart';

const _message = 'Please run the tests again';

/// Opens the conversation and types; nothing has been pressed yet.
Future<ControlledSession> _typed(WidgetTester tester) async {
  final s = ControlledSession(tester);
  await s.open();
  await s.type(_message);
  return s;
}

/// The one press sent the message once.
Future<void> _sends(WidgetTester tester, ControlledSession s) async {
  await s.press();
  await s.elapse(const Duration(seconds: 1));
  expect(s.acceptedTexts, [_message]);
  expect(s.draft, isEmpty);
}

void main() {
  appTest('the control route cannot be reached: it says so', (tester) async {
    final s = ControlledSession(tester);
    await s.open();
    s.acquire('other-phone', force: true);
    await tester.pumpAndSettle();
    await s.type(_message);
    s.controlUnreachable = true;

    await s.press();

    expect(s.accepted, isEmpty);
    expect(s.draft, _message);
    expect(
      find.textContaining('Your message was not sent.'),
      findsOneWidget,
      reason: '${visibleText(tester)}',
    );
  });

  appTest('control that takes long is waited for in words', (tester) async {
    final s = ControlledSession(tester);
    final hold = Completer<void>();
    s.gateway.routes.insert(0, (request) async {
      if (request.path.endsWith('/control/acquire') && s.node != null) {
        await hold.future;
      }
      return null;
    });
    await s.open();
    s.acquire('other-phone', force: true);
    await tester.pumpAndSettle();
    await s.type(_message);

    await s.press();
    await s.elapse(const Duration(seconds: 1));
    expect(find.text('Taking control…'), findsOneWidget);

    hold.complete();
    await s.elapse(const Duration(seconds: 1));
    expect(find.text('Taking control…'), findsNothing);
    expect(s.acceptedTexts, [_message]);
  });

  appTest('the lease ran out in the background: one press sends', (
    tester,
  ) async {
    final s = await _typed(tester);
    s.node!.expiresAt = s.mirror!.expiresAt = s.now - 1;

    await _sends(tester, s);
  });

  appTest('the Node restarted: one press sends', (tester) async {
    final s = await _typed(tester);
    s.restartNode();

    await _sends(tester, s);
  });

  appTest('another device holds control unseen: one press sends', (
    tester,
  ) async {
    final s = await _typed(tester);
    // The Node keeps the other device's lease, the Gateway has none.
    s.node = LeaseRow('other-phone', 5, s.now + 60000);
    s.mirror = null;
    await s.elapse(const Duration(seconds: 11));
    expect(s.view.control.name, isNot('mine'));

    await _sends(tester, s);
  });

  appTest('a tab that was hidden has control again on its return', (
    tester,
  ) async {
    final s = await _typed(tester);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.pump();
    // Its slowed timer let the lease run out.
    s.node!.expiresAt = s.mirror!.expiresAt = s.now - 1;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await s.elapse(const Duration(seconds: 1));
    expect(s.mirror!.expiresAt, greaterThan(s.now));

    await _sends(tester, s);
    expect(s.refused, isEmpty);
  });

  appTest('after a dropped socket the first send succeeds', (tester) async {
    final s = await _typed(tester);
    s.gateway.socket('/api/events')!.serverClose(1006);
    await tester.pump();
    s.acquire('other-phone', force: true);
    await s.elapse(const Duration(seconds: 5));

    await _sends(tester, s);
  });

  appTest('a second refusal is told and keeps the text', (tester) async {
    final s = await _typed(tester);
    s.gateway.routes.insert(
      0,
      (ApiRequest request) => request.path.endsWith('/commands')
          ? apiError(409, 'lost_control', 'gone')
          : null,
    );

    await s.press();
    await s.elapse(const Duration(seconds: 1));

    expect(s.draft, _message);
    expect(find.textContaining('Your message was not sent.'), findsOneWidget);
  });
}
