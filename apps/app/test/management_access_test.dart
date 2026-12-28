// A management request whose claim or read is disturbed.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/connection.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/settings/devices_page.dart';
import 'package:pirc_app/src/settings/management_access.dart';
import 'package:pirc_client/pirc_client.dart';

import 'support/harness.dart';

final _now = DateTime(2026, 11, 25, 11);
int _ms(Duration after) => _now.add(after).millisecondsSinceEpoch;
const _tick = Duration(milliseconds: 100);
const _base = '/api/native-management/requests/req1';

/// One management request with the Gateway's transitions: a claim needs
/// `approved` and works once; a cancelled request answers 404.
class _Management {
  _Management() {
    gateway.json['GET /api/devices'] = (_) => {
      'devices': [
        {
          'id': 'd1',
          'name': 'Old phone',
          'createdAt': 1,
          'expiresAt': _ms(const Duration(days: 30)),
        },
      ],
      'pendingRevocations': const <Object?>[],
    };
    gateway.json['POST /api/native-management/requests'] = (request) {
      capabilities = (request.json! as Map)['capabilities'] as List;
      return reply(201, {..._view(), 'verificationPath': '/?m=req1'});
    };
    gateway.routes.add((request) async {
      if (request.path == _base && request.method == 'GET') {
        reads++;
        final fail = readError;
        readError = null;
        if (fail != null) throw fail;
        final answer = reply(200, _view());
        final hold = heldRead;
        if (hold != null) await hold.future;
        return answer;
      }
      if (request.path == _base && request.method == 'DELETE') {
        status = 'revoked';
        return reply(204);
      }
      if (request.path == '$_base/claim') {
        claims++;
        final fail = claimError;
        if (!claimKeepsFailing) claimError = null;
        if (fail != null && !claimReachesGateway) throw fail;
        if (status != 'approved') return apiError(404, 'not_found');
        status = 'claimed';
        if (fail != null) throw fail;
        return reply(200, {
          'token': 'grant',
          'expiresAt': _ms(const Duration(minutes: 15)),
          'serverNow': _ms(Duration.zero),
          'capabilities': capabilities,
        });
      }
      return null;
    });
  }

  final gateway = FakeGateway();
  List capabilities = const [];
  String status = 'pending';
  int reads = 0;
  int claims = 0;
  Object? readError;
  Object? claimError;
  bool claimReachesGateway = false;
  bool claimKeepsFailing = false;
  Completer<void>? heldRead;

  Map<String, Object?> _view() => {
    'id': 'req1',
    'status': status,
    'expiresAt': _ms(const Duration(minutes: 5)),
    'serverNow': _ms(Duration.zero),
    'deviceName': 'Pixel',
    'capabilities': capabilities,
  };
}

Future<(_Management, ProviderContainer)> _ask(
  WidgetTester tester, {
  DateTime Function()? clock,
}) async {
  final m = _Management();
  final container = await pumpApp(
    tester,
    gateway: m.gateway,
    location: '/settings/devices',
    overrides: [
      clockProvider.overrideWithValue(clock ?? () => _now),
      accessPollIntervalProvider.overrideWithValue(_tick),
    ],
  );
  await tester.tap(find.text('Ask for access').first);
  await tester.pumpAndSettle();
  expect(container.read(managementAccessProvider).phase, AccessPhase.waiting);
  return (m, container);
}

Future<void> _ticks(WidgetTester tester, int count) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(_tick);
    await tester.pump();
  }
}

