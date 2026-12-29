// plans/updates.md step 6a: the update plan in About and updates, the
// consent sheet with its browser approval bound to the plan's digest, and
// the banner while the Gateway drains.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/settings/management_access.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/harness.dart';
import 'support/updates_fixture.dart';

final _clock = clockProvider.overrideWithValue(() => updatesNow);
final _poll = accessPollIntervalProvider.overrideWithValue(
  const Duration(milliseconds: 100),
);

final _digest = 'ab' * 32;
const _id = 'upd_0123456789abcdef0123456789abcdef';

Map<String, Object?> _capabilities() {
  final capabilities = capabilitiesJson();
  (capabilities['features']! as Map<String, Object?>)['updatePlan'] = {
    'supported': true,
    'enabled': true,
    'version': 1,
  };
  return capabilities;
}

Map<String, Object?> _view(
  String state, {
  String publishedAt = '2026-12-19T07:40:00Z',
  String? waitingUntil = '2026-12-21T07:40:00Z',
  String consent = 'bound_grant',
  String note = '',
}) => {
  'plan': {
    'format': 1,
    'id': _id,
    'action': 'update',
    'consent': consent,
    'install': {'kind': 'compose', 'project': 'pirc', 'dir': '/srv/pirc'},
    'fromVersion': '0.11.0',
    'toVersion': '0.12.2',
    'release': {'tag': 'v0.12.2', 'publishedAt': publishedAt},
    'changes': [
      {'component': 'gateway', 'from': 'sha256:aa', 'to': 'sha256:bb'},
    ],
    'createdAt': '2026-12-20T11:58:00Z',
  },
  'digest': _digest,
  'state': state,
  'updatedAt': '2026-12-20T11:59:00Z',
  'note': note,
  'waitingUntil': waitingUntil,
  'expiresAt': '2026-12-20T12:19:00Z',
  'consent': null,
  'drain': null,
  'summary': 'Update pirc from 0.11.0 to 0.12.2.\nPlan $_id',
};

class _Plan {
  _Plan(this.gateway);
  final FakeGateway gateway;
  Map<String, Object?>? active;
  Map<String, Object?>? last;
  bool draining = false;
  List<Object?> hosts = const [];
  List<String> waitingFor = const [];
  List<String> notBackedUp = const [];
  String requestStatus = 'pending';
  String approvalDigest = 'ab' * 32;

  Map<String, Object?> body(String method, String path) =>
      gateway.sent(method, path).last.json! as Map<String, Object?>;
}

_Plan _gateway({Map<String, Object?>? active}) {
  final gateway = FakeGateway(capabilities: _capabilities());
  final plan = _Plan(gateway)..active = active;
  gateway.json['GET /api/updates'] = (_) => updatesJson(installKind: 'docker');
  gateway.json['GET /api/updates/plan'] = (_) => {
    'available': true,
    'updaterVersion': '0.11.0',
    'active': plan.active,
    'last': plan.last,
    'draining': plan.draining,
    'hosts': plan.hosts,
    'waitingFor': plan.waitingFor,
    'notBackedUp': plan.notBackedUp,
  };
  gateway.json['POST /api/updates/plan'] = (_) {
    plan.active = _view('preparing');
    return reply(202, {'plan': plan.active});
  };
  gateway.json['POST /api/updates/plan/approval'] = (_) => reply(201, {
    'id': 'req1',
    'status': 'pending',
    'expiresAt': 300000,
    'serverNow': 0,
    'deviceName': 'Pixel',
    'capabilities': ['updates:apply'],
    'binding': {
      'kind': 'update_plan',
      'digest': plan.approvalDigest,
      'summary': 'Update pirc from 0.11.0 to 0.12.2.',
    },
    'verificationPath': '/?nativeManagement=req1',
  });
  gateway.json['GET /api/native-management/requests/req1'] = (_) => {
    'id': 'req1',
    'status': plan.requestStatus,
    'expiresAt': 300000,
    'serverNow': 0,
    'deviceName': 'Pixel',
    'capabilities': ['updates:apply'],
  };
  gateway.json['POST /api/native-management/requests/req1/claim'] = (_) => {
    'token': 'pirc_mgmt_bound',
    'expiresAt': 900000,
    'serverNow': 0,
    'capabilities': ['updates:apply'],
  };
  gateway.json['DELETE /api/native-management/requests/req1'] = (_) => {
    'id': 'req1',
    'status': 'cancelled',
  };
  gateway.json['POST /api/updates/plan/consent'] = (_) {
    plan.active = _view('consented');
    return {'plan': plan.active};
  };
  gateway.json['POST /api/updates/plan/browser-consent'] = (_) {
    plan.active = _view('consented');
    return {'plan': plan.active};
  };
  gateway.json['POST /api/updates/plan/cancel'] = (_) {
    plan.last = _view('aborted', note: 'Cancelled by the owner.');
    plan.active = null;
    return {'plan': plan.last};
  };
  return plan;
}

Future<void> _tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

const _menuKey = ValueKey<String>('pirc-select-menu');

List<String> _barrierLabels(WidgetTester tester) => tester
    .widgetList<ModalBarrier>(find.byType(ModalBarrier))
    .map((barrier) => barrier.semanticsLabel)
    .whereType<String>()
    .toList();

Saved _chinese() => Saved(
  prefs: {
    PrefKeys.gatewayUrl: 'https://gateway.test/',
    PrefKeys.language: 'zh-TW',
  },
);

