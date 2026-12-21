import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/platform/notifications.dart';
import 'package:pirc_app/src/platform/push.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/harness.dart';

final _now = DateTime(2026, 11, 25, 9);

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

/// A push platform whose enable request never resolves until its test does.
class _PendingPush extends FakePush {
  _PendingPush()
    : super(current: const PushStatus(PushState.off, timeZone: 'UTC'));

  final pending = Completer<PushStatus>();
  int enables = 0;

  @override
  Future<PushStatus> enable(String distributor) {
    enables++;
    return pending.future;
  }
}

/// A push platform that loses the response when enabling.
class _LosingPush extends FakePush {
  _LosingPush()
    : super(current: const PushStatus(PushState.off, timeZone: 'UTC'));

  int enables = 0;

  @override
  Future<PushStatus> enable(String distributor) async {
    enables++;
    throw const TransportException('response lost');
  }
}

Map<String, Object?> _phone({
  int revision = 4,
  Map<String, String>? levels,
  Object? quietHours,
  String lockScreen = 'title',
  String digestAt = '18:00',
}) => {
  'id': 'push-phone',
  'kind': 'unifiedpush',
  'name': 'Pixel 9',
  'host': 'ntfy.sh',
  'createdAt': 1,
  'lastSuccessAt': DateTime(2026, 11, 25, 8, 53).millisecondsSinceEpoch,
  'failing': false,
  'levels':
      levels ??
      {
        'needs_you': 'immediate',
        'done': 'digest',
        'progress': 'off',
        'calendar': 'immediate',
      },
  'quietHours': quietHours,
  'timeZone': 'Asia/Taipei',
  'lockScreen': lockScreen,
  'digestAt': digestAt,
  'revision': revision,
};

