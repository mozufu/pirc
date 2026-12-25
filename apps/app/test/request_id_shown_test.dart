// The request ID beside an error message: where it is shown, and where the
// words already name a normal state.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/diagnostics/shown_error.dart';
import 'package:pirc_client/pirc_client.dart';

import 'support/harness.dart';
import 'support/session_fixture.dart';

const _id = 'k3f9x2m7q1ab';

/// The ID the app sent with the request that failed.
String? _sent;

/// The work list whose read ends with [answer].
Future<void> _workList(
  WidgetTester tester,
  Object? Function(ApiRequest) answer, {
  String? language,
}) async {
  final gateway = FakeGateway();
  gateway.json['GET /api/sessions'] = (request) {
    _sent = request.requestId;
    return answer(request);
  };
  await pumpApp(
    tester,
    gateway: gateway,
    location: '/work',
    saved: language == null
        ? null
        : Saved(
            prefs: {
              PrefKeys.gatewayUrl: 'https://gateway.test/',
              PrefKeys.language: language,
            },
          ),
  );
  await tester.pumpAndSettle();
  expect(_sent, matches(RegExp(r'^[a-z0-9]{12}$')));
}

void main() {
  setUp(() => _sent = null);

  test('which failures show their ID', () {
    ApiError api(int status, [String code = 'x']) =>
        ApiError(status, code, 'm', requestId: _id);
    for (final error in <PircException>[
      api(400),
      api(404),
      api(500),
      api(503, 'agent_unavailable'),
      const RequestShapeRequired('m', requestId: _id),
      const RequestTimeout('m', requestId: _id),
      const EventSocketRefused(500, 'm', requestId: _id),
    ]) {
      expect(shownRequestId(error), _id, reason: '$error');
    }
    for (final error in <Object?>[
      api(401),
      api(403),
      api(409),
      api(413),
      api(422),
      api(429),
      api(503, 'node_offline'),
      const ClientUpgradeRequired('m', requestId: _id),
      const PairingRequired('m', requestId: _id),
      const LostControl('m', requestId: _id),
      const TransportException('m', requestId: _id),
      const EventSocketRefused(null, 'm', requestId: _id),
      StateError('m'),
      null,
    ]) {
      expect(shownRequestId(error), isNull, reason: '$error');
    }
  });

  appTest('a failed read shows the ID, which can be selected', (tester) async {
    await _workList(tester, (_) => apiError(500, 'internal'));
    expect(find.widgetWithText(SelectableText, 'ID $_sent'), findsOneWidget);
    await disposeApp(tester);
  });

  appTest('in Chinese', (tester) async {
    await _workList(
      tester,
      (_) => apiError(500, 'internal'),
      language: 'zh-TW',
    );
    expect(find.text('編號 $_sent'), findsOneWidget);
    await disposeApp(tester);
  });

  appTest('a refusal by policy shows none', (tester) async {
    await _workList(tester, (_) => apiError(403, 'forbidden'));
    expect(find.textContaining(_sent!), findsNothing);
    await disposeApp(tester);
  });

  appTest('an unreachable Gateway shows none', (tester) async {
    await _workList(tester, (_) => throw const TransportException('down'));
    expect(find.textContaining(_sent!), findsNothing);
    await disposeApp(tester);
  });

  appTest('a timeout shows it', (tester) async {
    await _workList(
      tester,
      (request) => throw RequestTimeout('slow', requestId: request.requestId),
    );
    expect(find.text('ID $_sent'), findsOneWidget);
    await disposeApp(tester);
  });

  appTest('a refused message shows the ID below the words, at 200% text', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final gateway = FakeGateway();
    final session = FixtureSession('joined-mid-stream.json');
    (session.snapshot['session']! as Map)['binding'] = {
      'version': 1,
      'membership': {'revision': 3, 'legacyWorkspaceId': 'm3air:notes'},
      'execution': {
        'generation': 7,
        'workspaceId': 'm3air:notes',
        'nodeId': null,
        'modeId': 'default',
      },
    };
    session.lease = null;
    session.install(gateway);
    gateway.json['POST /api/sessions/s2/commands'] = (request) {
      _sent = request.requestId;
      return apiError(500, 'internal', 'The agent did not take it.');
    };
    await pumpApp(tester, gateway: gateway, location: '/work?open=s2');
    await tester.enterText(find.byKey(const Key('composer-field')), 'hello');
    await tester.pump();
    await tester.tap(find.byTooltip('Send'));
    await tester.pumpAndSettle();
    final words = find.text('The agent did not take it.');
    final id = find.text('ID $_sent');
    expect(words, findsOneWidget);
    expect(id, findsOneWidget);
    expect(
      tester.getTopLeft(id).dy,
      greaterThanOrEqualTo(tester.getBottomLeft(words).dy),
    );
    expect(tester.takeException(), isNull);
    await disposeApp(tester);
  });
}
