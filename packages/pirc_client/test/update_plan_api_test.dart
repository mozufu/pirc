// plans/updates.md step 6a: the update plan routes as the app uses them.
import 'package:pirc_client/pirc_client.dart';
import 'package:test/test.dart';

import 'support/fakes.dart';

final _digest = 'cd' * 32;
const _id = 'upd_0123456789abcdef0123456789abcdef';

Map<String, Object?> _view({
  String state = 'ready',
  String consent = 'bound_grant',
  Object? consentRecord,
  Object? drain,
}) => {
  'plan': {
    'format': 1,
    'id': _id,
    'action': 'update',
    'consent': consent,
    'install': {'kind': 'compose', 'project': 'pirc', 'dir': '/srv/pirc'},
    'fromVersion': '0.11.0',
    'toVersion': '0.12.0',
    'release': {'tag': 'v0.12.0', 'publishedAt': '2026-12-12T08:00:00Z'},
    'changes': [
      {'component': 'gateway', 'from': 'sha256:aa', 'to': 'sha256:bb'},
    ],
    'createdAt': '2026-12-13T08:00:00Z',
  },
  'digest': _digest,
  'state': state,
  'updatedAt': '2026-12-13T08:01:00Z',
  'note': '',
  'waitingUntil': '2026-12-14T08:00:00Z',
  'expiresAt': '2026-12-13T08:21:00Z',
  'consent': consentRecord,
  'drain': drain,
  'summary': 'Update pirc from 0.11.0 to 0.12.0.',
};