/// The Gateway with this phone's target; PATCH answers with [patch].
FakeGateway _gateway({
  Object? Function(ApiRequest request)? patch,
  List<Map<String, Object?>>? targets,
}) {
  final gateway = FakeGateway();
  gateway.json['GET /api/push'] = (_) => {
    'publicKey': 'KEY',
    'subscriptions': targets ?? [_phone()],
  };
  gateway.json['PATCH /api/push/subscriptions/push-phone'] =
      patch ??
      (request) {
        final body = request.json! as Map;
        final current = _phone();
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
  gateway.json['POST /api/push/test'] = (_) => {'delivered': 1};
  return gateway;
}

Future<FakeGateway> _open(
  WidgetTester tester, {
  FakeGateway? gateway,
  FakePush? push,
  FakeNotifications? notifications,
}) async {
  final g = gateway ?? _gateway();
  await pumpApp(
    tester,
    gateway: g,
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
  return g;
}

Future<void> _pick(WidgetTester tester, String dropdown, String item) async {
  await tester.tap(find.byKey(Key(dropdown)));
  await tester.pumpAndSettle();
  await tester.tap(find.text(item).last);
  await tester.pumpAndSettle();
}

Map _patch(FakeGateway g, [int index = 0]) =>
    g.sent('PATCH', '/api/push/subscriptions/push-phone').elementAt(index).json!
        as Map;

String? _dropdownValue(WidgetTester tester, String key) =>
    tester.widget<PircSelectField<Object?>>(find.byKey(Key(key))).value
        as String?;

void main() {
  appTest('shows this phone, its distributor and its preferences', (
    tester,
  ) async {
    await _open(tester);
    expect(find.text('This phone gets notifications'), findsOneWidget);
    expect(
      find.text('UnifiedPush · ntfy · last delivered 08:53'),
      findsOneWidget,
    );
    expect(
      tester
          .widget<GroupedSwitchRow>(find.byKey(const Key('push-switch')))
          .value,
      isTrue,
    );
    for (final name in [
      'Needs you',
      'Done',
      'Progress',
      'Calendar reminders',
    ]) {
      expect(find.text(name), findsOneWidget);
    }
    expect(_dropdownValue(tester, 'level-needs_you'), 'immediate');
    expect(_dropdownValue(tester, 'level-done'), 'digest');
    expect(_dropdownValue(tester, 'level-progress'), 'off');
    expect(find.text('18:00'), findsOneWidget);
    expect(_dropdownValue(tester, 'lock-screen'), 'title');
    expect(find.text('Times are in Asia/Taipei.'), findsOneWidget);
    // "Title only" depends on Android's own lock screen setting; it says so.
    expect(
      find.textContaining('hides sensitive notification content'),
      findsOneWidget,
    );
    expect(find.text('This phone'), findsOneWidget);
  });

  appTest('a change is saved with the revision, the next with the new one', (
    tester,
  ) async {
    final g = await _open(tester);
    await _pick(tester, 'level-done', 'Off');
    expect(_patch(g), {
      'revision': 4,
      'levels': {'done': 'off'},
    });
    expect(_dropdownValue(tester, 'level-done'), 'off');
    await _pick(tester, 'lock-screen', 'Everything');
    expect(_patch(g, 1), {'revision': 5, 'lockScreen': 'full'});
    expect(_dropdownValue(tester, 'lock-screen'), 'full');
  });

  appTest('quiet hours turn on with a default, may cross midnight, and off', (
    tester,
  ) async {
    final g = await _open(tester);
    await tester.tap(find.byKey(const Key('quiet-hours')));
    await tester.pumpAndSettle();
    expect(_patch(g), {
      'revision': 4,
      'quietHours': {'start': '22:00', 'end': '07:00'},
    });
    expect(find.text('22:00'), findsOneWidget);
    expect(find.text('07:00'), findsOneWidget);
    await tester.tap(find.byKey(const Key('quiet-hours')));
    await tester.pumpAndSettle();
    expect(_patch(g, 1), {'revision': 5, 'quietHours': null});
    expect(find.text('22:00'), findsNothing);
  });

  appTest('a conflict shows the current values and says so', (tester) async {
    final g = _gateway(
      patch: (_) => apiError409({
        'subscription': _phone(
          revision: 9,
          levels: {
            'needs_you': 'digest',
            'done': 'immediate',
            'progress': 'off',
            'calendar': 'off',
          },
          lockScreen: 'hidden',
        ),
      }),
    );
    await _open(tester, gateway: g);
    await _pick(tester, 'level-done', 'Off');
    expect(_patch(g)['revision'], 4);
    expect(
      find.textContaining('These settings were changed elsewhere.'),
      findsOneWidget,
    );
    // The values now at the Gateway, not the change that was refused.
    expect(_dropdownValue(tester, 'level-done'), 'immediate');
    expect(_dropdownValue(tester, 'level-needs_you'), 'digest');
    expect(_dropdownValue(tester, 'lock-screen'), 'hidden');
    // The next change is made at the current revision.
    g.json['PATCH /api/push/subscriptions/push-phone'] = (_) => {
      'subscription': _phone(revision: 10),
    };
    await _pick(tester, 'level-calendar', 'At once');
    expect(_patch(g, 1)['revision'], 9);
    expect(
      find.textContaining('These settings were changed elsewhere.'),
      findsNothing,
    );
  });

  appTest('turning push on uses the only distributor and asks permission', (
    tester,
  ) async {
    final push = FakePush();
    final notifications = FakeNotifications();
    await _open(
      tester,
      gateway: _gateway(targets: const []),
      push: push,
      notifications: notifications,
    );
    expect(find.text('This phone gets no notifications'), findsOneWidget);
    expect(find.text('ntfy'), findsOneWidget);
    expect(find.text('Needs you'), findsNothing);
    await tester.tap(find.byKey(const Key('push-switch')));
    await tester.pumpAndSettle();
    expect(notifications.asked, 1);
    expect(push.calls, ['configure', 'enable io.heckel.ntfy']);
    expect(find.text('This phone gets notifications'), findsOneWidget);
    await tester.tap(find.byKey(const Key('push-switch')));
    await tester.pumpAndSettle();
    expect(push.calls.last, 'disable');
  });

  appTest('with no distributor it says how to get one and push stays off', (
    tester,
  ) async {
    final push = FakePush(installed: const []);
    await _open(
      tester,
      gateway: _gateway(targets: const []),
      push: push,
    );
    expect(find.textContaining('such as ntfy'), findsOneWidget);
    final toggle = tester.widget<GroupedSwitchRow>(
      find.byKey(const Key('push-switch')),
    );
    expect(toggle.value, isFalse);
    expect(toggle.onChanged, isNull);
  });

  appTest('with several distributors one is chosen first', (tester) async {
    final push = FakePush(
      installed: const [
        PushDistributor('io.heckel.ntfy', 'ntfy'),
        PushDistributor('org.unifiedpush.distributor.nextpush', 'NextPush'),
      ],
    );
    await _open(
      tester,
      gateway: _gateway(targets: const []),
      push: push,
    );
    await tester.tap(find.byKey(const Key('push-switch')));
    await tester.pumpAndSettle();
    expect(push.calls, ['configure']);
    await _pick(tester, 'push-distributor', 'NextPush');
    await tester.tap(find.byKey(const Key('push-switch')));
    await tester.pumpAndSettle();
    expect(push.calls.last, 'enable org.unifiedpush.distributor.nextpush');
  });

  appTest('the permission is asked from this page', (tester) async {
    final notifications = FakeNotifications();
    await _open(tester, notifications: notifications);
    expect(notifications.asked, 0);
    expect(
      find.text('Android does not let pirc show notifications'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('ask-permission')));
    await tester.pumpAndSettle();
    expect(notifications.asked, 1);
    expect(find.text('pirc may show notifications'), findsOneWidget);
    await tester.tap(find.text('Open system notification settings'));
    expect(notifications.settingsOpened, 1);
  });

  appTest('the overlay switch shows off until "Display over other apps"', (
    tester,
  ) async {
    final notifications = FakeNotifications();
    await _open(tester, notifications: notifications);
    GroupedSwitchRow overlay() =>
        tester.widget(find.byKey(const Key('overlay-switch')));
    expect(overlay().value, isFalse);
    await tester.tap(find.byKey(const Key('overlay-switch')));
    await tester.pumpAndSettle();
    // The system page opened; still off until it is granted.
    expect(notifications.overlayPages, 1);
    expect(overlay().value, isFalse);
    expect(find.textContaining('Off until'), findsOneWidget);
    notifications.overlayAllowed = true;
    notifications.resume();
    await tester.pumpAndSettle();
    expect(overlay().value, isTrue);
    await tester.tap(find.byKey(const Key('overlay-switch')));
    await tester.pumpAndSettle();
    expect(overlay().value, isFalse);
    expect(notifications.overlayWanted, isFalse);
  });

  appTest('Send test asks the Gateway', (tester) async {
    final g = await _open(tester);
    await tester.tap(find.byKey(const Key('send-test')));
    await tester.pumpAndSettle();
    expect(g.sent('POST', '/api/push/test'), hasLength(1));
    expect(find.text('Sent to 1 targets.'), findsOneWidget);
  });

  appTest(
    'an unknown notification setting save says so and only checks again',
    (tester) async {
      final g = await _open(
        tester,
        gateway: _gateway(
          patch: (_) => throw const TransportException('response lost'),
        ),
      );
      await _pick(tester, 'level-done', 'Off');
      expect(find.byKey(const ValueKey('notifications-error')), findsOneWidget);
      expect(
        find.text(
          'Not sure the notification setting reached the Gateway. The current '
          'values were read again.',
        ),
        findsOneWidget,
      );
      expect(find.text('Check status'), findsOneWidget);
      expect(find.text('Try again'), findsNothing);
      expect(find.byType(SnackBar), findsNothing);
      final patches = g
          .sent('PATCH', '/api/push/subscriptions/push-phone')
          .length;
      expect(patches, 1);
      final reads = g.sent('GET', '/api/push').length;
      await tester.tap(
        find.byKey(const ValueKey('notifications-error-action')),
      );
      await tester.pumpAndSettle();
      expect(g.sent('GET', '/api/push').length, greaterThan(reads));
      expect(
        g.sent('PATCH', '/api/push/subscriptions/push-phone').length,
        patches,
      );
      expect(find.byKey(const ValueKey('notifications-error')), findsNothing);
    },
  );

  appTest('an unknown test push only checks and never sends another', (
    tester,
  ) async {
    final g = await _open(tester);
    g.json['POST /api/push/test'] = (_) =>
        throw const TransportException('response lost');
    await tester.tap(find.byKey(const Key('send-test')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('notifications-error')), findsOneWidget);
    expect(
      find.text(
        'Not sure the test notification was sent. Check this phone\'s '
        'notifications.',
      ),
      findsOneWidget,
    );
    expect(find.text('Check status'), findsOneWidget);
    expect(find.text('Try again'), findsNothing);
    expect(find.byType(SnackBar), findsNothing);
    final posts = g.sent('POST', '/api/push/test').length;
    expect(posts, 1);
    final reads = g.sent('GET', '/api/push').length;
    await tester.tap(find.byKey(const ValueKey('notifications-error-action')));
    await tester.pumpAndSettle();
    expect(g.sent('GET', '/api/push').length, greaterThan(reads));
    expect(g.sent('POST', '/api/push/test').length, posts);
    expect(find.byKey(const ValueKey('notifications-error')), findsNothing);
  });

  appTest('a refused test push says so and can be tried again', (tester) async {
    final g = await _open(tester);
    g.json['POST /api/push/test'] = (_) =>
        apiError(500, 'internal', 'secret raw');
    await tester.tap(find.byKey(const Key('send-test')));
    await tester.pumpAndSettle();
    expect(
      find.text('The test notification could not be sent. Try again.'),
      findsOneWidget,
    );
    expect(find.textContaining('secret raw'), findsNothing);
    expect(find.byType(SnackBar), findsNothing);
    expect(g.sent('POST', '/api/push/test'), hasLength(1));
  });

  appTest('without Android push the targets are listed as before', (
    tester,
  ) async {
    final g = _gateway();
    await pumpApp(tester, gateway: g, location: '/settings/notifications');
    expect(find.text('Pixel 9'), findsOneWidget);
    expect(find.text('Send a test'), findsOneWidget);
    expect(find.byKey(const Key('push-switch')), findsNothing);
    expect(find.text('Needs you'), findsNothing);
  });

  appTest(
    'an unknown notification setting keeps its notice while a delayed or failed check resolves',
    (tester) async {
      Completer<ApiResponse?>? heldRead;
      final g = _gateway(
        patch: (_) => throw const TransportException('response lost'),
      );
      g.json.remove('GET /api/push');
      g.routes.insert(0, (request) {
        if (request.method == 'GET' && request.path == '/api/push') {
          final held = heldRead;
          return held != null
              ? held.future
              : reply(200, {
                  'publicKey': 'KEY',
                  'subscriptions': [_phone()],
                });
        }
        return null;
      });
      await _open(tester, gateway: g);
      await _pick(tester, 'level-done', 'Off');
      expect(find.byKey(const ValueKey('notifications-error')), findsOneWidget);
      final patches = g
          .sent('PATCH', '/api/push/subscriptions/push-phone')
          .length;
      expect(patches, 1);
      final reads = g.sent('GET', '/api/push').length;

      final pending = Completer<ApiResponse?>();
      heldRead = pending;
      await tester.tap(
        find.byKey(const ValueKey('notifications-error-action')),
      );
      await tester.pump();
      expect(g.sent('GET', '/api/push').length, reads + 1);
      expect(find.byKey(const ValueKey('notifications-error')), findsOneWidget);
      expect(
        tester
            .widget<TextButton>(
              find.byKey(const ValueKey('notifications-error-action')),
            )
            .onPressed,
        isNull,
      );
      expect(
        tester
            .widget<PircSelectField<String>>(
              find.byKey(const Key('level-done')),
            )
            .enabled,
        isFalse,
      );
      expect(
        tester
            .widget<GroupedSwitchRow>(find.byKey(const Key('quiet-hours')))
            .onChanged,
        isNull,
      );
      expect(
        tester
            .widget<GroupedSwitchRow>(find.byKey(const Key('push-switch')))
            .onChanged,
        isNull,
      );
      expect(
        tester
            .widget<FilledButton>(find.byKey(const Key('send-test')))
            .onPressed,
        isNull,
      );
      expect(
        tester
            .widget<TextButton>(find.widgetWithText(TextButton, 'Remove'))
            .onPressed,
        isNull,
      );
      await tester.tap(
        find.byKey(const ValueKey('notifications-error-action')),
        warnIfMissed: false,
      );
      await tester.pump();
      expect(g.sent('GET', '/api/push').length, reads + 1);
      expect(
        g.sent('PATCH', '/api/push/subscriptions/push-phone').length,
        patches,
      );

      final failed = pending;
      heldRead = null;
      failed.completeError(const TransportException('still lost'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('notifications-error')), findsOneWidget);
      expect(
        tester
            .widget<TextButton>(
              find.byKey(const ValueKey('notifications-error-action')),
            )
            .onPressed,
        isNotNull,
      );
      expect(
        tester
            .widget<PircSelectField<String>>(
              find.byKey(const Key('level-done')),
            )
            .enabled,
        isFalse,
      );
      expect(
        g.sent('PATCH', '/api/push/subscriptions/push-phone').length,
        patches,
      );

      await tester.tap(
        find.byKey(const ValueKey('notifications-error-action')),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('notifications-error')), findsNothing);
      expect(
        tester
            .widget<PircSelectField<String>>(
              find.byKey(const Key('level-done')),
            )
            .enabled,
        isTrue,
      );
      expect(
        g.sent('PATCH', '/api/push/subscriptions/push-phone').length,
        patches,
      );
      expect(g.sent('GET', '/api/push').length, greaterThan(reads));
    },
  );

  appTest(
    'an unknown test push keeps its warning when a check fails and never claims delivery',
    (tester) async {
      final g = await _open(tester);
      g.json['POST /api/push/test'] = (_) =>
          throw const TransportException('response lost');
      await tester.tap(find.byKey(const Key('send-test')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('notifications-error')), findsOneWidget);
      expect(
        find.text(
          'Not sure the test notification was sent. Check this phone\'s '
          'notifications.',
        ),
        findsOneWidget,
      );
      expect(find.byType(PircToast), findsNothing);
      expect(find.textContaining('Sent to'), findsNothing);
      final posts = g.sent('POST', '/api/push/test').length;
      expect(posts, 1);
      final reads = g.sent('GET', '/api/push').length;

      final originalRead = g.json.remove('GET /api/push')!;
      final pending = Completer<ApiResponse?>();
      g.routes.insert(0, (request) {
        if (request.method == 'GET' && request.path == '/api/push') {
          return pending.future;
        }
        return null;
      });
      await tester.tap(
        find.byKey(const ValueKey('notifications-error-action')),
      );
      await tester.pump();
      expect(g.sent('GET', '/api/push').length, reads + 1);
      expect(find.byKey(const ValueKey('notifications-error')), findsOneWidget);
      pending.completeError(const TransportException('still lost'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('notifications-error')), findsOneWidget);
      expect(
        tester
            .widget<TextButton>(
              find.byKey(const ValueKey('notifications-error-action')),
            )
            .onPressed,
        isNotNull,
      );
      expect(find.byType(PircToast), findsNothing);
      expect(g.sent('POST', '/api/push/test').length, posts);

      g.routes.clear();
      g.routes.insert(
        0,
        (request) => request.method == 'GET' && request.path == '/api/push'
            ? reply(200, originalRead(request))
            : null,
      );
      await tester.tap(
        find.byKey(const ValueKey('notifications-error-action')),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('notifications-error')), findsNothing);
      expect(find.byType(PircToast), findsNothing);
      expect(find.textContaining('Sent to'), findsNothing);
      expect(g.sent('POST', '/api/push/test').length, posts);
    },
  );

  for (final fails in [false, true]) {
    appTest('a test push disposed while pending ignores the '
        '${fails ? 'failure' : 'success'} safely', (tester) async {
      final g = await _open(tester);
      final pending = Completer<ApiResponse?>();
      g.json.remove('POST /api/push/test');
      g.routes.insert(0, (request) {
        if (request.method == 'POST' && request.path == '/api/push/test') {
          return pending.future;
        }
        return null;
      });
      await tester.tap(find.byKey(const Key('send-test')));
      await tester.pump();
      expect(g.sent('POST', '/api/push/test'), hasLength(1));
      await disposeApp(tester);
      if (fails) {
        pending.completeError(const TransportException('response lost'));
      } else {
        pending.complete(reply(200, {'delivered': 1}));
      }
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.byType(PircToast), findsNothing);
      expect(g.sent('POST', '/api/push/test'), hasLength(1));
    });

    appTest('a notification setting disposed while pending ignores the '
        '${fails ? 'failure' : 'success'} safely', (tester) async {
      final pending = Completer<ApiResponse?>();
      final g = await _open(
        tester,
        gateway: _gateway(patch: (_) => throw const TransportException('x')),
      );
      g.json.remove('PATCH /api/push/subscriptions/push-phone');
      g.routes.insert(0, (request) {
        if (request.method == 'PATCH' &&
            request.path == '/api/push/subscriptions/push-phone') {
          return pending.future;
        }
        return null;
      });
      await _pick(tester, 'level-done', 'Off');
      expect(
        g.sent('PATCH', '/api/push/subscriptions/push-phone'),
        hasLength(1),
      );
      await disposeApp(tester);
      if (fails) {
        pending.completeError(const TransportException('response lost'));
      } else {
        pending.complete(
          reply(200, {
            'subscription': {..._phone(), 'revision': 5},
          }),
        );
      }
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(
        g.sent('PATCH', '/api/push/subscriptions/push-phone'),
        hasLength(1),
      );
    });

    appTest('a push switch disposed while pending ignores the '
        '${fails ? 'failure' : 'success'} safely', (tester) async {
      final push = _PendingPush();
      final g = await _open(
        tester,
        gateway: _gateway(targets: const []),
        push: push,
      );
      await tester.tap(find.byKey(const Key('push-switch')));
      await tester.pump();
      expect(push.enables, 1);
      await disposeApp(tester);
      if (fails) {
        push.pending.completeError(const TransportException('response lost'));
      } else {
        push.pending.complete(
          const PushStatus(
            PushState.on,
            distributor: 'io.heckel.ntfy',
            subscriptionId: 'push-phone',
            timeZone: 'Asia/Taipei',
          ),
        );
      }
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(push.enables, 1);
      expect(
        g.sent('GET', '/api/push'),
        hasLength(1),
        reason: 'only the page load',
      );
    });
  }

  appTest('a notification save only buzzes on success or explicit refusal', (
    tester,
  ) async {
    final calls = _recordHaptics(tester);
    var mode = 'unknown';
    final g = _gateway();
    g.json['PATCH /api/push/subscriptions/push-phone'] = (request) {
      switch (mode) {
        case 'unknown':
          throw const TransportException('response lost');
        case 'refusal':
          return apiError(500, 'internal', 'secret raw');
        default:
          return {
            'subscription': {
              ..._phone(),
              'quietHours': {'start': '22:00', 'end': '07:00'},
              'revision': 5,
            },
          };
      }
    };
    await _open(tester, gateway: g);
    await tester.tap(find.byKey(const Key('quiet-hours')));
    await tester.pumpAndSettle();
    expect(calls, isEmpty);
    expect(find.byKey(const ValueKey('notifications-error')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('notifications-error-action')));
    await tester.pumpAndSettle();
    mode = 'refusal';
    await tester.tap(find.byKey(const Key('quiet-hours')));
    await tester.pumpAndSettle();
    expect(calls, hasLength(1));
    mode = 'success';
    await tester.tap(find.byKey(const Key('quiet-hours')));
    await tester.pumpAndSettle();
    expect(calls, hasLength(2));
    expect(find.byKey(const ValueKey('notifications-error')), findsNothing);
  });

  appTest('an unknown push switch outcome does not buzz or enable retry', (
    tester,
  ) async {
    final calls = _recordHaptics(tester);
    final push = _LosingPush();
    await _open(
      tester,
      gateway: _gateway(targets: const []),
      push: push,
    );
    await tester.tap(find.byKey(const Key('push-switch')));
    await tester.pumpAndSettle();
    expect(push.enables, 1);
    expect(calls, isEmpty);
    expect(
      find.text(
        'Not sure the notification setting reached the Gateway. The current '
        'values were read again.',
      ),
      findsOneWidget,
    );
    expect(find.text('Check status'), findsOneWidget);
    expect(find.text('Try again'), findsNothing);
    expect(
      tester
          .widget<GroupedSwitchRow>(find.byKey(const Key('push-switch')))
          .onChanged,
      isNull,
    );
    await tester.tap(find.byKey(const ValueKey('notifications-error-action')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('notifications-error')), findsNothing);
    expect(push.enables, 1);
  });
}

ApiResponse apiError409(Map<String, Object?> details) => reply(409, {
  'error': {
    'code': 'revision_mismatch',
    'message': 'Changed elsewhere',
    'details': details,
  },
});
