import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_ui/pirc_ui.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/platform/notifications.dart';
import 'package:pirc_app/src/platform/push.dart';
import 'package:pirc_app/src/preferences.dart';

import 'support/harness.dart';

final _now = DateTime(2026, 11, 25, 9);

Map<String, Object?> _phone({
  int revision = 4,
  String digestAt = '18:00',
  Object? quietHours,
}) => {
  'id': 'push-phone',
  'kind': 'unifiedpush',
  'name': 'Pixel 9',
  'host': 'ntfy.sh',
  'createdAt': 1,
  'lastSuccessAt': DateTime(2026, 11, 25, 8, 53).millisecondsSinceEpoch,
  'failing': false,
  'levels': {
    'needs_you': 'immediate',
    'done': 'digest',
    'progress': 'off',
    'calendar': 'immediate',
  },
  'quietHours': quietHours,
  'timeZone': 'Asia/Taipei',
  'lockScreen': 'title',
  'digestAt': digestAt,
  'revision': revision,
};

FakeGateway _notificationsGateway({Map<String, Object?>? quietHours}) {
  final gateway = FakeGateway();
  gateway.json['GET /api/push'] = (_) => {
    'publicKey': 'KEY',
    'subscriptions': [_phone(quietHours: quietHours)],
  };
  gateway.json['PATCH /api/push/subscriptions/push-phone'] = (request) {
    final body = request.json! as Map;
    final current = _phone(quietHours: quietHours);
    return {
      'subscription': {
        ...current,
        for (final MapEntry(:key, :value) in body.entries)
          if (key != 'revision' && key != 'levels') '$key': value,
        'levels': {
          ...current['levels']! as Map,
          ...(body['levels'] as Map? ?? const {}),
        },
        'revision': (body['revision'] as int) + 1,
      },
    };
  };
  return gateway;
}

Future<ProviderContainer> _openNotifications(
  WidgetTester tester, {
  FakeGateway? gateway,
  FakePush? push,
  FakeNotifications? notifications,
}) async {
  final container = await pumpApp(
    tester,
    gateway: gateway ?? _notificationsGateway(),
    location: '/settings/notifications',
    height: 2400,
    push:
        push ??
        FakePush(
          current: const PushStatus(
            PushState.on,
            distributor: 'io.heckel.ntfy',
            subscriptionId: 'push-phone',
            timeZone: 'Asia/Taipei',
          ),
        ),
    notifications: notifications ?? FakeNotifications(),
    overrides: [clockProvider.overrideWithValue(() => _now)],
  );
  return container;
}

Future<void> _openDigestTime(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('digest-at')));
  await tester.pumpAndSettle();
  expect(find.byType(PircTimePickerDialog), findsOneWidget);
}

void main() {
  group('notifications time picker', () {
    appTest('opens the pirc dial, selects, confirms and saves once', (
      tester,
    ) async {
      final gateway = _notificationsGateway();
      await _openNotifications(tester, gateway: gateway);
      await _openDigestTime(tester);

      expect(find.text('Select time'), findsOneWidget);
      expect(find.byKey(const Key('time-picker-dial')), findsOneWidget);
      expect(find.byKey(const Key('time-picker-period-am')), findsNothing);
      expect(find.text('18'), findsOneWidget);
      expect(find.text('00'), findsOneWidget);

      final semantics = tester.ensureSemantics();
      expect(find.bySemanticsLabel('Hour 18'), findsOneWidget);
      expect(find.bySemanticsLabel('Minute 00'), findsOneWidget);
      expect(
        find.bySemanticsLabel(RegExp('Select hours|Select hour')),
        findsOneWidget,
      );
      semantics.dispose();

      final primary = FocusManager.instance.primaryFocus;
      expect(primary, isNotNull);
      expect(
        primary!.context?.findAncestorWidgetOfExactType<PircTimePickerDialog>(),
        isNotNull,
      );

      await tester.tap(find.byKey(const Key('time-picker-mode-toggle')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('time-picker-hour-input')),
        '07',
      );
      await tester.enterText(
        find.byKey(const Key('time-picker-minute-input')),
        '30',
      );
      await tester.tap(find.byKey(const Key('time-picker-confirm')));
      await tester.pumpAndSettle();

      expect(find.byType(PircTimePickerDialog), findsNothing);
      final patches = gateway.sent(
        'PATCH',
        '/api/push/subscriptions/push-phone',
      );
      expect(patches, hasLength(1));
      expect((patches.single.json! as Map)['digestAt'], '07:30');
      expect(find.text('07:30'), findsOneWidget);
      expect(
        FocusManager.instance.primaryFocus?.context
            ?.findAncestorWidgetOfExactType<PircTimePickerDialog>(),
        isNull,
      );
    });

    appTest('cancel and Back return null without a save or double close', (
      tester,
    ) async {
      final gateway = _notificationsGateway();
      await _openNotifications(tester, gateway: gateway);
      await _openDigestTime(tester);
      await tester.tap(find.byKey(const Key('time-picker-cancel')));
      await tester.pumpAndSettle();
      expect(find.byType(PircTimePickerDialog), findsNothing);
      expect(
        gateway.sent('PATCH', '/api/push/subscriptions/push-phone'),
        isEmpty,
      );
      expect(find.text('18:00'), findsOneWidget);

      await _openDigestTime(tester);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(PircTimePickerDialog), findsNothing);
      expect(
        gateway.sent('PATCH', '/api/push/subscriptions/push-phone'),
        isEmpty,
      );
    });

    appTest('in-app errors keep the dialog open and save nothing', (
      tester,
    ) async {
      final gateway = _notificationsGateway();
      await _openNotifications(tester, gateway: gateway);
      await _openDigestTime(tester);
      await tester.tap(find.byKey(const Key('time-picker-mode-toggle')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('time-picker-hour-input')),
        '99',
      );
      await tester.tap(find.byKey(const Key('time-picker-confirm')));
      await tester.pump();
      expect(find.byType(PircTimePickerDialog), findsOneWidget);
      expect(find.text('Enter a valid time'), findsOneWidget);
      expect(
        gateway.sent('PATCH', '/api/push/subscriptions/push-phone'),
        isEmpty,
      );
      await tester.tap(find.byKey(const Key('time-picker-cancel')));
      await tester.pumpAndSettle();
    });

    appTest('Traditional Chinese uses localized labels and remains 24-hour', (
      tester,
    ) async {
      final container = await _openNotifications(tester);
      container.read(languageProvider.notifier).select('zh-TW');
      await tester.pumpAndSettle();
      await _openDigestTime(tester);
      final context = tester.element(find.byType(PircTimePickerDialog));
      final material = MaterialLocalizations.of(context);
      expect(find.text(material.okButtonLabel), findsOneWidget);
      expect(find.text(material.cancelButtonLabel), findsOneWidget);
      expect(find.text(material.timePickerDialHelpText), findsOneWidget);
      expect(find.text('Select time'), findsNothing);
      expect(find.byKey(const Key('time-picker-period-am')), findsNothing);
      expect(find.text('18'), findsOneWidget);
      await tester.tap(find.byKey(const Key('time-picker-cancel')));
      await tester.pumpAndSettle();
    });
  });
}