void main() {
  appTest('control: a failed read is tried again on the next tick', (
    tester,
  ) async {
    final (m, container) = await _ask(tester);
    m
      ..status = 'approved'
      ..readError = const TransportException('down');
    await _ticks(tester, 5);
    expect(m.claims, 1);
    expect(container.read(managementAccessProvider).phase, AccessPhase.granted);
    expect(find.text('Old phone'), findsOneWidget);
  });

  appTest('an approved request whose claim never reached the Gateway is '
      'claimed on a later tick', (tester) async {
    final (m, container) = await _ask(tester);
    m
      ..status = 'approved'
      ..claimError = const TransportException('connection refused');
    await _ticks(tester, 20);
    final phase = container.read(managementAccessProvider).phase;
    expect(
      phase,
      AccessPhase.granted,
      reason: 'the approved request is never claimed again',
    );
  });

  appTest('an approved request whose claim reply was lost does not wait '
      'forever', (tester) async {
    final (m, container) = await _ask(tester);
    m
      ..status = 'approved'
      ..claimReachesGateway = true
      ..claimError = const TransportException('reset');
    await _ticks(tester, 20);
    final phase = container.read(managementAccessProvider).phase;
    expect(
      phase,
      isNot(AccessPhase.waiting),
      reason: 'a claimed request still says to approve it',
    );
  });

  appTest('says that it tries again, and stops when the request runs out', (
    tester,
  ) async {
    var now = _now;
    final (m, container) = await _ask(tester, clock: () => now);
    m
      ..status = 'approved'
      ..claimError = const TransportException('refused')
      ..claimKeepsFailing = true;
    await _ticks(tester, 3);
    expect(container.read(managementAccessProvider).retrying, isTrue);
    expect(find.textContaining('is trying again'), findsOneWidget);
    now = _now.add(const Duration(minutes: 6));
    await _ticks(tester, 2);
    expect(container.read(managementAccessProvider).phase, AccessPhase.expired);
    final claims = m.claims;
    await _ticks(tester, 5);
    expect(m.claims, claims);
  });

  appTest('a lost claim reply says so and ends the grant nobody holds', (
    tester,
  ) async {
    final (m, container) = await _ask(tester);
    m
      ..status = 'approved'
      ..claimReachesGateway = true
      ..claimError = const TransportException('reset');
    await _ticks(tester, 5);
    expect(container.read(managementAccessProvider).phase, AccessPhase.lost);
    expect(find.textContaining('did not reach the app'), findsOneWidget);
    expect(m.gateway.sent('DELETE', _base), hasLength(1));
  });

  appTest('a request cancelled while it is read stays cancelled', (
    tester,
  ) async {
    final (m, container) = await _ask(tester);
    m.status = 'approved';
    final hold = m.heldRead = Completer<void>();
    final before = m.reads;
    await tester.pump(_tick);
    expect(m.reads, before + 1, reason: 'one read is under way');
    await tester.tap(find.text('Cancel'));
    await tester.pump();
    expect(container.read(managementAccessProvider).phase, AccessPhase.none);
    hold.complete();
    await _ticks(tester, 3);
    final phase = container.read(managementAccessProvider).phase;
    expect(m.claims, 0, reason: 'a cancelled request was claimed');
    expect(phase, AccessPhase.none);
  });

  for (final (name, failure, words) in <(String, Object, String)>[
    (
      'a sixth request',
      apiError(429, 'too_many_requests'),
      'Too many requests from this device',
    ),
    (
      'no connection',
      const TransportException('down'),
      "can't be reached, so nothing was requested",
    ),
    ('a refusal', apiError(500, 'node_error'), 'The request for access failed'),
  ]) {
    appTest('$name says why no request was made', (tester) async {
      final m = _Management();
      m.gateway.json['POST /api/native-management/requests'] = (_) =>
          failure is ApiResponse ? failure : throw failure;
      await pumpApp(tester, gateway: m.gateway, location: '/settings/devices');
      await tester.tap(find.text('Ask for access'));
      await tester.pumpAndSettle();
      expect(find.textContaining(words), findsOneWidget);
      expect(find.textContaining('ID '), findsOneWidget);
      // It can be asked again.
      expect(find.text('Ask for access'), findsOneWidget);
    });
  }

  appTest('a grant that runs out says so', (tester) async {
    final (m, container) = await _ask(tester);
    m.status = 'approved';
    await _ticks(tester, 3);
    await tester.pump(const Duration(minutes: 16));
    await tester.pumpAndSettle();
    expect(find.textContaining('The access has expired'), findsOneWidget);
    expect(container.read(managementGrantProvider), isNull);
  });

  appTest('a 403 ends the belief in the grant and says so', (tester) async {
    final (m, container) = await _ask(tester);
    m.status = 'approved';
    await _ticks(tester, 3);
    expect(find.text('Old phone'), findsOneWidget);
    // The Gateway was restarted: it knows no grant.
    m.gateway.json['GET /api/devices'] = (_) => apiError(403, 'forbidden');
    container.invalidate(devicesProvider);
    await tester.pumpAndSettle();
    expect(container.read(managementGrantProvider), isNull);
    expect(container.read(managementAccessProvider).phase, AccessPhase.refused);
    expect(find.textContaining('no longer accepts'), findsOneWidget);
    expect(find.textContaining('ID '), findsOneWidget);
    expect(find.text('Old phone'), findsNothing);
  });

  appTest('a late refusal of an older grant leaves the new one', (
    tester,
  ) async {
    final (m, container) = await _ask(tester);
    m.status = 'approved';
    await _ticks(tester, 3);
    container.read(managementGrantProvider.notifier).refused('older', 'r1');
    expect(container.read(managementGrantProvider), 'grant');
    expect(container.read(managementAccessProvider).phase, AccessPhase.granted);
  });
}
