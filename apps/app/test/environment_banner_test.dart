import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/hints.dart';
import 'package:pirc_app/src/work/session_controller.dart';

import 'support/environment_states.dart';
import 'support/harness.dart';

const _base = '/api/sessions/s2';
const _transitions = '$_base/environment-transitions';
final _banner = find.byKey(const Key('environment-banner'));

Finder _inBanner(String text) =>
    find.descendant(of: _banner, matching: find.text(text));

/// The running spinner never settles.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<ProviderContainer> _open(
  WidgetTester tester,
  FakeGateway gateway,
) async {
  final container = await pumpApp(
    tester,
    gateway: gateway,
    location: '/work?open=s2',
    settle: false,
  );
  await _settle(tester);
  return container;
}

void main() {
  for (final scene in SwitchScene.values) {
    appTest('the ${scene.name} state says what happens and offers only what '
        'works', (tester) async {
      final fixture = switchGateway(scene);
      await _open(tester, fixture.gateway);
      expect(_inBanner(scene.english), findsOneWidget);
      for (final action in allSwitchActions) {
        expect(
          _inBanner(action),
          scene.actions.contains(action) ? findsOneWidget : findsNothing,
          reason: action,
        );
      }
    });
  }

  appTest('a confirmation lists what it covers', (tester) async {
    final fixture = switchGateway(SwitchScene.acknowledge);
    await _open(tester, fixture.gateway);
    for (final line in [
      '• Browser: 1, no longer watched',
      '• Approved command on the host: 1, no longer watched',
      '• Terminal on the host: 1, its effects may remain',
    ]) {
      expect(_inBanner(line), findsOneWidget);
    }
  });

  appTest('the end says nothing has started there', (tester) async {
    final fixture = switchGateway(SwitchScene.switched);
    await _open(tester, fixture.gateway);
    expect(_inBanner('Nothing has started there yet.'), findsOneWidget);
  });

  appTest('a switch opened elsewhere is not shown as the finished one', (
    tester,
  ) async {
    final fixture = switchGateway(SwitchScene.switched);
    final gateway = fixture.gateway;
    await _open(tester, gateway);
    expect(_inBanner('Switched'), findsOneWidget);
    gateway.json['GET $_base/environment'] = (_) => {
      ...fixture.environment(),
      'activeTransition': {'operationId': 'op2', 'state': 'accepted'},
    };
    gateway.routes.insert(
      0,
      (r) => r.path.startsWith(_transitions)
          ? reply(200, {
              'transition': {'operationId': 'op2', 'state': 'accepted'},
              'progress': {'state': 'stopping'},
            })
          : null,
    );
    gateway.socket('/api/hints')!.push({'type': 'sessions_changed'});
    await _settle(tester);
    expect(_inBanner('Switched'), findsOneWidget, reason: 'the step label');
    expect(_inBanner('Switching hosts'), findsOneWidget);
    expect(_inBanner('Cancel the switch'), findsOneWidget);
  });

  appTest('a host that is away can be cancelled without control', (
    tester,
  ) async {
    final fixture = switchGateway(SwitchScene.offline);
    final gateway = fixture.gateway;
    gateway.json['POST $_base/control/acquire'] = (_) =>
        apiError(503, 'node_offline', 'away');
    await _open(tester, gateway);
    await tester.tap(_inBanner('Cancel the switch'));
    await _settle(tester);
    final sent = gateway.sent('POST', '$_transitions/op1/cancel').single;
    expect((sent.json! as Map)['generation'], 0);
    expect((sent.json! as Map)['clientId'], isNotEmpty);
  });

  appTest('a switch under way stays after the feature is turned off', (
    tester,
  ) async {
    final fixture = switchGateway(
      SwitchScene.stopping,
      capabilities: capabilitiesJson(environmentSwitching: false),
    );
    await _open(tester, fixture.gateway);
    expect(_inBanner('Cancel the switch'), findsOneWidget);
    await tester.tap(find.byKey(const Key('environment-line')));
    await _settle(tester);
    expect(find.text('Switch host…'), findsNothing);
  });

  appTest('reading a switch that waits for review never advances it', (
    tester,
  ) async {
    final fixture = switchGateway(SwitchScene.review);
    final gateway = fixture.gateway;
    // A Gateway that announces every step it takes.
    gateway.routes.insert(0, (r) {
      if (r.path == '$_transitions/op1/advance') {
        gateway.socket('/api/hints')!.push({'type': 'sessions_changed'});
      }
      return null;
    });
    await _open(tester, gateway);
    for (var second = 0; second < 60; second++) {
      await tester.pump(const Duration(seconds: 1));
    }
    final advances = gateway.sent('POST', '$_transitions/op1/advance').length;
    expect(advances, inInclusiveRange(1, 9));
    expect(
      gateway.sent('GET', '$_base/environment').length,
      lessThan(advances + 4),
    );
  });

  appTest('reading again on a hint does not advance', (tester) async {
    final fixture = switchGateway(SwitchScene.stopping);
    final gateway = fixture.gateway;
    final container = await _open(tester, gateway);
    final advances = gateway.sent('POST', '$_transitions/op1/advance').length;
    for (var i = 0; i < 5; i++) {
      container.read(hintRevisionsProvider.notifier).bump('sessions_changed');
      await tester.pump(const Duration(milliseconds: 10));
    }
    expect(
      gateway.sent('POST', '$_transitions/op1/advance'),
      hasLength(advances),
    );
    expect(
      container.read(sessionControllerProvider('s2')).control,
      ControlState.mine,
    );
  });
}
