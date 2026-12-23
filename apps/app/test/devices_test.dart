import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/connection.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/settings/management_access.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/harness.dart';

final _now = DateTime(2026, 11, 25, 11);
int _ms(Duration after) => _now.add(after).millisecondsSinceEpoch;

/// A Gateway that serves management requests the test decides.
class _Management {
  _Management() {
    gateway.json['POST /api/native-management/requests'] = (request) {
      created = request.json! as Map;
      return reply(201, {
        ..._request('pending', created!['capabilities'] as List),
        'verificationPath': '/?nativeManagement=req1',
      });
    };
    gateway.json['GET /api/native-management/requests/req1'] = (_) =>
        _request(status, created!['capabilities'] as List);
    gateway.json['POST /api/native-management/requests/req1/claim'] =
        (request) {
          claimedWith = (request.json! as Map)['verifier'] as String;
          return {
            'token': 'pirc_mgmt_secret',
            'expiresAt': _ms(const Duration(minutes: 15)),
            'serverNow': _ms(Duration.zero),
            'capabilities': created!['capabilities'],
          };
        };
    gateway.json['GET /api/devices'] = (_) => {
      'devices': [
        {
          'id': 'd1',
          'name': 'Old phone',
          'createdAt': 1,
          'lastUsedAt': _ms(const Duration(hours: -1)),
          'expiresAt': _ms(const Duration(days: 30)),
        },
      ],
      'pendingRevocations': pending,
    };
    gateway.json['DELETE /api/devices/d1'] = (_) => reply(204);
    gateway.json['POST /api/devices'] = (request) => reply(201, {
      'device': {
        'id': 'd2',
        'name': (request.json! as Map)['name'],
        'expiresAt': _ms(newDeviceLasts),
      },
      'token': 'pirc_dev_new',
    });
  }

  final gateway = FakeGateway();

  /// How long a device paired here works without being renewed.
  Duration newDeviceLasts = const Duration(days: 30);

  /// `pendingRevocations` in the devices list.
  List<Map<String, Object?>> pending = [];
  Map? created;
  String status = 'pending';
  String? claimedWith;

  /// `binding` of a bound grant's request (updates.md step 6b).
  Map<String, Object?>? binding;

  Map<String, Object?> _request(String status, List capabilities) => {
    'id': 'req1',
    'status': status,
    'expiresAt': _ms(const Duration(minutes: 5)),
    'serverNow': _ms(Duration.zero),
    'deviceName': 'Pixel',
    'capabilities': capabilities,
    if (capabilities.contains('devices:pair'))
      'pairing': {'idleDays': 30, 'maxDays': 90},
    if (binding != null) 'binding': binding,
  };
}

late ProviderContainer _container;

Future<_Management> _devices(WidgetTester tester) async {
  final m = _Management();
  _container = await pumpApp(
    tester,
    gateway: m.gateway,
    location: '/settings/devices',
    overrides: [
      clockProvider.overrideWithValue(() => _now),
      accessPollIntervalProvider.overrideWithValue(
        const Duration(milliseconds: 100),
      ),
    ],
  );
  return m;
}

Future<void> _approve(WidgetTester tester, _Management m) async {
  m.status = 'approved';
  await tester.pump(const Duration(milliseconds: 150));
  await tester.pumpAndSettle();
}

