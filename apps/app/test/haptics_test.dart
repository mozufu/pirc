import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/harness.dart';

final _now = DateTime(2026, 11, 27, 9);

List<MethodCall> _recordHaptics(WidgetTester tester) {
  final calls = <MethodCall>[];
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'HapticFeedback.vibrate') {
      calls.add(call);
    }
    return null;
  });
  addTearDown(
    () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
  );
  return calls;
}

Map<String, Object?> _pairingView(String status, {String? code}) => {
  'id': 'p1',
  'status': status,
  'expiresAt': _now.millisecondsSinceEpoch + 600000,
  'serverNow': _now.millisecondsSinceEpoch,
  'deviceName': 'Pixel 9',
  'platform': 'android',
  'pairing': {'idleDays': 7, 'maxDays': 30},
  'code': ?code,
};

FakeGateway _pairingGateway(Map<String, Object?> Function() current) {
  final gateway = FakeGateway();
  gateway.json['GET /api/pairing/approvals/p1'] = (_) => current();
  return gateway;
}

Future<void> _openPairing(
  WidgetTester tester,
  FakeGateway gateway, {
  Map<String, Object>? prefs,
}) {
  final base = Saved.unpaired();
  return pumpApp(
    tester,
    gateway: gateway,
    web: true,
    saved: Saved(prefs: {...base.prefs, ...?prefs}, secrets: const {}),
    location: '/?pair=p1',
    overrides: [clockProvider.overrideWithValue(() => _now)],
  );
}

void main() {
  appTest('the haptic setting turns feedback off and on in the running app', (
    tester,
  ) async {
    final calls = _recordHaptics(tester);
    final container = await pumpApp(
      tester,
      gateway: FakeGateway(),
      location: '/settings/general',
    );
    expect(container.read(hapticsProvider), isTrue);
    final row = find.byKey(const ValueKey('haptics'));
    await tester.scrollUntilVisible(row, 200);
    await tester.pumpAndSettle();

    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(container.read(hapticsProvider), isFalse);
    expect(calls, hasLength(1));

    final context = tester.element(find.byType(Scaffold).first);
    PircHaptics.light(context);
    await tester.pump();
    expect(calls, hasLength(1));

    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(container.read(hapticsProvider), isTrue);
    expect(calls, hasLength(1));
    PircHaptics.light(context);
    await tester.pump();
    expect(calls, hasLength(2));
  });

  appTest('an approval confirmation gives one light haptic', (tester) async {
    final calls = _recordHaptics(tester);
    final gateway = _pairingGateway(() => _pairingView('pending'));
    gateway.json['POST /api/pairing/approvals/p1/approve'] = (_) =>
        _pairingView('approved', code: '042917');
    await _openPairing(tester, gateway);
    expect(calls, isEmpty);
    await tester.tap(find.byKey(const Key('pairing-approval-approve')));
    await tester.pumpAndSettle();
    expect(calls, hasLength(1));
  });

  appTest('an approval refused elsewhere gives one light haptic', (
    tester,
  ) async {
    final calls = _recordHaptics(tester);
    var status = 'pending';
    final gateway = _pairingGateway(() => _pairingView(status));
    gateway.json['POST /api/pairing/approvals/p1/approve'] = (_) {
      status = 'denied';
      return apiError(409, 'conflict');
    };
    await _openPairing(tester, gateway);
    await tester.tap(find.byKey(const Key('pairing-approval-approve')));
    await tester.pumpAndSettle();
    expect(calls, hasLength(1));
    expect(find.text('This request was already decided.'), findsOneWidget);
  });

  appTest('the saved haptic preference off silences a confirmation', (
    tester,
  ) async {
    final calls = _recordHaptics(tester);
    final gateway = _pairingGateway(() => _pairingView('pending'));
    gateway.json['POST /api/pairing/approvals/p1/approve'] = (_) =>
        _pairingView('approved', code: '042917');
    await _openPairing(tester, gateway, prefs: {PrefKeys.haptics: false});
    await tester.tap(find.byKey(const Key('pairing-approval-approve')));
    await tester.pumpAndSettle();
    expect(calls, isEmpty);
  });

  testWidgets(
    'an unsupported platform does not call the haptic channel',
    (tester) async {
      final calls = _recordHaptics(tester);
      final gateway = _pairingGateway(() => _pairingView('pending'));
      gateway.json['POST /api/pairing/approvals/p1/approve'] = (_) =>
          _pairingView('approved', code: '042917');
      await _openPairing(tester, gateway);
      await tester.tap(find.byKey(const Key('pairing-approval-approve')));
      await tester.pumpAndSettle();
      expect(calls, isEmpty);
      expect(find.byKey(const Key('pairing-approval-code')), findsOneWidget);
      await disposeApp(tester);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  appTest('cancelling while an approval request is in flight stays silent', (
    tester,
  ) async {
    final calls = _recordHaptics(tester);
    final pending = Completer<ApiResponse?>();
    final gateway = _pairingGateway(() => _pairingView('pending'));
    gateway.routes.add((request) {
      expect(request.method, 'POST');
      return pending.future;
    });
    await _openPairing(tester, gateway);
    await tester.tap(find.byKey(const Key('pairing-approval-approve')));
    await tester.pump();
    expect(calls, isEmpty);
    // Leave the page before the response arrives.
    await tester.pumpWidget(const SizedBox());
    pending.complete(reply(200, _pairingView('approved', code: '042917')));
    await tester.pump();
    await tester.pump();
    expect(calls, isEmpty);
  });
}
