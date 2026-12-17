import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/connection.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/work/timeline.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/harness.dart';
import 'support/session_fixture.dart';

const _binding = {
  'version': 1,
  'membership': {'revision': 3, 'legacyWorkspaceId': 'm3air:notes'},
  'execution': {
    'generation': 7,
    'workspaceId': 'm3air:notes',
    'nodeId': null,
    'modeId': 'default',
  },
};

const _models = [
  {
    'provider': 'anthropic',
    'id': 'opus',
    'name': 'Opus',
    'reasoning': true,
    'thinkingLevels': ['low', 'medium', 'high', 'max'],
  },
];

class _IdentityGateway extends FakeGateway {
  final nextSnapshotReplies = <Completer<ApiResponse>>[];

  @override
  Future<ApiResponse> answer(ApiRequest request) async {
    if (request.method == 'GET' &&
        request.path == '/api/sessions/s2/snapshot' &&
        nextSnapshotReplies.isNotEmpty) {
      requests.add(request);
      return nextSnapshotReplies.removeAt(0).future;
    }
    return super.answer(request);
  }
}

class _IdentityWork {
  _IdentityWork() : gateway = _IdentityGateway() {
    final s = FixtureSession('joined-mid-stream.json');
    session = s;
    (s.snapshot['session']! as Map)['binding'] = _binding;
    s.snapshot['agent'] = {
      'model': {'provider': 'anthropic', 'id': 'opus'},
      'thinkingLevel': 'medium',
    };
    s.install(gateway);
    gateway.json['GET /api/models'] = (_) => {'models': _models};
  }

  final _IdentityGateway gateway;
  late final FixtureSession session;
}

bool _focusInComposer() =>
    FocusManager.instance.primaryFocus?.context
        ?.findAncestorWidgetOfExactType<TextField>() !=
    null;

void main() {
  appTest('an account change closes old sheets, draft and focus', (
    tester,
  ) async {
    final work = _IdentityWork();
    final container = await pumpApp(
      tester,
      gateway: work.gateway,
      location: '/work?open=s2',
    );
    final field = find.byKey(const Key('composer-field'));
    await tester.tap(field);
    await tester.enterText(field, 'Old account draft');
    await tester.pump();
    await tester.tap(find.byKey(const Key('model-button')));
    await tester.pumpAndSettle();
    expect(find.text('Thinking'), findsOneWidget);

    work.gateway.capabilities = {
      ...capabilitiesJson(),
      'account': {'user': 'bob'},
    };
    final newSnapshot = Completer<ApiResponse>();
    work.gateway.nextSnapshotReplies.add(newSnapshot);
    await container.read(connectionProvider.notifier).start();
    await tester.pump();
    await tester.pump();

    expect(container.read(connectionProvider).connection?.account, 'bob');
    expect(find.text('Thinking'), findsNothing, reason: 'old sheet closes');
    expect(find.byKey(const Key('composer-field')), findsNothing);
    expect(find.byType(WorkTimeline), findsNothing);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('${PrefKeys.draftPrefix}s2'), isNull);
    expect(_focusInComposer(), isFalse);

    newSnapshot.complete(reply(200, work.session.snapshot));
    await tester.pumpAndSettle();
    final next = tester.widget<TextField>(
      find.byKey(const Key('composer-field')),
    );
    expect(next.controller!.text, isEmpty);
    expect(_focusInComposer(), isFalse);
  });
}
