import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/connection.dart';
import 'package:pirc_app/src/connection/hints.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/harness.dart';

const _opening = Duration(seconds: 5);
final _trouble = find.textContaining(
  RegExp('Reconnecting|Not connected|No internet|Offline'),
);

void _send(WidgetTester tester, List<AppLifecycleState> states) {
  for (final state in states) {
    tester.binding.handleAppLifecycleStateChanged(state);
  }
}

/// Answers nothing before [_until].
class _SlowGateway extends FakeGateway {
  _SlowGateway(this._until);

  final Future<void> _until;

  @override
  Future<ApiResponse> answer(ApiRequest request) async {
    await _until;
    return super.answer(request);
  }
}

void main() {
  testWidgets('a slow start says nothing about it until five seconds', (
    tester,
  ) async {
    final hold = Completer<void>();
    final gateway = _SlowGateway(hold.future);
    await pumpApp(
      tester,
      gateway: gateway,
      openingPatience: _opening,
      settle: false,
    );
    await tester.pump(const Duration(milliseconds: 4900));
    expect(find.byType(LoadingOverlay), findsOneWidget);
    expect(find.byType(PircProgress), findsOneWidget);
    expect(_trouble, findsNothing);
    await tester.pump(const Duration(milliseconds: 200));
    expect(_trouble, findsOneWidget);
    hold.complete();
    await tester.pumpAndSettle();
    expect(_trouble, findsNothing);
    expect(find.text('Connected'), findsOneWidget);
  });

  testWidgets('a first try that fails is not told when the next one works', (
    tester,
  ) async {
    final gateway = FakeGateway()..sendError = const TransportException('down');
    final container = await pumpApp(
      tester,
      gateway: gateway,
      location: '/work',
      openingPatience: _opening,
      settle: false,
    );
    await tester.pump();
    await tester.pump();
    expect(container.read(connectionProvider).phase, ConnectionPhase.offline);
    expect(_trouble, findsNothing);
    gateway.sendError = null;
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
      expect(_trouble, findsNothing);
    }
    await tester.pumpAndSettle();
    expect(
      container.read(appConnectionStateProvider),
      AppConnectionState.online,
    );
  });

  testWidgets('a Gateway that stays away is told after five seconds', (
    tester,
  ) async {
    final gateway = FakeGateway()..sendError = const TransportException('down');
    await pumpApp(
      tester,
      gateway: gateway,
      location: '/work',
      openingPatience: _opening,
      settle: false,
    );
    await tester.pump(const Duration(milliseconds: 4900));
    expect(_trouble, findsNothing);
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump();
    expect(find.byType(ConnectionBanner), findsOneWidget);
    gateway.sendError = null;
    await tester.pump(const Duration(seconds: 25));
    await tester.pumpAndSettle();
    expect(find.byType(ConnectionBanner), findsNothing);
  });

  testWidgets('coming back to the app waits as long as a start', (
    tester,
  ) async {
    final gateway = FakeGateway();
    final container = await pumpApp(
      tester,
      gateway: gateway,
      openingPatience: _opening,
    );
    _send(tester, [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]);
    gateway.connectErrors['/api/hints'] = const TransportException('away');
    gateway.socket('/api/hints')!.serverClose(1006);
    await tester.pump();
    expect(
      container.read(appConnectionStateProvider),
      AppConnectionState.reconnecting,
    );
    await tester.pump(const Duration(milliseconds: 4900));
    expect(find.byType(ConnectionBanner), findsNothing);
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump();
    expect(find.byType(ConnectionBanner), findsOneWidget);
    gateway.connectErrors.clear();
    await tester.pump(const Duration(seconds: 25));
    await tester.pumpAndSettle();
    expect(find.byType(ConnectionBanner), findsNothing);
  });

  testWidgets('a short break in use is told nowhere', (tester) async {
    final gateway = FakeGateway();
    await pumpApp(tester, gateway: gateway);
    gateway.connectErrors['/api/hints'] = const TransportException('away');
    gateway.socket('/api/hints')!.serverClose(1006);
    await tester.pump(const Duration(milliseconds: 2900));
    expect(_trouble, findsNothing);
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump();
    // The banner, and the line under the title.
    expect(_trouble, findsNWidgets(2));
    gateway.connectErrors.clear();
    await tester.pump(const Duration(seconds: 25));
    await tester.pumpAndSettle();
  });
}
