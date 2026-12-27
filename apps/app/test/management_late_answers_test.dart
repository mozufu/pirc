// An answer that arrives after the user cancelled, asked for something else or
// unpaired changes nothing.
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/connection.dart';
import 'package:pirc_app/src/settings/management_access.dart';
import 'package:pirc_app/src/updates/update_plan.dart';
import 'package:pirc_client/pirc_client.dart';

import 'support/harness.dart';

const _requests = '/api/native-management/requests';
final _digest = 'ab' * 32;

/// A Gateway that has approved every request, and holds the requests named in
/// [holds] until they are released.
class _HeldGateway extends FakeGateway {
  final holds = <String, Completer<void>>{};
  var _created = 0;

  Completer<void> hold(String method, String path) =>
      holds['$method $path'] = Completer<void>();

  @override
  Future<ApiResponse> answer(ApiRequest request) async {
    final path = request.path;
    if (path == _requests || path == '/api/updates/plan/approval') {
      final id = 'req${++_created}';
      final update = path != _requests;
      json['GET $_requests/$id'] = (_) => _request(id, 'approved');
      json['DELETE $_requests/$id'] = (_) => _request(id, 'revoked');
      json['POST $_requests/$id/claim'] = (_) => {
        'token': 'grant-$id',
        'expiresAt': 900000,
        'serverNow': 0,
        'capabilities': ['providers'],
      };
      json['POST $path'] = (_) => reply(201, {
        ..._request(id, 'pending'),
        if (update)
          'binding': {'kind': 'update_plan', 'digest': _digest, 'summary': 's'},
      });
    }
    final held = holds.remove('${request.method} $path');
    final answered = await super.answer(request);
    await held?.future;
    return answered;
  }

  static Map<String, Object?> _request(String id, String status) => {
    'id': id,
    'status': status,
    'expiresAt': 300000,
    'serverNow': 0,
    'deviceName': 'Pixel',
    'capabilities': ['providers'],
    'verificationPath': '/?nativeManagement=$id',
  };
}

const _tick = Duration(milliseconds: 100);

Future<ProviderContainer> _open(WidgetTester tester, _HeldGateway gateway) =>
    pumpApp(
      tester,
      gateway: gateway,
      overrides: [accessPollIntervalProvider.overrideWithValue(_tick)],
    );

final _plan = UpdatePlanView.fromJson({
  'plan': {
    'format': 1,
    'id': 'upd_1',
    'action': 'update',
    'consent': 'bound_grant',
    'install': {'kind': 'compose', 'project': 'pirc', 'dir': '/srv/pirc'},
    'fromVersion': '0.11.0',
    'toVersion': '0.12.2',
    'release': {'tag': 'v0.12.2', 'publishedAt': '2026-12-19T07:40:00Z'},
    'changes': <Object?>[],
    'createdAt': '2026-12-20T11:58:00Z',
  },
  'digest': _digest,
  'state': 'ready',
  'summary': 's',
});

const _choice = UpdateConsentChoice(
  choice: UpdateChoice.now,
  overrun: UpdateOverrun.cancel(),
);

void main() {
  for (final (step, method, path) in [
    ('reading the request', 'GET', '$_requests/req1'),
    ('claiming the grant', 'POST', '$_requests/req1/claim'),
  ]) {
    appTest('access cancelled while $step is not granted', (tester) async {
      final gateway = _HeldGateway();
      final container = await _open(tester, gateway);
      container.listen(managementAccessProvider, (_, _) {});
      final access = container.read(managementAccessProvider.notifier);
      final held = gateway.hold(method, path);
      await access.request(['providers']);
      await tester.pump(_tick);
      await tester.pump();
      await access.cancel();
      held.complete();
      await tester.pump(_tick);
      await tester.pump();
      expect(container.read(managementGrantProvider), isNull);
      expect(container.read(managementAccessProvider).phase, AccessPhase.none);
      expect(gateway.sent('DELETE', '$_requests/req1'), hasLength(1));
    });

    appTest('an update cancelled while $step does not start', (tester) async {
      final gateway = _HeldGateway();
      final container = await _open(tester, gateway);
      container.listen(updateApprovalProvider, (_, _) {});
      final approval = container.read(updateApprovalProvider.notifier);
      final held = gateway.hold(method, path);
      await approval.approve(_plan, _choice);
      await tester.pump(_tick);
      await tester.pump();
      await approval.cancel();
      held.complete();
      await tester.pump(_tick);
      await tester.pump();
      expect(gateway.sent('POST', '/api/updates/plan/consent'), isEmpty);
      final state = container.read(updateApprovalProvider);
      expect(state.phase, ApprovalPhase.none);
      expect(state.error, isNull);
    });
  }

  appTest('an update already agreed to shows its answer', (tester) async {
    final gateway = _HeldGateway();
    gateway.json['POST /api/updates/plan/consent'] = (_) => {'plan': null};
    final container = await _open(tester, gateway);
    container.listen(updateApprovalProvider, (_, _) {});
    final approval = container.read(updateApprovalProvider.notifier);
    final held = gateway.hold('POST', '/api/updates/plan/consent');
    await approval.approve(_plan, _choice);
    await tester.pump(_tick);
    await tester.pump();
    expect(gateway.sent('POST', '/api/updates/plan/consent'), hasLength(1));
    await approval.cancel();
    held.complete();
    await tester.pump();
    await tester.pump();
    expect(
      container.read(updateApprovalProvider).phase,
      ApprovalPhase.consented,
    );
  });

  appTest('a request withdrawn while it was sent is withdrawn at the Gateway '
      'too, and the next one works', (tester) async {
    final gateway = _HeldGateway();
    final container = await _open(tester, gateway);
    container.listen(managementAccessProvider, (_, _) {});
    final access = container.read(managementAccessProvider.notifier);
    final held = gateway.hold('POST', _requests);
    final first = access.request(['devices:read']);
    await tester.pump();
    final second = access.request(['providers']);
    await second;
    held.complete();
    await first;
    await tester.pump(_tick);
    await tester.pump();
    expect(gateway.sent('DELETE', '$_requests/req1'), hasLength(1));
    expect(container.read(managementGrantProvider), 'grant-req2');
  });

  appTest('unpairing ends a waiting request', (tester) async {
    final gateway = _HeldGateway();
    final container = await _open(tester, gateway);
    container.listen(managementAccessProvider, (_, _) {});
    final access = container.read(managementAccessProvider.notifier);
    final held = gateway.hold('POST', '$_requests/req1/claim');
    await access.request(['providers']);
    await tester.pump(_tick);
    await tester.pump();
    await container.read(connectionProvider.notifier).unpair();
    held.complete();
    await tester.pump(_tick);
    await tester.pump();
    expect(container.read(managementGrantProvider), isNull);
    expect(container.read(managementAccessProvider).phase, AccessPhase.none);
  });
}
