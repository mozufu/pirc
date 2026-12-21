import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/harness.dart';

Map<String, Object?> _device(String name) => {
  'id': 'd1',
  'name': name,
  'createdAt': 1000,
  'expiresAt': 2000,
  'lastUsedAt': 1500,
};

FakeGateway _deviceGateway({String name = 'Pixel 9'}) {
  final gateway = FakeGateway();
  gateway.json['GET /api/device'] = (_) => {'device': _device(name)};
  return gateway;
}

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

double _nameShakeX(WidgetTester tester) {
  final transform = tester.widget<Transform>(
    find.byKey(PircInvalidShake.defaultTransformKey),
  );
  return transform.transform.storage[12];
}

Future<void> _submitWhitespace(WidgetTester tester) async {
  await tester.enterText(find.byKey(const Key('this-device-name')), '   ');
  await tester.pump();
  await tester.tap(find.byKey(const Key('this-device-save')));
  await tester.pump();
}

void main() {
  appTest(
    'an invalid device name shows the error, shakes once and gives one light '
    'haptic; typing does not repeat it',
    (tester) async {
      final calls = _recordHaptics(tester);
      await pumpApp(
        tester,
        gateway: _deviceGateway(),
        width: 375,
        height: 812,
        location: '/settings/device',
      );
      expect(calls, isEmpty);
      expect(_nameShakeX(tester), 0);

      await _submitWhitespace(tester);
      expect(find.text('A name must be 1 to 60 characters.'), findsOneWidget);
      final field = tester.widget<TextField>(
        find.byKey(const Key('this-device-name')),
      );
      expect(field.decoration?.errorText, 'A name must be 1 to 60 characters.');
      expect(calls, hasLength(1));
      expect(calls.single.arguments, 'HapticFeedbackType.lightImpact');

      await tester.pump(const Duration(milliseconds: 60));
      expect(_nameShakeX(tester), closeTo(6, 1e-6));
      await tester.pump(const Duration(milliseconds: 60));
      expect(_nameShakeX(tester), closeTo(-6, 1e-6));
      await tester.pump(const Duration(milliseconds: 60));
      expect(_nameShakeX(tester), closeTo(-4, 1e-6));
      await tester.pump(const Duration(milliseconds: 60));
      expect(_nameShakeX(tester), closeTo(3, 1e-6));
      await tester.pump(const Duration(milliseconds: 60));
      expect(_nameShakeX(tester), closeTo(0, 1e-6));
      await tester.pump(const Duration(milliseconds: 1));
      expect(tester.binding.transientCallbackCount, 0);

      // Typing after the error does not shake or buzz again.
      await tester.enterText(
        find.byKey(const Key('this-device-name')),
        'Pixel 9 Pro',
      );
      await tester.pump();
      expect(calls, hasLength(1));
      expect(_nameShakeX(tester), 0);
      await tester.pump(const Duration(milliseconds: 60));
      expect(calls, hasLength(1));
      expect(_nameShakeX(tester), 0);
      await tester.pump(const Duration(milliseconds: 1));
      expect(tester.binding.transientCallbackCount, 0);

      // Another explicit invalid save is one more light haptic and shake.
      await _submitWhitespace(tester);
      await tester.pump(const Duration(milliseconds: 120));
      expect(calls, hasLength(2));
      expect(_nameShakeX(tester), closeTo(-6, 1e-6));
      await tester.pump(const Duration(milliseconds: 180));
      await tester.pump(const Duration(milliseconds: 1));
      expect(_nameShakeX(tester), closeTo(0, 1e-6));
      expect(tester.binding.transientCallbackCount, 0);
    },
  );

  for (final mode in ['reduced', 'off']) {
    appTest('$mode motion keeps the device-name error and haptic but does not '
        'shake', (tester) async {
      final calls = _recordHaptics(tester);
      await pumpApp(
        tester,
        gateway: _deviceGateway(),
        width: 375,
        height: 812,
        location: '/settings/device',
        saved: Saved(
          prefs: {
            PrefKeys.gatewayUrl: 'https://gateway.test/',
            PrefKeys.motion: mode,
          },
        ),
      );
      await _submitWhitespace(tester);
      expect(find.text('A name must be 1 to 60 characters.'), findsOneWidget);
      expect(calls, hasLength(1));
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 60));
        expect(_nameShakeX(tester), 0);
      }
    });
  }

  appTest('system reduced motion keeps the device-name error without shaking', (
    tester,
  ) async {
    final calls = _recordHaptics(tester);
    await pumpApp(
      tester,
      gateway: _deviceGateway(),
      width: 375,
      height: 812,
      location: '/settings/device',
      reduceMotion: true,
    );
    await _submitWhitespace(tester);
    expect(find.text('A name must be 1 to 60 characters.'), findsOneWidget);
    expect(calls, hasLength(1));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 60));
      expect(_nameShakeX(tester), 0);
    }
  });

  appTest('the haptic setting off silences the invalid device name', (
    tester,
  ) async {
    final calls = _recordHaptics(tester);
    await pumpApp(
      tester,
      gateway: _deviceGateway(),
      width: 375,
      height: 812,
      location: '/settings/device',
      saved: Saved(
        prefs: {
          PrefKeys.gatewayUrl: 'https://gateway.test/',
          PrefKeys.haptics: false,
        },
      ),
    );
    await _submitWhitespace(tester);
    expect(find.text('A name must be 1 to 60 characters.'), findsOneWidget);
    expect(calls, isEmpty);
    await tester.pump(const Duration(milliseconds: 120));
    expect(_nameShakeX(tester), closeTo(-6, 1e-6));
  });

  appTest('the Web build refuses a name over 60 characters with the same '
      'invalid feedback', (tester) async {
    final calls = _recordHaptics(tester);
    await pumpApp(
      tester,
      gateway: _deviceGateway(),
      web: true,
      width: 375,
      height: 812,
      location: '/settings/device',
      saved: Saved(
        prefs: {
          PrefKeys.gatewayUrl: 'https://gateway.test/',
          PrefKeys.clientId: 'web-1',
          PrefKeys.language: 'zh-TW',
        },
      ),
    );
    await tester.enterText(find.byKey(const Key('this-device-name')), 'x' * 61);
    await tester.pump();
    await tester.tap(find.byKey(const Key('this-device-save')));
    await tester.pump();
    expect(find.text('名稱需為 1 至 60 個字元。'), findsOneWidget);
    expect(calls, hasLength(1));
    await tester.pump(const Duration(milliseconds: 120));
    expect(_nameShakeX(tester), closeTo(-6, 1e-6));
  });
}
