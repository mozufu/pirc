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
import 'support/updates_fixture.dart';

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
  testWidgets(
    'a real grouped settings switch drags, cancels, scrolls and buzzes once',
    (tester) async {
      final calls = _recordHaptics(tester);
      final container = await pumpApp(
        tester,
        gateway: FakeGateway(),
        width: 375,
        height: 640,
        location: '/settings/general',
      );
      final row = find.byKey(const ValueKey('avatar-movement'));
      await tester.scrollUntilVisible(row, 200);
      await tester.pumpAndSettle();
      final switchFinder = find.descendant(
        of: row,
        matching: find.byType(PircSwitch),
      );
      final knob = find.descendant(
        of: row,
        matching: find.byKey(const ValueKey('pirc-switch-knob')),
      );
      double knobLeft() =>
          tester.getTopLeft(knob).dx - tester.getTopLeft(switchFinder).dx;
      final page = tester.state<ScrollableState>(find.byType(Scrollable).first);
      final scrolled = page.position.pixels;
      expect(container.read(avatarMovementProvider), isFalse);
      expect(knobLeft(), 4);

      // A drag cancelled before release restores the knob, no toggle or buzz.
      final cancel = await tester.startGesture(tester.getCenter(switchFinder));
      await cancel.moveBy(const Offset(24, 0));
      await tester.pump();
      await cancel.moveBy(const Offset(-8, 0));
      await tester.pump();
      expect(knobLeft(), inExclusiveRange(4, 24));
      await cancel.cancel();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(knobLeft(), 4);
      expect(container.read(avatarMovementProvider), isFalse);
      expect(calls, isEmpty);

      // A vertical drag scrolls the page instead of toggling.
      await tester.drag(switchFinder, const Offset(0, 80));
      await tester.pumpAndSettle();
      expect(page.position.pixels, lessThan(scrolled));
      expect(container.read(avatarMovementProvider), isFalse);
      expect(calls, isEmpty);
      await tester.ensureVisible(row);
      await tester.pumpAndSettle();

      // Dragging the knob switches once with one haptic.
      final drag = await tester.startGesture(tester.getCenter(switchFinder));
      await drag.moveBy(const Offset(24, 0));
      await tester.pump();
      await drag.up();
      await tester.pumpAndSettle();
      expect(container.read(avatarMovementProvider), isTrue);
      expect(calls, hasLength(1));
      expect(knobLeft(), 24);

      // The row and the switch each toggle once, one haptic each.
      await tester.tap(find.text('Avatar movement'));
      await tester.pumpAndSettle();
      expect(container.read(avatarMovementProvider), isFalse);
      expect(calls, hasLength(2));
      await tester.tapAt(tester.getCenter(switchFinder));
      await tester.pumpAndSettle();
      expect(container.read(avatarMovementProvider), isTrue);
      expect(calls, hasLength(3));
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'the update switch with deferred haptics still gives one on save',
    (tester) async {
      final calls = _recordHaptics(tester);
      final gateway = FakeGateway();
      gateway.json['GET /api/updates'] = (_) => updatesJson();
      gateway.json['PATCH /api/updates/settings'] = (_) => {
        'settings': {
          'checkForUpdates': false,
          'alsoOfferPrereleases': false,
          'revision': 5,
        },
      };
      await pumpApp(
        tester,
        gateway: gateway,
        width: 375,
        height: 1600,
        location: '/settings/about',
        overrides: [clockProvider.overrideWithValue(() => updatesNow)],
      );
      final row = find.byKey(const Key('updates-check-setting'));
      await tester.scrollUntilVisible(row, 200);
      await tester.pumpAndSettle();
      final switchFinder = find.descendant(
        of: row,
        matching: find.byType(PircSwitch),
      );
      expect(tester.widget<PircSwitch>(switchFinder).value, isTrue);
      final drag = await tester.startGesture(tester.getCenter(switchFinder));
      await drag.moveBy(const Offset(-24, 0));
      await tester.pump();
      await drag.up();
      await tester.pumpAndSettle();
      expect(gateway.sent('PATCH', '/api/updates/settings').single.json, {
        'revision': 4,
        'checkForUpdates': false,
      });
      expect(tester.widget<PircSwitch>(switchFinder).value, isFalse);
      expect(calls, hasLength(1));
      await disposeApp(tester);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );
}