void main() {
  group('the update plan', () {
    test('reads a ready plan, its waiting period and summary', () {
      final status = UpdatePlanStatus.fromJson({
        'available': true,
        'updaterVersion': '0.11.0',
        'active': _view(),
        'last': null,
        'draining': false,
      });
      final view = status.active!;
      expect(status.available, isTrue);
      expect(view.plan.id, _id);
      expect(view.plan.toVersion, '0.12.0');
      expect(view.plan.releaseTag, 'v0.12.0');
      expect(view.plan.changes.single.component, 'gateway');
      expect(view.plan.boundGrant, isTrue);
      expect(view.digest, _digest);
      expect(view.cancellable, isTrue);
      expect(view.plan.installKind, 'compose');
      expect(
        UpdatePlanView.fromJson(_view(state: 'preparing')).cancellable,
        isTrue,
        reason: 'a download can be cancelled',
      );
      expect(
        UpdatePlanView.fromJson(_view(state: 'swapping')).cancellable,
        isFalse,
      );
      expect(view.ended, isFalse);
      expect(view.inWaitingPeriod(DateTime.utc(2026, 12, 13, 9)), isTrue);
      expect(view.inWaitingPeriod(DateTime.utc(2026, 12, 14, 9)), isFalse);
      // Published 48 hours before the waiting period ends.
      expect(view.waitHours, 48);
      expect(
        UpdatePlanView.fromJson(_view()..remove('waitingUntil')).waitHours,
        isNull,
      );
      expect(status.last, isNull);
    });

    test('a native plan names the services it restarts', () {
      UpdatePlan native(List<Object?> services) => UpdatePlan.fromJson({
        'id': _id,
        'install': {
          'kind': 'native',
          'mode': 'user',
          'root': '/home/pirc/.local/pirc',
          'platform': 'linux-x86_64',
          'services': services,
        },
      });
      final both = native([
        {'role': 'gateway', 'name': 'pirc-gateway.service'},
        {'role': 'chat', 'name': 'pirc-chat.service'},
      ]);
      expect(both.installKind, 'native');
      expect(both.serviceRoles, ['gateway', 'chat']);
      expect(both.updatesChatNode, isTrue);
      final gatewayOnly = native([
        {'role': 'gateway', 'name': 'pirc-gateway.service'},
      ]);
      expect(gatewayOnly.updatesChatNode, isFalse);
      expect(UpdatePlanView.fromJson(_view()).plan.updatesChatNode, isTrue);
    });

    test('without an updater it says why and whether the fence is up', () {
      final status = UpdatePlanStatus.fromJson({
        'available': false,
        'reason': 'unreachable',
        'draining': true,
      });
      expect(status.available, isFalse);
      expect(status.reason, 'unreachable');
      expect(status.draining, isTrue);
      expect(status.active, isNull);
    });

    test('a plan run by hand is never cancelled or renewed from the app', () {
      final view = UpdatePlanView.fromJson(_view(consent: 'owner_cli'));
      expect(view.cancellable, isFalse);
      expect(
        UpdatePlanView.fromJson(
          _view(state: 'expired', consent: 'owner_cli'),
        ).renewable,
        isFalse,
      );
      expect(
        UpdatePlanView.fromJson(_view(state: 'expired')).renewable,
        isTrue,
      );
      expect(
        UpdatePlanView.fromJson(_view(state: 'aborted')).renewable,
        isFalse,
      );
    });

    test('reads the recorded consent and the drain', () {
      final view = UpdatePlanView.fromJson(
        _view(
          state: 'draining',
          consentRecord: {
            'choice': 'when_idle',
            'deadline': '2026-12-14T08:00:00Z',
            'overrun': {'kind': 'wait', 'extraMinutes': 30},
            'at': '2026-12-13T08:02:00Z',
          },
          drain: {
            'since': '2026-12-13T08:03:00Z',
            'limit': '2026-12-13T08:13:00Z',
            'until': '2026-12-13T08:43:00Z',
          },
        ),
      );
      expect(view.consent?.choice, UpdateChoice.whenIdle);
      expect(view.consent?.overrun, const UpdateOverrun.wait(30));
      expect(view.consent?.deadline, DateTime.utc(2026, 12, 14, 8));
      expect(view.drainLimit, DateTime.utc(2026, 12, 13, 8, 13));
      expect(view.drainUntil, DateTime.utc(2026, 12, 13, 8, 43));
    });

    test('a consent with an unknown overrun is not read as one', () {
      final view = UpdatePlanView.fromJson(
        _view(
          consentRecord: {
            'choice': 'now',
            'deadline': '2026-12-13T08:17:00Z',
            'overrun': {'kind': 'later'},
            'at': '2026-12-13T08:02:00Z',
          },
        ),
      );
      expect(view.consent, isNull);
    });

    test('sends prepare, approval, consent and cancel', () async {
      final transport = FakeTransport(
        onSend: (request) async => switch (request.path) {
          '/api/updates/plan/approval' => reply(201, {
            'id': 'req1',
            'status': 'pending',
            'expiresAt': 2000,
            'serverNow': 1000,
            'deviceName': 'Pixel',
            'capabilities': ['updates:apply'],
            'binding': {
              'kind': 'update_plan',
              'digest': _digest,
              'summary': 'Update pirc from 0.11.0 to 0.12.0.',
            },
            'verificationPath': '/?nativeManagement=req1',
          }),
          '/api/updates/plan' => reply(202, {
            'plan': _view(state: 'preparing'),
          }),
          _ => reply(200, {'plan': _view(state: 'consented')}),
        },
      );
      final api = UpdatePlanApi(ApiClient(transport));
      final prepared = await api.prepare('0.12.0');
      expect(prepared.state, 'preparing');
      final request = await api.approval(
        planId: _id,
        digest: _digest,
        challenge: 'ch',
        replace: true,
      );
      expect(request.binding?.digest, _digest);
      expect(request.verificationPath, '/?nativeManagement=req1');
      await api.consent(
        planId: _id,
        digest: _digest,
        grant: 'pirc_mgmt_x',
        choice: UpdateChoice.whenIdle,
        deadline: DateTime.utc(2026, 12, 14, 8, 0, 0, 500),
        overrun: const UpdateOverrun.toolBoundary(),
      );
      await api.cancel(_id);
      await api.renew(planId: _id, digest: _digest);
      expect(
        [for (final r in transport.requests) r.json],
        [
          {'version': '0.12.0'},
          {
            'planId': _id,
            'digest': _digest,
            'challenge': 'ch',
            'replace': true,
          },
          {
            'planId': _id,
            'digest': _digest,
            'grant': 'pirc_mgmt_x',
            'choice': 'when_idle',
            'deadline': '2026-12-14T08:00:00Z',
            'overrun': {'kind': 'tool_boundary'},
          },
          {'planId': _id},
          {'planId': _id, 'digest': _digest},
        ],
      );
      expect(transport.requests.last.path, '/api/updates/plan/renew');
    });

    test('a Web-only owner consents in the browser, without a grant', () async {
      final transport = FakeTransport(
        onSend: (request) async =>
            reply(200, {'plan': _view(state: 'consented')}),
      );
      final api = UpdatePlanApi(ApiClient(transport));
      final view = await api.browserConsent(
        planId: _id,
        digest: _digest,
        confirmVersion: '0.12.0',
        choice: UpdateChoice.now,
        overrun: const UpdateOverrun.wait(30),
      );
      expect(view.state, 'consented');
      expect(
        transport.requests.single.path,
        '/api/updates/plan/browser-consent',
      );
      expect(transport.requests.single.json, {
        'planId': _id,
        'digest': _digest,
        'confirmVersion': '0.12.0',
        'choice': 'now',
        'overrun': {'kind': 'wait', 'extraMinutes': 30},
      });
    });

    test('Update now takes no deadline', () {
      final api = UpdatePlanApi(ApiClient(FakeTransport()));
      expect(
        () => api.consent(
          planId: _id,
          digest: _digest,
          grant: 'g',
          choice: UpdateChoice.now,
          deadline: DateTime.utc(2026),
          overrun: const UpdateOverrun.cancel(),
        ),
        throwsArgumentError,
      );
    });
  });
}