void main() {
  test('the challenge is the hex SHA-256 of a 43-character verifier', () {
    final verifier = ManagementAccess.newVerifier();
    expect(verifier, hasLength(43));
    expect(RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(verifier), isTrue);
    expect(
      ManagementAccess.challengeFor('abc'),
      'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
    );
  });

  appTest('the whole grant flow: request, browser address, claim, use', (
    tester,
  ) async {
    final m = await _devices(tester);
    // No grant: the devices list asks for access first.
    expect(find.text('Old phone'), findsNothing);
    await tester.tap(find.text('Ask for access').first);
    await tester.pumpAndSettle();
    expect(m.created!['capabilities'], ['devices:read', 'devices:revoke']);
    final challenge = m.created!['challenge'] as String;
    expect(
      find.text('https://gateway.test/?nativeManagement=req1'),
      findsOneWidget,
    );
    await _approve(tester, m);
    expect(ManagementAccess.challengeFor(m.claimedWith!), challenge);
    expect(find.text('Old phone'), findsOneWidget);
    // The grant rides only on management routes, from memory.
    final list = m.gateway.configs.last;
    expect(list.managementGrant!(), 'pirc_mgmt_secret');
  });

  appTest('a revoked device a node has not answered for is named, with the '
      'node and the time; it goes when the Gateway says so', (tester) async {
    final m = _Management()
      ..pending = [
        {
          'deviceId': 'd0',
          'label': 'Pixel 9',
          'nodeId': 'laptop',
          'since': _ms(const Duration(minutes: -30)),
        },
        {
          'deviceId': 'd5',
          'nodeId': 'nas',
          'since': _ms(const Duration(days: -2)),
        },
      ];
    _container = await pumpApp(
      tester,
      gateway: m.gateway,
      location: '/settings/devices',
      overrides: [
        clockProvider.overrideWithValue(() => _now),
        accessPollIntervalProvider.overrideWithValue(
          const Duration(milliseconds: 100),
        ),
      ],
    );
    await tester.tap(find.text('Ask for access').first);
    await tester.pumpAndSettle();
    await _approve(tester, m);
    expect(
      find.text(
        'Removed device "Pixel 9": node laptop has not ended its terminals '
        'yet (since 10:30)',
      ),
      findsOneWidget,
    );
    // Without the name the Gateway no longer has.
    expect(
      find.textContaining(
        'A removed device: node nas has not ended its terminals yet (since ',
      ),
      findsOneWidget,
    );
    expect(
      find.text(
        'The Gateway keeps asking until the node answers. The device itself '
        'is already refused.',
      ),
      findsNWidgets(2),
    );
    expect(find.text('Old phone'), findsOneWidget);

    // A node answered: the Gateway sends the hint and the list is read again.
    m.pending = [m.pending.last];
    final reads = m.gateway.sent('GET', '/api/devices').length;
    m.gateway.socket('/api/hints')!.push({'type': 'devices_changed'});
    await tester.pumpAndSettle();
    expect(m.gateway.sent('GET', '/api/devices'), hasLength(reads + 1));
    expect(find.textContaining('Pixel 9'), findsNothing);
    expect(find.textContaining('node nas'), findsOneWidget);
    m.pending = [];
    m.gateway.socket('/api/hints')!.push({'type': 'devices_changed'});
    await tester.pumpAndSettle();
    expect(find.textContaining('has not ended its terminals'), findsNothing);
    expect(find.text('Old phone'), findsOneWidget);
  });

  appTest('a revoke needs devices:revoke and asks first', (tester) async {
    final m = await _devices(tester);
    await tester.tap(find.text('Ask for access').first);
    await tester.pumpAndSettle();
    await _approve(tester, m);
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();
    expect(find.text('Remove Old phone?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
    await tester.pumpAndSettle();
    expect(m.gateway.sent('DELETE', '/api/devices/d1'), hasLength(1));
  });

  appTest('pairing a device without devices:pair asks for it; with it, the '
      'link and QR code show once', (tester) async {
    final m = await _devices(tester);
    expect(find.text('Pair a new device'), findsNothing);
    await tester.tap(find.text('Ask for access').last);
    await tester.pumpAndSettle();
    expect(m.created!['capabilities'], ['devices:pair', 'devices:read']);
    await _approve(tester, m);
    await tester.tap(find.text('Pair a new device'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('device-name')), 'Tablet');
    await tester.tap(find.text('Pair'));
    await tester.pumpAndSettle();
    expect(find.text('Tablet is ready'), findsOneWidget);
    final link = tester
        .widget<SelectableText>(find.byKey(const Key('pair-link')))
        .data!;
    final parsed = Uri.parse(link);
    expect(parsed.queryParameters['token'], 'pirc_dev_new');
    expect(parsed.queryParameters['url'], 'https://gateway.test');
  });

  appTest('an unknown device revoke only reads devices and never deletes twice', (
    tester,
  ) async {
    final m = await _devices(tester);
    await tester.tap(find.text('Ask for access').first);
    await tester.pumpAndSettle();
    await _approve(tester, m);
    m.gateway.json['DELETE /api/devices/d1'] = (_) =>
        throw const TransportException('response lost');
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('devices-error')), findsOneWidget);
    expect(
      find.text(
        'Not sure the device was removed. The current devices were read again.',
      ),
      findsOneWidget,
    );
    expect(find.text('Check status'), findsOneWidget);
    expect(find.text('Try again'), findsNothing);
    expect(find.byType(SnackBar), findsNothing);
    final deletes = m.gateway.sent('DELETE', '/api/devices/d1').length;
    expect(deletes, 1);
    final reads = m.gateway.sent('GET', '/api/devices').length;
    await tester.tap(find.byKey(const ValueKey('devices-error-action')));
    await tester.pumpAndSettle();
    expect(m.gateway.sent('GET', '/api/devices').length, greaterThan(reads));
    expect(m.gateway.sent('DELETE', '/api/devices/d1').length, deletes);
    expect(find.byKey(const ValueKey('devices-error')), findsNothing);
  });

  appTest(
    'an unknown device revoke keeps its notice while a delayed or failed check resolves',
    (tester) async {
      final m = await _devices(tester);
      await tester.tap(find.text('Ask for access').first);
      await tester.pumpAndSettle();
      await _approve(tester, m);
      m.gateway.json['DELETE /api/devices/d1'] = (_) =>
          throw const TransportException('response lost');
      final originalRead = m.gateway.json.remove('GET /api/devices')!;
      Completer<ApiResponse?>? heldRead;
      m.gateway.routes.insert(0, (request) {
        if (request.method == 'GET' && request.path == '/api/devices') {
          final held = heldRead;
          return held != null ? held.future : reply(200, originalRead(request));
        }
        return null;
      });
      await tester.tap(find.text('Remove'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('devices-error')), findsOneWidget);
      final deletes = m.gateway.sent('DELETE', '/api/devices/d1').length;
      expect(deletes, 1);
      final reads = m.gateway.sent('GET', '/api/devices').length;

      // A delayed check keeps the warning, disables the check and keeps
      // writes disabled for the unknown removal.
      final pending = Completer<ApiResponse?>();
      heldRead = pending;
      await tester.tap(find.byKey(const ValueKey('devices-error-action')));
      await tester.pump();
      expect(m.gateway.sent('GET', '/api/devices').length, reads + 1);
      expect(find.byKey(const ValueKey('devices-error')), findsOneWidget);
      expect(
        tester
            .widget<TextButton>(
              find.byKey(const ValueKey('devices-error-action')),
            )
            .onPressed,
        isNull,
        reason: 'a check in flight is not started again',
      );
      expect(
        tester
            .widget<TextButton>(find.widgetWithText(TextButton, 'Remove'))
            .onPressed,
        isNull,
      );
      await tester.tap(
        find.byKey(const ValueKey('devices-error-action')),
        warnIfMissed: false,
      );
      await tester.pump();
      expect(m.gateway.sent('GET', '/api/devices').length, reads + 1);
      expect(m.gateway.sent('DELETE', '/api/devices/d1').length, deletes);

      // A failed check keeps the warning and its action.
      final failed = pending;
      heldRead = null;
      failed.completeError(const TransportException('still lost'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('devices-error')), findsOneWidget);
      expect(
        tester
            .widget<TextButton>(
              find.byKey(const ValueKey('devices-error-action')),
            )
            .onPressed,
        isNotNull,
      );
      expect(
        tester
            .widget<TextButton>(find.widgetWithText(TextButton, 'Remove'))
            .onPressed,
        isNull,
      );
      expect(m.gateway.sent('DELETE', '/api/devices/d1').length, deletes);

      // A successful read clears the warning and re-enables the actions.
      await tester.tap(find.byKey(const ValueKey('devices-error-action')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('devices-error')), findsNothing);
      expect(
        tester
            .widget<TextButton>(find.widgetWithText(TextButton, 'Remove'))
            .onPressed,
        isNotNull,
      );
      expect(m.gateway.sent('DELETE', '/api/devices/d1').length, deletes);
      expect(m.gateway.sent('GET', '/api/devices').length, greaterThan(reads));
    },
  );

  for (final fails in [false, true]) {
    appTest('a device revoke disposed while pending ignores the '
        '${fails ? 'failure' : 'success'} safely', (tester) async {
      final m = await _devices(tester);
      await tester.tap(find.text('Ask for access').first);
      await tester.pumpAndSettle();
      await _approve(tester, m);
      final pending = Completer<ApiResponse?>();
      m.gateway.json.remove('DELETE /api/devices/d1');
      m.gateway.routes.insert(0, (request) {
        if (request.method == 'DELETE' && request.path == '/api/devices/d1') {
          return pending.future;
        }
        return null;
      });
      await tester.tap(find.text('Remove'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
      await tester.pump();
      expect(m.gateway.sent('DELETE', '/api/devices/d1'), hasLength(1));
      await disposeApp(tester);
      if (fails) {
        pending.completeError(const TransportException('response lost'));
      } else {
        pending.complete(reply(204));
      }
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(m.gateway.sent('DELETE', '/api/devices/d1'), hasLength(1));
    });

    appTest('a device pairing disposed while pending ignores the '
        '${fails ? 'failure' : 'success'} safely', (tester) async {
      final m = await _devices(tester);
      await tester.tap(find.text('Ask for access').last);
      await tester.pumpAndSettle();
      await _approve(tester, m);
      final pending = Completer<ApiResponse?>();
      m.gateway.json.remove('POST /api/devices');
      m.gateway.routes.insert(0, (request) {
        if (request.method == 'POST' && request.path == '/api/devices') {
          return pending.future;
        }
        return null;
      });
      await tester.tap(find.text('Pair a new device'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('device-name')), 'Tablet');
      await tester.tap(find.text('Pair'));
      await tester.pump();
      expect(m.gateway.sent('POST', '/api/devices'), hasLength(1));
      await disposeApp(tester);
      if (fails) {
        pending.completeError(const TransportException('response lost'));
      } else {
        pending.complete(
          reply(201, {
            'device': {
              'id': 'd2',
              'name': 'Tablet',
              'expiresAt': _ms(const Duration(days: 30)),
            },
            'token': 'pirc_dev_new',
          }),
        );
      }
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(m.gateway.sent('POST', '/api/devices'), hasLength(1));
    });
  }

  appTest('a refused device pairing stays on the page without raw errors', (
    tester,
  ) async {
    final m = await _devices(tester);
    await tester.tap(find.text('Ask for access').last);
    await tester.pumpAndSettle();
    await _approve(tester, m);
    m.gateway.json['POST /api/devices'] = (_) =>
        apiError(400, 'invalid', 'secret raw');
    await tester.tap(find.text('Pair a new device'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('device-name')), 'Tablet');
    await tester.tap(find.text('Pair'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('devices-error')), findsOneWidget);
    expect(
      find.text('The new device could not be paired. Try again.'),
      findsOneWidget,
    );
    expect(find.textContaining('secret raw'), findsNothing);
    expect(find.byType(SnackBar), findsNothing);
    expect(m.gateway.sent('POST', '/api/devices'), hasLength(1));
    expect(find.text('Try again'), findsOneWidget);
  });

  group('the Web build', () {
    Future<_Management> openWeb(WidgetTester tester, {Saved? saved}) async {
      final m = _Management();
      _container = await pumpApp(
        tester,
        gateway: m.gateway,
        web: true,
        saved: saved ?? Saved.unpaired(),
        location: '/settings/devices',
        // As the Web build builds it from the page's address: an empty
        // query and fragment remain.
        webOrigin: Uri.parse(
          'https://gateway.test/',
        ).replace(query: '', fragment: ''),
        overrides: [clockProvider.overrideWithValue(() => _now)],
      );
      return m;
    }

    appTest('the browser is the owner: the devices show with no grant asked '
        'for', (tester) async {
      final m = await openWeb(tester);
      expect(find.text('Ask for access'), findsNothing);
      expect(find.text('Old phone'), findsOneWidget);
      expect(find.text('Remove'), findsOneWidget);
      expect(find.text('Pair a new device'), findsOneWidget);
      final access = _container.read(managementAccessProvider);
      expect(access.browser, isTrue);
      for (final c in ['devices:read', 'devices:pair', 'devices:revoke']) {
        expect(access.covers(c), isTrue, reason: c);
      }
      expect(
        m.gateway.requests.any((r) => r.path.contains('native-management')),
        isFalse,
      );
      expect(m.gateway.configs.last.managementGrant?.call(), isNull);
    });

    appTest('pairing shows the link for the page origin and its QR code '
        'once, and keeps the token nowhere', (tester) async {
      final saved = Saved.unpaired();
      final m = await openWeb(tester, saved: saved);
      await tester.tap(find.text('Pair a new device'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('device-name')), 'Tablet');
      await tester.tap(find.text('Pair'));
      await tester.pumpAndSettle();
      expect(m.gateway.sent('POST', '/api/devices'), hasLength(1));
      expect(find.text('Tablet is ready'), findsOneWidget);
      // The page has a code of its own: the address a phone scans.
      final linkCode = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(QrImageView),
      );
      expect(linkCode, findsOneWidget);
      expect(find.textContaining('shown only once'), findsOneWidget);
      expect(find.textContaining('works until'), findsOneWidget);
      final link = tester
          .widget<SelectableText>(find.byKey(const Key('pair-link')))
          .data!;
      final parsed = Uri.parse(link);
      expect(parsed.scheme, 'pirc');
      expect(parsed.host, 'pair');
      expect(parsed.queryParameters['url'], 'https://gateway.test');
      expect(parsed.queryParameters['token'], 'pirc_dev_new');
      // A screen reader gets the link without a press.
      expect(find.bySemanticsLabel(link), findsOneWidget);

      // Closing the dialog drops the link; the token was never stored.
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('pair-link')), findsNothing);
      expect(linkCode, findsNothing);
      final prefs = await SharedPreferences.getInstance();
      for (final key in prefs.getKeys()) {
        expect(
          '${prefs.get(key)}',
          isNot(contains('pirc_dev_new')),
          reason: key,
        );
      }
      expect(await saved.secrets.read(deviceTokenKey), isNull);
    });

    // The dialog's expiry lies ahead, so it is a date unless it is today.
    for (final (day, lasts, shown) in [
      ('today', const Duration(hours: 6), '17:00'),
      ('on another day', const Duration(days: 30), 'Dec 25 11:00'),
      ('in another year', const Duration(days: 60), 'Jan 24, 2027 11:00'),
    ]) {
      appTest('the new device works until a time $day', (tester) async {
        final m = await openWeb(tester);
        m.newDeviceLasts = lasts;
        await tester.ensureVisible(find.text('Pair a new device'));
        await tester.tap(find.text('Pair a new device'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byKey(const Key('device-name')), 'Tablet');
        await tester.tap(find.text('Pair'));
        await tester.pumpAndSettle();
        expect(
          find.text('The new device works until $shown unless it is renewed.'),
          findsOneWidget,
        );
      });
    }

    appTest('a device is removed from the browser after asking', (
      tester,
    ) async {
      final m = await openWeb(tester);
      await tester.tap(find.text('Remove'));
      await tester.pumpAndSettle();
      expect(find.text('Remove Old phone?'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
      await tester.pumpAndSettle();
      expect(m.gateway.sent('DELETE', '/api/devices/d1'), hasLength(1));
    });
  });

  appTest('the native app still asks for a grant before listing or pairing', (
    tester,
  ) async {
    await _devices(tester);
    expect(find.text('Ask for access'), findsWidgets);
    expect(find.text('Old phone'), findsNothing);
    expect(find.text('Pair a new device'), findsNothing);
    expect(_container.read(managementAccessProvider).browser, isFalse);
  });

  appTest('a denied request says so and grants nothing', (tester) async {
    final m = await _devices(tester);
    await tester.tap(find.text('Ask for access').first);
    await tester.pumpAndSettle();
    m.status = 'denied';
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pumpAndSettle();
    expect(find.text('The request was denied.').evaluate(), isNotEmpty);
    expect(m.claimedWith, isNull);
  });

  appTest('the grant is dropped when it expires', (tester) async {
    final m = await _devices(tester);
    await tester.tap(find.text('Ask for access').first);
    await tester.pumpAndSettle();
    await _approve(tester, m);
    final config = m.gateway.configs.last;
    expect(config.managementGrant!(), isNotNull);
    await tester.pump(const Duration(minutes: 16));
    await tester.pumpAndSettle();
    expect(config.managementGrant!(), isNull);
    expect(find.text('Old phone'), findsNothing);
  });

  group('the approval screen (Web build)', () {
    for (final capabilities in [
      ['providers'],
      ['devices:read', 'devices:revoke'],
      ['devices:pair'],
    ]) {
      appTest('shows ${capabilities.join(' and ')} and approves', (
        tester,
      ) async {
        final m = _Management()..created = {'capabilities': capabilities};
        m.gateway.json['POST /api/native-management/requests/req1/approve'] =
            (_) => m._request('approved', capabilities);
        await pumpApp(
          tester,
          gateway: m.gateway,
          web: true,
          saved: Saved.unpaired(),
          location: '/?nativeManagement=req1',
        );
        expect(find.text('Pixel asks for access'), findsOneWidget);
        const words = {
          'providers': 'Change model providers and their credentials',
          'devices:read': 'See the list of paired devices',
          'devices:revoke': 'Remove paired devices',
          'devices:pair': 'Pair new devices that can use this Gateway',
        };
        for (final c in capabilities) {
          expect(find.text(words[c]!), findsOneWidget);
        }
        expect(
          find.text(
            'Each new device works for 30 days without use and at most 90 days.',
          ),
          capabilities.contains('devices:pair') ? findsOneWidget : findsNothing,
        );
        await tester.tap(find.text('Approve'));
        await tester.pumpAndSettle();
        expect(find.text('Approved. Go back to the app.'), findsOneWidget);
      });
    }

    appTest('deny', (tester) async {
      final m = _Management()
        ..created = {
          'capabilities': ['providers'],
        };
      m.gateway.json['POST /api/native-management/requests/req1/deny'] = (_) =>
          m._request('denied', const ['providers']);
      await pumpApp(
        tester,
        gateway: m.gateway,
        web: true,
        saved: Saved.unpaired(),
        location: '/?nativeManagement=req1',
      );
      await tester.tap(find.text('Deny'));
      await tester.pumpAndSettle();
      expect(find.text('Denied.'), findsOneWidget);
    });

    appTest('does not exist in the native builds', (tester) async {
      final m = _Management()
        ..created = {
          'capabilities': ['providers'],
        };
      await pumpApp(
        tester,
        gateway: m.gateway,
        location: '/?nativeManagement=req1',
      );
      expect(find.text('Pixel asks for access'), findsNothing);
      expect(m.gateway.requests.any((r) => r.path.contains('req1')), isFalse);
    });
  });

  group('the approval screen for a bound grant (Web build)', () {
    final digest = 'ab12cd34ef56' * 5 + 'abcd';
    String char(int code) => String.fromCharCode(code);

    Future<_Management> open(
      WidgetTester tester, {
      required Map<String, Object?>? binding,
      List<String> capabilities = const ['updates:apply'],
    }) async {
      final m = _Management()
        ..created = {'capabilities': capabilities}
        ..binding = binding;
      m.gateway.json['POST /api/native-management/requests/req1/approve'] =
          (_) => m._request('approved', capabilities);
      await pumpApp(
        tester,
        gateway: m.gateway,
        web: true,
        saved: Saved.unpaired(),
        location: '/?nativeManagement=req1',
      );
      return m;
    }

    Map<String, Object?> plan(String summary, {String kind = 'update_plan'}) =>
        {'kind': kind, 'digest': digest, 'summary': summary};

    appTest('shows the kind, the Gateway summary and a fingerprint, and '
        'approves with no client text', (tester) async {
      final m = await open(
        tester,
        binding: plan('Update to 0.12.0\n2 hosts: gateway, node-1'),
      );
      expect(find.text('Apply the update described below'), findsOneWidget);
      expect(find.text('One update plan'), findsOneWidget);
      expect(
        find.text('Update to 0.12.0\n2 hosts: gateway, node-1'),
        findsOneWidget,
      );
      expect(find.text('Fingerprint: ${digest.substring(0, 16)}'), findsOne);
      expect(
        find.text(
          'This approval works once, and only for exactly what is described '
          'here.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Approve'));
      await tester.pumpAndSettle();
      expect(find.text('Approved. Go back to the app.'), findsOneWidget);
      // The browser sends nothing the Gateway could take as the summary.
      final approve = m.gateway.requests.singleWhere(
        (r) => r.path.endsWith('/approve'),
      );
      expect(approve.json, anyOf(isNull, isEmpty));
    });

    appTest('an export selection reads in its own words', (tester) async {
      await open(
        tester,
        binding: plan('Export 3 conversations', kind: 'export_selection'),
        capabilities: const ['exports:create'],
      );
      expect(find.text('Create the export described below'), findsOneWidget);
      expect(find.text('One export selection'), findsOneWidget);
      expect(find.text('Export 3 conversations'), findsOneWidget);
      expect(find.text('Approve'), findsOneWidget);
    });

    appTest('the summary is plain text: no Markdown, HTML or link, and '
        'hidden characters show as escapes', (tester) async {
      final summary =
          '**Update** [now](https://evil.example/x) <b>bold</b> '
          'https://evil.example\n'
          'to ${char(0x202e)}0.12.0${char(0x200b)}${char(0xfeff)}'
          '${char(0x1b)}[31m${String.fromCharCodes([0xdb40, 0xdc41])}';
      await open(tester, binding: plan(summary));
      final shown = tester.widget<Text>(
        find.byKey(const Key('approval-binding-summary')),
      );
      expect(
        shown.data,
        '**Update** [now](https://evil.example/x) <b>bold</b> '
        'https://evil.example\n'
        r'to \u202e0.12.0\u200b\ufeff\u001b[31m\udb40\udc41',
      );
      expect(shown.textSpan, isNull, reason: 'a plain Text, no rich spans');
      // Nothing on the screen can be tapped as a link, and no hidden
      // character reaches a widget.
      for (final widget in tester.widgetList<Text>(find.byType(Text))) {
        final units = (widget.data ?? '').codeUnits;
        for (final hidden in [0x202e, 0x200b, 0xfeff, 0x1b, 0xdb40]) {
          expect(units, isNot(contains(hidden)), reason: '$hidden');
        }
      }
      expect(find.byType(InkWell), findsWidgets); // the buttons only
      expect(find.text('[now](https://evil.example/x)'), findsNothing);
    });

    appTest('a kind this version does not know cannot be approved', (
      tester,
    ) async {
      await open(tester, binding: plan('Do something', kind: 'rotate_keys'));
      expect(
        find.byKey(const Key('approval-binding-unreadable')),
        findsOneWidget,
      );
      expect(find.text('Approve'), findsNothing);
      expect(find.text('Do something'), findsNothing);
    });

    appTest('a bound capability without its binding cannot be approved', (
      tester,
    ) async {
      await open(tester, binding: null);
      expect(
        find.byKey(const Key('approval-binding-unreadable')),
        findsOneWidget,
      );
      expect(find.text('Approve'), findsNothing);
    });

    appTest('a grant without a binding shows none of this', (tester) async {
      await open(tester, binding: null, capabilities: const ['providers']);
      expect(find.byKey(const Key('approval-binding-summary')), findsNothing);
      expect(
        find.byKey(const Key('approval-binding-unreadable')),
        findsNothing,
      );
      expect(find.text('Approve'), findsOneWidget);
    });
  });

  appTest('unpairing drops the grant', (tester) async {
    final m = await _devices(tester);
    await tester.tap(find.text('Ask for access').first);
    await tester.pumpAndSettle();
    await _approve(tester, m);
    expect(_container.read(managementGrantProvider), 'pirc_mgmt_secret');
    await _container.read(connectionProvider.notifier).unpair();
    await tester.pumpAndSettle();
    expect(_container.read(managementGrantProvider), isNull);
    expect(_container.read(managementAccessProvider).phase, AccessPhase.none);
  });
}
