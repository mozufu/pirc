import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/connection.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/work/session_controller.dart';
import 'package:pirc_app/src/work/timeline.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';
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
  Completer<void>? holdCapabilities;

  @override
  Future<ApiResponse> answer(ApiRequest request) async {
    if (request.method == 'GET' &&
        request.path == '/api/sessions/s2/snapshot' &&
        nextSnapshotReplies.isNotEmpty) {
      requests.add(request);
      return nextSnapshotReplies.removeAt(0).future;
    }
    final hold = holdCapabilities;
    if (hold != null &&
        request.method == 'GET' &&
        request.path == '/api/capabilities') {
      requests.add(request);
      await hold.future;
      return reply(200, capabilities);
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

bool _sentWrite(_IdentityGateway gateway) => gateway.requests.any(
  (request) =>
      request.path.endsWith('/commands') ||
      request.path.contains('/conversation-submissions'),
);

void main() {
  appTest(
    'an account change drops old transient UI and puts stored drafts aside',
    (tester) async {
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
      await tester.pump(draftWriteDelay);
      final prefs = await SharedPreferences.getInstance();
      const journal =
          '{"operationId":"op-keep","workspaceId":"ws","message":"unsent"}';
      await prefs.setString(
        '${PrefKeys.draftPrefix}other',
        'other draft bytes',
      );
      await prefs.setString(PrefKeys.firstSendJournal, journal);
      expect(prefs.getString('${PrefKeys.draftPrefix}s2'), 'Old account draft');

      await tester.tap(find.byKey(const Key('model-button')));
      await tester.pumpAndSettle();
      expect(find.text('Thinking'), findsOneWidget);

      work.gateway.capabilities = {
        ...capabilitiesJson(),
        'account': {'user': 'bob'},
      };
      final newSnapshot = Completer<ApiResponse>();
      final secondSnapshot = Completer<ApiResponse>();
      work.gateway.nextSnapshotReplies.addAll([newSnapshot, secondSnapshot]);
      await container.read(connectionProvider.notifier).start();
      await tester.pump();
      await tester.pump();
      await tester.pump();

      expect(container.read(connectionProvider).connection?.account, 'bob');
      expect(find.text('Thinking'), findsNothing, reason: 'old sheet closes');
      expect(find.byKey(const Key('composer-field')), findsNothing);
      expect(find.byType(WorkTimeline), findsNothing);
      expect(container.read(sessionControllerProvider('s2')).state, isNull);
      expect(_focusInComposer(), isFalse);
      expect(prefs.getKeys().where(isStoredDraftKey), isEmpty);
      expect(_sentWrite(work.gateway), isFalse);

      newSnapshot.complete(reply(200, work.session.snapshot));
      secondSnapshot.complete(reply(200, work.session.snapshot));
      await tester.pumpAndSettle();
      expect(prefs.getKeys().where(isStoredDraftKey), isEmpty);
      expect(_focusInComposer(), isFalse);
      expect(_sentWrite(work.gateway), isFalse);

      // The first account comes back and finds its text.
      work.gateway.capabilities = capabilitiesJson();
      await container.read(connectionProvider.notifier).start();
      await tester.pumpAndSettle();
      expect(prefs.getString('${PrefKeys.draftPrefix}s2'), 'Old account draft');
      expect(
        prefs.getString('${PrefKeys.draftPrefix}other'),
        'other draft bytes',
      );
      expect(prefs.getString(PrefKeys.firstSendJournal), journal);
    },
  );

  appTest(
    'a same-connection retry leaves stored drafts and journal untouched',
    (tester) async {
      final work = _IdentityWork();
      final container = await pumpApp(
        tester,
        gateway: work.gateway,
        location: '/work?open=s2',
      );
      final field = find.byKey(const Key('composer-field'));
      await tester.tap(field);
      await tester.enterText(field, 'Retry draft');
      await tester.pump();
      final prefs = await SharedPreferences.getInstance();
      await tester.pump(draftWriteDelay);
      const journal = '{"operationId":"op-retry"}';
      await prefs.setString(
        '${PrefKeys.draftPrefix}other',
        'other draft bytes',
      );
      await prefs.setString(PrefKeys.firstSendJournal, journal);

      work.gateway.sendError = const TransportException('down');
      await container.read(connectionProvider.notifier).start();
      await tester.pump();
      expect(container.read(connectionProvider).phase, ConnectionPhase.offline);
      expect(container.read(sessionControllerProvider('s2')).state, isNotNull);
      expect(prefs.getString('${PrefKeys.draftPrefix}s2'), 'Retry draft');
      expect(
        prefs.getString('${PrefKeys.draftPrefix}other'),
        'other draft bytes',
      );
      expect(prefs.getString(PrefKeys.firstSendJournal), journal);
      expect(_sentWrite(work.gateway), isFalse);

      work.gateway.sendError = null;
      container.read(connectionProvider.notifier).retryNow();
      await tester.pump();
      await tester.pumpAndSettle();
      expect(container.read(connectionProvider).phase, ConnectionPhase.online);
      expect(prefs.getString('${PrefKeys.draftPrefix}s2'), 'Retry draft');
      expect(
        prefs.getString('${PrefKeys.draftPrefix}other'),
        'other draft bytes',
      );
      expect(prefs.getString(PrefKeys.firstSendJournal), journal);
      expect(tester.widget<TextField>(field).controller!.text, 'Retry draft');
      expect(_sentWrite(work.gateway), isFalse);
    },
  );

  appTest('a null account keeps its session across a same-Gateway retry', (
    tester,
  ) async {
    final work = _IdentityWork();
    work.gateway.capabilities = {...capabilitiesJson()}..remove('account');
    final container = await pumpApp(
      tester,
      gateway: work.gateway,
      location: '/work?open=s2',
    );
    expect(container.read(connectionProvider).connection?.account, isNull);
    expect(container.read(sessionControllerProvider('s2')).state, isNotNull);
    final field = find.byKey(const Key('composer-field'));
    await tester.tap(field);
    await tester.enterText(field, 'Null account draft');
    await tester.pump();
    tester.widget<TextField>(field).controller!.selection = const TextSelection(
      baseOffset: 5,
      extentOffset: 9,
    );
    await tester.pump();
    expect(_focusInComposer(), isTrue);

    work.gateway.sendError = const TransportException('down');
    await container.read(connectionProvider.notifier).start();
    await tester.pump();
    expect(container.read(connectionProvider).phase, ConnectionPhase.offline);
    expect(container.read(connectionProvider).restoringSession, isTrue);
    expect(container.read(sessionControllerProvider('s2')).state, isNotNull);

    work.gateway.sendError = null;
    final hold = Completer<void>();
    work.gateway.holdCapabilities = hold;
    container.read(connectionProvider.notifier).retryNow();
    await tester.pump();
    await tester.pump();
    expect(
      container.read(connectionProvider).phase,
      ConnectionPhase.connecting,
    );
    expect(container.read(connectionProvider).restoringSession, isTrue);
    expect(container.read(connectionProvider).connection, isNull);
    expect(container.read(sessionControllerProvider('s2')).state, isNotNull);
    expect(find.byKey(const Key('composer-field')), findsOneWidget);
    expect(find.text('Reconnecting…'), findsOneWidget);

    (work.session.snapshot['history']! as List).add({
      'role': 'user',
      'content': 'Null retry fresh',
      'timestamp': 4000,
    });
    work.gateway.holdCapabilities = null;
    hold.complete();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(container.read(connectionProvider).phase, ConnectionPhase.online);
    expect(container.read(connectionProvider).connection?.account, isNull);
    expect(
      container
          .read(sessionControllerProvider('s2'))
          .state!
          .messages
          .any((m) => m.content.contains('Null retry fresh')),
      isTrue,
    );
    final widget = tester.widget<TextField>(field);
    expect(widget.controller!.text, 'Null account draft');
    expect(
      widget.controller!.selection,
      const TextSelection(baseOffset: 5, extentOffset: 9),
    );
    expect(_focusInComposer(), isTrue);
    expect(_sentWrite(work.gateway), isFalse);
  });

  appTest('a changed saved gateway puts stored drafts aside and starts fresh', (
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
    await tester.enterText(field, 'Gateway draft');
    await tester.pump();
    final prefs = await SharedPreferences.getInstance();
    const journal = '{"operationId":"op-gateway"}';
    await prefs.setString('${PrefKeys.draftPrefix}other', 'other draft bytes');
    await prefs.setString(PrefKeys.firstSendJournal, journal);
    await prefs.setString(PrefKeys.gatewayUrl, 'https://other.test/');

    final hold = Completer<void>();
    work.gateway.holdCapabilities = hold;
    final connecting = container.read(connectionProvider.notifier).start();
    await tester.pump();
    await tester.pump();
    expect(
      container.read(connectionProvider).phase,
      ConnectionPhase.connecting,
    );
    expect(container.read(connectionProvider).restoringSession, isFalse);
    expect(find.byType(LoadingOverlay), findsOneWidget);
    expect(find.byType(ConnectionBanner), findsNothing);
    expect(find.text('Thinking'), findsNothing);
    expect(prefs.getString('${PrefKeys.draftPrefix}s2'), 'Gateway draft');
    expect(
      prefs.getString('${PrefKeys.draftPrefix}other'),
      'other draft bytes',
    );
    expect(prefs.getString(PrefKeys.firstSendJournal), journal);
    expect(_sentWrite(work.gateway), isFalse);

    work.gateway.holdCapabilities = null;
    hold.complete();
    await connecting;
    await tester.pumpAndSettle();
    expect(container.read(connectionProvider).phase, ConnectionPhase.online);
    expect(prefs.getKeys().where(isStoredDraftKey), isEmpty);
    expect(_sentWrite(work.gateway), isFalse);
  });
}