void main() {
  group('the update plan', () {
    appTest('an offer can be prepared, and the sheet shows it preparing', (
      tester,
    ) async {
      final plan = _gateway();
      await pumpApp(
        tester,
        gateway: plan.gateway,
        location: '/settings/about',
        overrides: [_clock],
      );
      expect(find.text('Install an update'), findsOneWidget);
      final prepare = find.byKey(const Key('update-plan-prepare'));
      await tester.ensureVisible(prepare);
      await tester.pumpAndSettle();
      await tester.tap(prepare);
      // The sheet's progress bar never settles.
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(plan.body('POST', '/api/updates/plan'), {'version': '0.12.2'});
      expect(
        find.descendant(
          of: find.byKey(const Key('update-sheet')),
          matching: find.text('Downloading and checking pirc 0.12.2…'),
        ),
        findsOneWidget,
      );
    });

    appTest(
      'an unknown prepare stays on About, checks the plan and never prepares twice',
      (tester) async {
        final plan = _gateway();
        plan.gateway.json['POST /api/updates/plan'] = (_) =>
            throw const TransportException('response lost');
        await pumpApp(
          tester,
          gateway: plan.gateway,
          location: '/settings/about',
          overrides: [_clock],
        );
        final prepare = find.byKey(const Key('update-plan-prepare'));
        await tester.ensureVisible(prepare);
        await tester.pumpAndSettle();
        await tester.tap(prepare);
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('update-plan-error')), findsOneWidget);
        expect(
          find.text(
            'Not sure this reached the Gateway. The update state was read '
            'again.',
          ),
          findsOneWidget,
        );
        expect(find.text('Check status'), findsOneWidget);
        expect(find.byType(SnackBar), findsNothing);
        final posts = plan.gateway.sent('POST', '/api/updates/plan').length;
        expect(posts, 1);
        final reads = plan.gateway.sent('GET', '/api/updates/plan').length;
        await tester.tap(find.byKey(const ValueKey('update-plan-check')));
        await tester.pumpAndSettle();
        expect(
          plan.gateway.sent('GET', '/api/updates/plan').length,
          greaterThan(reads),
        );
        expect(plan.gateway.sent('POST', '/api/updates/plan').length, posts);
        expect(find.byKey(const ValueKey('update-plan-error')), findsNothing);
      },
    );

    appTest(
      'a delayed or failed plan check keeps the unknown prepare and never resends',
      (tester) async {
        final plan = _gateway();
        final originalRead = plan.gateway.json.remove('GET /api/updates/plan')!;
        Completer<ApiResponse?>? heldRead;
        plan.gateway.routes.insert(0, (request) {
          if (request.method == 'GET' && request.path == '/api/updates/plan') {
            final held = heldRead;
            return held != null
                ? held.future
                : reply(200, originalRead(request));
          }
          return null;
        });
        plan.gateway.json['POST /api/updates/plan'] = (_) =>
            throw const TransportException('response lost');
        await pumpApp(
          tester,
          gateway: plan.gateway,
          location: '/settings/about',
          overrides: [_clock],
        );
        final prepare = find.byKey(const Key('update-plan-prepare'));
        await tester.ensureVisible(prepare);
        await tester.pumpAndSettle();
        await tester.tap(prepare);
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('update-plan-error')), findsOneWidget);
        final posts = plan.gateway.sent('POST', '/api/updates/plan').length;
        expect(posts, 1);
        expect(tester.widget<GroupedRow>(prepare).onTap, isNull);

        final pending = Completer<ApiResponse?>();
        heldRead = pending;
        final reads = plan.gateway.sent('GET', '/api/updates/plan').length;
        await tester.tap(find.byKey(const ValueKey('update-plan-check')));
        await tester.pump();
        expect(plan.gateway.sent('GET', '/api/updates/plan').length, reads + 1);
        expect(find.byKey(const ValueKey('update-plan-error')), findsOneWidget);
        expect(tester.widget<GroupedRow>(prepare).onTap, isNull);
        expect(
          tester
              .widget<TextButton>(
                find.byKey(const ValueKey('update-plan-check')),
              )
              .onPressed,
          isNull,
        );

        pending.completeError(const TransportException('still lost'));
        heldRead = null;
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('update-plan-error')), findsOneWidget);
        expect(
          find.text(
            'Not sure this reached the Gateway. The update state was read '
            'again.',
          ),
          findsOneWidget,
        );
        expect(tester.widget<GroupedRow>(prepare).onTap, isNull);
        expect(
          tester
              .widget<TextButton>(
                find.byKey(const ValueKey('update-plan-check')),
              )
              .onPressed,
          isNotNull,
        );
        expect(plan.gateway.sent('POST', '/api/updates/plan').length, posts);

        await tester.tap(find.byKey(const ValueKey('update-plan-check')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('update-plan-error')), findsNothing);
        expect(tester.widget<GroupedRow>(prepare).onTap, isNotNull);
        expect(plan.gateway.sent('POST', '/api/updates/plan').length, posts);
      },
    );

    appTest(
      'an unknown approval checks the plan, retains its warning and never resends',
      (tester) async {
        final plan = _gateway(
          active: _view('ready', waitingUntil: '2026-12-20T07:40:00Z'),
        );
        final originalRead = plan.gateway.json.remove('GET /api/updates/plan')!;
        Completer<ApiResponse?>? heldRead;
        plan.gateway.routes.insert(0, (request) {
          if (request.method == 'GET' && request.path == '/api/updates/plan') {
            final held = heldRead;
            return held != null
                ? held.future
                : reply(200, originalRead(request));
          }
          return null;
        });
        plan.gateway.json['POST /api/updates/plan/approval'] = (_) =>
            throw const TransportException('response lost');
        await pumpApp(
          tester,
          gateway: plan.gateway,
          location: '/settings/about',
          overrides: [_clock, _poll],
        );
        await _tapVisible(tester, find.byKey(const Key('update-plan-review')));
        await _tapVisible(tester, find.byKey(const Key('update-approve')));
        expect(find.byKey(const Key('update-sheet-failed')), findsOneWidget);
        expect(
          tester
              .widget<FilledButton>(find.byKey(const Key('update-approve')))
              .onPressed,
          isNull,
        );
        final posts = plan.gateway
            .sent('POST', '/api/updates/plan/approval')
            .length;
        expect(posts, 1);

        final pending = Completer<ApiResponse?>();
        heldRead = pending;
        final reads = plan.gateway.sent('GET', '/api/updates/plan').length;
        await tester.tap(find.byKey(const ValueKey('update-approval-check')));
        await tester.pump();
        expect(plan.gateway.sent('GET', '/api/updates/plan').length, reads + 1);
        expect(find.byKey(const Key('update-sheet-failed')), findsOneWidget);
        expect(
          tester
              .widget<TextButton>(
                find.byKey(const ValueKey('update-approval-check')),
              )
              .onPressed,
          isNull,
        );
        expect(
          tester
              .widget<FilledButton>(find.byKey(const Key('update-approve')))
              .onPressed,
          isNull,
        );

        pending.completeError(const TransportException('still lost'));
        heldRead = null;
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('update-sheet-failed')), findsOneWidget);
        expect(
          tester
              .widget<FilledButton>(find.byKey(const Key('update-approve')))
              .onPressed,
          isNull,
        );
        expect(
          tester
              .widget<TextButton>(
                find.byKey(const ValueKey('update-approval-check')),
              )
              .onPressed,
          isNotNull,
        );
        expect(
          plan.gateway.sent('POST', '/api/updates/plan/approval').length,
          posts,
        );

        await tester.tap(find.byKey(const ValueKey('update-approval-check')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('update-sheet-failed')), findsNothing);
        expect(
          tester
              .widget<FilledButton>(find.byKey(const Key('update-approve')))
              .onPressed,
          isNotNull,
        );
        expect(
          plan.gateway.sent('POST', '/api/updates/plan/approval').length,
          posts,
        );
      },
    );

    appTest('an approval already in flight is not sent again', (tester) async {
      final plan = _gateway(
        active: _view('ready', waitingUntil: '2026-12-20T07:40:00Z'),
      );
      plan.gateway.json.remove('POST /api/updates/plan/approval');
      final pending = Completer<ApiResponse?>();
      plan.gateway.routes.insert(0, (request) {
        if (request.method == 'POST' &&
            request.path == '/api/updates/plan/approval') {
          return pending.future;
        }
        return null;
      });
      await pumpApp(
        tester,
        gateway: plan.gateway,
        location: '/settings/about',
        overrides: [_clock, _poll],
      );
      await _tapVisible(tester, find.byKey(const Key('update-plan-review')));
      final approve = find.byKey(const Key('update-approve'));
      await tester.ensureVisible(approve);
      await tester.pumpAndSettle();
      await tester.tap(approve);
      await tester.pump();
      expect(
        plan.gateway.sent('POST', '/api/updates/plan/approval'),
        hasLength(1),
      );
      await tester.tap(
        find.byKey(const Key('update-approve')),
        warnIfMissed: false,
      );
      await tester.pump();
      expect(
        plan.gateway.sent('POST', '/api/updates/plan/approval'),
        hasLength(1),
      );
      pending.completeError(const TransportException('response lost'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('update-sheet-failed')), findsOneWidget);
      expect(
        plan.gateway.sent('POST', '/api/updates/plan/approval'),
        hasLength(1),
      );
    });

    appTest('without an updater answering, it says updates are manual', (
      tester,
    ) async {
      final plan = _gateway();
      plan.gateway.json['GET /api/updates/plan'] = (_) => {
        'available': false,
        'reason': 'unreachable',
        'draining': false,
      };
      await pumpApp(
        tester,
        gateway: plan.gateway,
        location: '/settings/about',
        overrides: [_clock],
      );
      expect(find.byKey(const Key('update-plan-unavailable')), findsOneWidget);
      expect(find.byKey(const Key('update-plan-prepare')), findsNothing);
    });

    appTest('each host is named with its state, held ones after the end too', (
      tester,
    ) async {
      final plan = _gateway(active: _view('draining'))
        ..waitingFor = ['gpu']
        ..notBackedUp = ['pirc-node.service']
        ..hosts = [
          {'node': 'desk', 'state': 'updated'},
          {'node': 'gpu', 'state': 'away', 'held': true},
        ];
      await pumpApp(
        tester,
        gateway: plan.gateway,
        location: '/settings/about',
        overrides: [_clock],
      );
      expect(find.text('desk: updated.'), findsOneWidget);
      expect(find.textContaining('gpu: not connected'), findsOneWidget);
      expect(find.byKey(const Key('update-plan-waiting-for')), findsOneWidget);
      expect(find.textContaining('pirc-node.service'), findsOneWidget);
    });

    appTest('after a rollback only the hosts still held are listed', (
      tester,
    ) async {
      final plan = _gateway()
        ..last = _view('rolled_back')
        ..hosts = [
          {'node': 'desk', 'state': 'rolled_back'},
          {'node': 'gpu', 'state': 'restoring', 'held': true},
        ];
      await pumpApp(
        tester,
        gateway: plan.gateway,
        location: '/settings/about',
        overrides: [_clock],
      );
      expect(find.textContaining('gpu: restoring'), findsOneWidget);
      expect(find.byKey(const Key('update-plan-host-desk')), findsNothing);
    });

    appTest('a Gateway without an updater shows no update section', (
      tester,
    ) async {
      final plan = _gateway();
      plan.gateway.capabilities = capabilitiesJson();
      await pumpApp(
        tester,
        gateway: plan.gateway,
        location: '/settings/about',
        overrides: [_clock],
      );
      expect(find.byKey(const Key('update-plan')), findsNothing);
      expect(plan.gateway.sent('GET', '/api/updates/plan'), isEmpty);
    });

    appTest('inside the waiting period: Update now only, confirmed twice, '
        'approved in a browser, then consented with the bound grant', (
      tester,
    ) async {
      final plan = _gateway(active: _view('ready'));
      await pumpApp(
        tester,
        gateway: plan.gateway,
        location: '/settings/about',
        overrides: [_clock, _poll],
      );
      await _tapVisible(tester, find.byKey(const Key('update-plan-review')));
      expect(find.text('Update to 0.12.2'), findsOneWidget);
      expect(
        find.textContaining('Update pirc from 0.11.0 to 0.12.2.'),
        findsOneWidget,
      );
      expect(
        find.textContaining('published 28 hours ago'),
        findsOneWidget,
        reason: 'the waiting period is stated',
      );
      expect(find.text('Fixes the agent sandbox.'), findsWidgets);
      expect(
        find.text(
          'Updates the Gateway and the chat node. Not updated by this plan: '
          'old. Update them yourself.',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('Estimated downtime'), findsOneWidget);
      final idle = tester.widget<RadioListTile<UpdateChoice>>(
        find.byKey(const Key('update-choice-idle')),
      );
      expect(idle.enabled, isFalse);
      await _tapVisible(tester, find.byKey(const Key('update-approve')));
      expect(find.byKey(const Key('update-confirm')), findsOneWidget);
      await tester.tap(find.byKey(const Key('update-confirm-yes')));
      await tester.pumpAndSettle();
      expect(plan.body('POST', '/api/updates/plan/approval'), {
        'planId': _id,
        'digest': _digest,
        'challenge': isA<String>(),
        'replace': true,
      });
      expect(
        find.text('https://gateway.test/?nativeManagement=req1'),
        findsOneWidget,
      );
      expect(plan.gateway.sent('POST', '/api/updates/plan/consent'), isEmpty);
      plan.requestStatus = 'approved';
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pumpAndSettle();
      expect(plan.body('POST', '/api/native-management/requests/req1/claim'), {
        'verifier': isA<String>(),
        'digest': _digest,
      });
      expect(plan.body('POST', '/api/updates/plan/consent'), {
        'planId': _id,
        'digest': _digest,
        'grant': 'pirc_mgmt_bound',
        'choice': 'now',
        'overrun': {'kind': 'cancel'},
      });
      expect(
        find.text('The update is approved and starts soon.'),
        findsWidgets,
      );
    });

    // The release's own waiting period: 24 hours when it fixes a security
    // advisory (P28), as the updater's plan carries it.
    for (final (language, sheet, confirm) in [
      (
        'en',
        'This release was published 1 hour ago. Its waiting period is 24 '
            'hours, so that a mistaken release can be withdrawn.',
        'This release was published 1 hour ago. Its waiting period is 24 '
            'hours, so that a mistaken release can be withdrawn. Update now '
            'anyway?',
      ),
      (
        'zh-TW',
        '這個發行版 1 小時前發布。它的等待期是 24 小時，讓有問題的發行版來得及撤回。',
        '這個發行版 1 小時前發布。它的等待期是 24 小時，讓有問題的發行版來得及撤回。仍要立即更新嗎？',
      ),
    ]) {
      for (final web in [false, true]) {
        appTest('the sheet and its confirmation state the hours this release '
            'waits ($language, ${web ? 'Web' : 'device'})', (tester) async {
          final plan = _gateway(
            active: _view(
              'ready',
              publishedAt: '2026-12-20T11:00:00Z',
              waitingUntil: '2026-12-21T11:00:00Z',
            ),
          );
          await pumpApp(
            tester,
            gateway: plan.gateway,
            saved: language == 'en' ? null : _chinese(),
            location: '/settings/about',
            overrides: [_clock],
            web: web,
          );
          await _tapVisible(
            tester,
            find.byKey(const Key('update-plan-review')),
          );
          expect(find.text(sheet), findsOneWidget);
          await _tapVisible(
            tester,
            find.byKey(Key(web ? 'update-approve-here' : 'update-approve')),
          );
          expect(find.byKey(const Key('update-confirm')), findsOneWidget);
          expect(find.text(confirm), findsOneWidget);
        });
      }
    }

    // A plan view without the end of the waiting period: the offer's hours,
    // and the normal 48 when there is no offer either.
    for (final (offers, hours) in [(true, 24), (false, 48)]) {
      appTest('a plan without its waiting period states $hours hours', (
        tester,
      ) async {
        final plan = _gateway(active: _view('ready', waitingUntil: null));
        plan.gateway.json['GET /api/updates'] = (_) =>
            updatesJson(installKind: 'docker', offers: offers);
        await pumpApp(
          tester,
          gateway: plan.gateway,
          location: '/settings/about',
          overrides: [_clock],
        );
        await _tapVisible(tester, find.byKey(const Key('update-plan-review')));
        expect(
          find.textContaining('Its waiting period is $hours hours'),
          findsOneWidget,
        );
      });
    }

    appTest('the sheet labels the security fixes among what the release fixes', (
      tester,
    ) async {
      final plan = _gateway(active: _view('ready'));
      plan.gateway.json['GET /api/updates'] = (_) => updatesJson(
        installKind: 'docker',
        advisories: [
          advisoryJson('PIRC-1'),
          advisoryJson('PIRC-2', kind: 'bug')
            ..['title'] = {'en': 'A schedule can run twice'},
        ],
      );
      await pumpApp(
        tester,
        gateway: plan.gateway,
        location: '/settings/about',
        overrides: [_clock],
      );
      await _tapVisible(tester, find.byKey(const Key('update-plan-review')));
      final fixes = find.byKey(const Key('update-sheet-fixes'));
      expect(
        find.descendant(
          of: fixes,
          matching: find.widgetWithText(LogTag, 'Security'),
        ),
        findsOneWidget,
      );
      expect(
        tester.widget<Text>(fixes).textSpan!.toPlainText(),
        'Fixes:\nThe agent sandbox can be left \uFFFC\nA schedule can run twice',
      );
    });

    appTest('backing out of the waiting confirmation keeps the update sheet '
        'open and writes nothing', (tester) async {
      final plan = _gateway(active: _view('ready'));
      await pumpApp(
        tester,
        gateway: plan.gateway,
        location: '/settings/about',
        overrides: [_clock, _poll],
      );
      await _tapVisible(tester, find.byKey(const Key('update-plan-review')));
      await _tapVisible(tester, find.byKey(const Key('update-approve')));
      expect(find.byKey(const Key('update-confirm')), findsOneWidget);
      expect(find.byKey(const Key('update-sheet')), findsOneWidget);

      // Back closes only the confirmation, leaving the plan sheet open.
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('update-confirm')), findsNothing);
      expect(find.byKey(const Key('update-sheet')), findsOneWidget);
      expect(plan.gateway.sent('POST', '/api/updates/plan/approval'), isEmpty);
      expect(plan.gateway.sent('POST', '/api/updates/plan/consent'), isEmpty);

      // Cancel on the confirmation does the same.
      await _tapVisible(tester, find.byKey(const Key('update-approve')));
      expect(find.byKey(const Key('update-confirm')), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('update-confirm')), findsNothing);
      expect(find.byKey(const Key('update-sheet')), findsOneWidget);
      expect(plan.gateway.sent('POST', '/api/updates/plan/approval'), isEmpty);

      // Confirming sends the approval exactly once.
      await _tapVisible(tester, find.byKey(const Key('update-approve')));
      await tester.tap(find.byKey(const Key('update-confirm-yes')));
      await tester.pumpAndSettle();
      expect(
        plan.gateway.sent('POST', '/api/updates/plan/approval'),
        hasLength(1),
      );
    });

    appTest('after the waiting period: Update when idle with a deadline and '
        'a longer wait', (tester) async {
      final plan = _gateway(
        active: _view('ready', waitingUntil: '2026-12-20T07:40:00Z'),
      );
      await pumpApp(
        tester,
        gateway: plan.gateway,
        location: '/settings/about',
        overrides: [_clock, _poll],
      );
      await _tapVisible(tester, find.byKey(const Key('update-plan-review')));
      expect(find.byKey(const Key('update-sheet-waiting')), findsNothing);
      await _tapVisible(tester, find.byKey(const Key('update-choice-idle')));
      await _tapVisible(tester, find.byKey(const Key('update-overrun-wait')));
      await _tapVisible(tester, find.byKey(const Key('update-approve')));
      expect(find.byKey(const Key('update-confirm')), findsNothing);
      plan.requestStatus = 'approved';
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pumpAndSettle();
      expect(plan.body('POST', '/api/updates/plan/consent'), {
        'planId': _id,
        'digest': _digest,
        'grant': 'pirc_mgmt_bound',
        'choice': 'when_idle',
        'deadline': '2026-12-21T12:00:00Z',
        'overrun': {'kind': 'wait', 'extraMinutes': 30},
      });
    });

    appTest('a request bound to another digest is never approved', (
      tester,
    ) async {
      final plan = _gateway(
        active: _view('ready', waitingUntil: '2026-12-20T07:40:00Z'),
      )..approvalDigest = 'ef' * 32;
      await pumpApp(
        tester,
        gateway: plan.gateway,
        location: '/settings/about',
        overrides: [_clock, _poll],
      );
      await _tapVisible(tester, find.byKey(const Key('update-plan-review')));
      await _tapVisible(tester, find.byKey(const Key('update-approve')));
      expect(find.text('The plan changed. Review it again.'), findsOneWidget);
      expect(
        plan.gateway.sent('DELETE', '/api/native-management/requests/req1'),
        hasLength(1),
      );
      plan.requestStatus = 'approved';
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(
        plan.gateway.sent('POST', '/api/native-management/requests/req1/claim'),
        isEmpty,
      );
      expect(plan.gateway.sent('POST', '/api/updates/plan/consent'), isEmpty);
    });

    appTest('Not now cancels the plan', (tester) async {
      final plan = _gateway(active: _view('ready'));
      await pumpApp(
        tester,
        gateway: plan.gateway,
        location: '/settings/about',
        overrides: [_clock],
      );
      await _tapVisible(tester, find.byKey(const Key('update-plan-review')));
      await _tapVisible(tester, find.byKey(const Key('update-not-now')));
      expect(plan.body('POST', '/api/updates/plan/cancel'), {'planId': _id});
      expect(find.byKey(const Key('update-sheet')), findsNothing);
      expect(
        find.textContaining('The update to 0.12.2 was cancelled'),
        findsOneWidget,
      );
    });

    appTest('an expired plan is approved again without preparing it', (
      tester,
    ) async {
      final plan = _gateway()..last = _view('expired');
      plan.gateway.json['POST /api/updates/plan/renew'] = (_) {
        plan.active = _view('ready');
        plan.last = null;
        return {'plan': plan.active};
      };
      await pumpApp(
        tester,
        gateway: plan.gateway,
        location: '/settings/about',
        overrides: [_clock],
      );
      expect(find.textContaining('expired before it started'), findsOneWidget);
      await _tapVisible(tester, find.byKey(const Key('update-plan-renew')));
      expect(plan.body('POST', '/api/updates/plan/renew'), {
        'planId': _id,
        'digest': _digest,
      });
      expect(plan.gateway.sent('POST', '/api/updates/plan'), isEmpty);
      expect(find.byKey(const Key('update-approve')), findsOneWidget);
    });

    appTest('a plan run by hand is shown but never approved or cancelled', (
      tester,
    ) async {
      final plan = _gateway(active: _view('swapping', consent: 'owner_cli'));
      await pumpApp(
        tester,
        gateway: plan.gateway,
        location: '/settings/about',
        overrides: [_clock],
        settle: false,
      );
      await tester.pump();
      await tester.pump();
      expect(find.textContaining('Updating to 0.12.2.'), findsOneWidget);
      expect(find.byKey(const Key('update-plan-review')), findsNothing);
      expect(find.byKey(const Key('update-plan-cancel')), findsNothing);
    });

    appTest('the Web app approves in the browser after two confirmations', (
      tester,
    ) async {
      final plan = _gateway(active: _view('ready'));
      await pumpApp(
        tester,
        gateway: plan.gateway,
        location: '/settings/about',
        overrides: [_clock],
        web: true,
      );
      await _tapVisible(tester, find.byKey(const Key('update-plan-review')));
      expect(find.byKey(const Key('update-sheet-web')), findsOneWidget);
      // No grant on the Web: the browser is the approval.
      expect(find.byKey(const Key('update-approve')), findsNothing);
      await _tapVisible(tester, find.byKey(const Key('update-approve-here')));
      // Inside the waiting period, then the version.
      expect(find.byKey(const Key('update-confirm')), findsOneWidget);
      await tester.tap(find.byKey(const Key('update-confirm-yes')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('update-confirm-web')), findsOneWidget);
      expect(find.text('Update pirc to 0.12.2?'), findsOneWidget);
      await tester.tap(find.byKey(const Key('update-confirm-web-yes')));
      await tester.pumpAndSettle();
      expect(plan.body('POST', '/api/updates/plan/browser-consent'), {
        'planId': _id,
        'digest': _digest,
        'confirmVersion': '0.12.2',
        'choice': 'now',
        'overrun': {'kind': 'cancel'},
      });
      expect(plan.gateway.sent('POST', '/api/updates/plan/approval'), isEmpty);
      expect(find.byKey(const Key('update-sheet')), findsNothing);
    });

    appTest('the Chat tab shows a banner while the Gateway drains', (
      tester,
    ) async {
      final plan = _gateway(active: _view('draining'))..draining = true;
      await pumpApp(
        tester,
        gateway: plan.gateway,
        overrides: [_clock],
        settle: false,
      );
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const Key('update-draining-banner')), findsOneWidget);
    });

    appTest(
      'deadline and extra selects cancel without writing and approve once',
      (tester) async {
        final plan = _gateway(
          active: _view('ready', waitingUntil: '2026-12-20T07:40:00Z'),
        );
        await pumpApp(
          tester,
          gateway: plan.gateway,
          location: '/settings/about',
          overrides: [_clock, _poll],
        );
        await _tapVisible(tester, find.byKey(const Key('update-plan-review')));
        await _tapVisible(tester, find.byKey(const Key('update-choice-idle')));
        expect(find.byType(DropdownButtonFormField<int>), findsNothing);

        final deadline = find.byKey(const Key('update-deadline'));
        expect(deadline, findsOneWidget);
        expect(find.text('Give up after'), findsOneWidget);
        expect(
          find.descendant(of: deadline, matching: find.text('24 hours')),
          findsOneWidget,
        );
        Future<void> openDeadline() async {
          await tester.ensureVisible(deadline);
          await tester.pumpAndSettle();
          await tester.tap(deadline);
          await tester.pumpAndSettle();
          expect(find.byKey(_menuKey), findsOneWidget);
          expect(find.byType(PircOptionRow), findsNWidgets(4));
        }

        await openDeadline();
        await tester.tapAt(const Offset(10, 10));
        await tester.pumpAndSettle();
        expect(find.byKey(_menuKey), findsNothing);
        expect(find.byKey(const Key('update-sheet')), findsOneWidget);
        expect(
          find.descendant(of: deadline, matching: find.text('24 hours')),
          findsOneWidget,
        );

        await openDeadline();
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.byKey(_menuKey), findsNothing);
        expect(
          find.descendant(of: deadline, matching: find.text('24 hours')),
          findsOneWidget,
        );

        await openDeadline();
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.byKey(_menuKey), findsNothing);
        expect(find.byKey(const Key('update-sheet')), findsOneWidget);
        expect(
          find.descendant(of: deadline, matching: find.text('24 hours')),
          findsOneWidget,
        );
        expect(
          plan.gateway.sent('POST', '/api/updates/plan/approval'),
          isEmpty,
        );
        expect(plan.gateway.sent('POST', '/api/updates/plan/consent'), isEmpty);

        await openDeadline();
        await tester.tap(
          find.descendant(
            of: find.byKey(_menuKey),
            matching: find.text('72 hours'),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(_menuKey), findsNothing);
        expect(
          find.descendant(of: deadline, matching: find.text('72 hours')),
          findsOneWidget,
        );

        await _tapVisible(tester, find.byKey(const Key('update-overrun-wait')));
        final extra = find.byKey(const Key('update-extra'));
        expect(extra, findsOneWidget);
        expect(find.text('Wait at most'), findsOneWidget);
        expect(
          find.descendant(of: extra, matching: find.text('30 minutes')),
          findsOneWidget,
        );

        await tester.ensureVisible(extra);
        await tester.pumpAndSettle();
        await tester.tap(extra);
        await tester.pumpAndSettle();
        expect(find.byKey(_menuKey), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.byKey(_menuKey), findsNothing);
        expect(
          find.descendant(of: extra, matching: find.text('30 minutes')),
          findsOneWidget,
        );

        await tester.tap(extra);
        await tester.pumpAndSettle();
        await tester.tap(
          find.descendant(
            of: find.byKey(_menuKey),
            matching: find.text('60 minutes'),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(_menuKey), findsNothing);
        expect(
          find.descendant(of: extra, matching: find.text('60 minutes')),
          findsOneWidget,
        );

        await _tapVisible(tester, find.byKey(const Key('update-approve')));
        expect(find.byKey(const Key('update-confirm')), findsNothing);
        plan.requestStatus = 'approved';
        await tester.pump(const Duration(milliseconds: 150));
        await tester.pumpAndSettle();
        expect(
          plan.gateway.sent('POST', '/api/updates/plan/approval'),
          hasLength(1),
        );
        expect(
          plan.gateway.sent('POST', '/api/updates/plan/consent'),
          hasLength(1),
        );
        expect(plan.body('POST', '/api/updates/plan/consent'), {
          'planId': _id,
          'digest': _digest,
          'grant': 'pirc_mgmt_bound',
          'choice': 'when_idle',
          'deadline': '2026-12-23T12:00:00Z',
          'overrun': {'kind': 'wait', 'extraMinutes': 60},
        });
      },
    );

    appTest(
      'update selects and radios are localized and wrap on a narrow window',
      (tester) async {
        final plan = _gateway(
          active: _view('ready', waitingUntil: '2026-12-20T07:40:00Z'),
        );
        await pumpApp(
          tester,
          gateway: plan.gateway,
          width: 375,
          height: 812,
          location: '/settings/about',
          saved: _chinese(),
          overrides: [_clock, _poll],
        );
        await tester.scrollUntilVisible(
          find.byKey(const Key('update-plan-review')),
          200,
        );
        await _tapVisible(tester, find.byKey(const Key('update-plan-review')));
        expect(find.text('更新到 0.12.2'), findsOneWidget);
        final nowTile = find.byKey(const Key('update-choice-now'));
        expect(nowTile, findsOneWidget);
        final context = tester.element(nowTile);
        final theme = Theme.of(context);
        final colors = PircTheme.colors(Brightness.light);
        expect(
          theme.radioTheme.fillColor!.resolve({WidgetState.selected}),
          colors['accent.default'],
        );
        expect(theme.radioTheme.fillColor!.resolve({}), colors['text.muted']);
        expect(
          theme.radioTheme.fillColor!.resolve({WidgetState.disabled}),
          colors['text.faint'],
        );
        expect(tester.getRect(nowTile).right, lessThanOrEqualTo(375));
        expect(find.text('Give up after'), findsNothing);
        expect(find.text('Wait at most'), findsNothing);

        await _tapVisible(tester, find.byKey(const Key('update-choice-idle')));
        final deadline = find.byKey(const Key('update-deadline'));
        await tester.ensureVisible(deadline);
        await tester.pumpAndSettle();
        final deadlineField = tester.widget<PircSelectFormField<int>>(deadline);
        expect(deadlineField.hint, '最多等待');
        expect(deadlineField.title, '最多等待');
        expect(deadlineField.closeLabel, '關閉');
        expect(deadlineField.barrierLabel, '關閉');
        expect(find.text('最多等待'), findsOneWidget);
        expect(
          find.descendant(of: deadline, matching: find.text('24 小時')),
          findsOneWidget,
        );
        await tester.tap(deadline);
        await tester.pumpAndSettle();
        expect(find.byKey(_menuKey), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(_menuKey),
            matching: find.text('72 小時'),
          ),
          findsOneWidget,
        );
        var barriers = _barrierLabels(tester);
        expect(barriers, contains('關閉'));
        expect(barriers, isNot(contains('Dismiss')));
        expect(find.text('Dismiss'), findsNothing);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.byKey(_menuKey), findsNothing);
        expect(
          find.descendant(of: deadline, matching: find.text('24 小時')),
          findsOneWidget,
        );

        await _tapVisible(tester, find.byKey(const Key('update-overrun-wait')));
        final extra = find.byKey(const Key('update-extra'));
        await tester.ensureVisible(extra);
        await tester.pumpAndSettle();
        final extraField = tester.widget<PircSelectFormField<int>>(extra);
        expect(extraField.hint, '最多再等');
        expect(extraField.title, '最多再等');
        expect(extraField.closeLabel, '關閉');
        expect(extraField.barrierLabel, '關閉');
        expect(find.text('最多再等'), findsOneWidget);
        expect(
          find.descendant(of: extra, matching: find.text('30 分鐘')),
          findsOneWidget,
        );
        await tester.tap(extra);
        await tester.pumpAndSettle();
        expect(find.byKey(_menuKey), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(_menuKey),
            matching: find.text('60 分鐘'),
          ),
          findsOneWidget,
        );
        barriers = _barrierLabels(tester);
        expect(barriers, contains('關閉'));
        expect(barriers, isNot(contains('Dismiss')));
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.byKey(_menuKey), findsNothing);
        expect(find.byKey(const Key('update-sheet')), findsOneWidget);
        expect(
          find.descendant(of: extra, matching: find.text('30 分鐘')),
          findsOneWidget,
        );
        expect(
          plan.gateway.sent('POST', '/api/updates/plan/approval'),
          isEmpty,
        );
        expect(plan.gateway.sent('POST', '/api/updates/plan/consent'), isEmpty);
        expect(tester.takeException(), isNull);
      },
    );

    appTest(
      'leaving the update sheet while browser consent is pending ignores the failure',
      (tester) async {
        final plan = _gateway(
          active: _view('ready', waitingUntil: '2026-12-20T07:40:00Z'),
        );
        plan.gateway.json.remove('POST /api/updates/plan/browser-consent');
        final pending = Completer<ApiResponse?>();
        plan.gateway.routes.insert(0, (request) {
          if (request.method == 'POST' &&
              request.path == '/api/updates/plan/browser-consent') {
            return pending.future;
          }
          return null;
        });
        await pumpApp(
          tester,
          gateway: plan.gateway,
          location: '/settings/about',
          overrides: [_clock],
          web: true,
        );
        await _tapVisible(tester, find.byKey(const Key('update-plan-review')));
        await _tapVisible(tester, find.byKey(const Key('update-approve-here')));
        expect(find.byKey(const Key('update-confirm-web')), findsOneWidget);
        await tester.tap(find.byKey(const Key('update-confirm-web-yes')));
        await tester.pump();
        expect(
          plan.gateway.sent('POST', '/api/updates/plan/browser-consent'),
          hasLength(1),
        );
        await disposeApp(tester);
        pending.completeError(const TransportException('response lost'));
        await tester.pump();
        expect(tester.takeException(), isNull);
      },
    );

    appTest(
      'a failed update approval keeps the selects usable without consent',
      (tester) async {
        final plan = _gateway(
          active: _view('ready', waitingUntil: '2026-12-20T07:40:00Z'),
        );
        plan.gateway.json['POST /api/updates/plan/approval'] = (_) =>
            apiError(500, 'internal');
        await pumpApp(
          tester,
          gateway: plan.gateway,
          location: '/settings/about',
          overrides: [_clock, _poll],
        );
        await _tapVisible(tester, find.byKey(const Key('update-plan-review')));
        await _tapVisible(tester, find.byKey(const Key('update-choice-idle')));
        final deadline = find.byKey(const Key('update-deadline'));
        await tester.ensureVisible(deadline);
        await tester.pumpAndSettle();
        await tester.tap(deadline);
        await tester.pumpAndSettle();
        await tester.tap(
          find.descendant(
            of: find.byKey(_menuKey),
            matching: find.text('72 hours'),
          ),
        );
        await tester.pumpAndSettle();
        await _tapVisible(tester, find.byKey(const Key('update-approve')));
        expect(find.byKey(const Key('update-sheet-failed')), findsOneWidget);
        expect(
          find.text(
            'The update action did not go through. Check the update state and '
            'try again.',
          ),
          findsOneWidget,
        );
        expect(plan.gateway.sent('POST', '/api/updates/plan/consent'), isEmpty);

        await tester.ensureVisible(deadline);
        await tester.pumpAndSettle();
        await tester.tap(deadline);
        await tester.pumpAndSettle();
        expect(find.byKey(_menuKey), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.byKey(_menuKey), findsNothing);
        expect(
          find.descendant(of: deadline, matching: find.text('72 hours')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('update-sheet')), findsOneWidget);
        expect(plan.gateway.sent('POST', '/api/updates/plan/consent'), isEmpty);
      },
    );
  });
}
