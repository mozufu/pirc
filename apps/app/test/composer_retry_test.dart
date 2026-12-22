import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/composer/composer_drafts.dart';
import 'package:pirc_app/src/connection/connection.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/router.dart';
import 'package:pirc_app/src/work/composer/attachments.dart';
import 'package:pirc_app/src/work/composer/composer_controller.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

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

class _RetryGateway extends FakeGateway {
  Completer<void>? holdCapabilities;

  @override
  Future<ApiResponse> answer(ApiRequest request) async {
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

class _Work {
  _Work({bool running = false, bool includeAccount = true})
    : gateway = _RetryGateway() {
    if (!includeAccount) {
      gateway.capabilities = {...capabilitiesJson()}..remove('account');
    }
    final s = FixtureSession('joined-mid-stream.json');
    session = s;
    final snapshot = s.snapshot;
    (snapshot['session']! as Map)['binding'] = _binding;
    snapshot['agent'] = {
      'model': {'provider': 'anthropic', 'id': 'opus'},
      'thinkingLevel': 'medium',
    };
    if (running) snapshot['run'] = {'id': 'r1', 'status': 'running'};
    snapshot['queue'] = {'steering': <String>[], 'followUp': <String>[]};
    s.lease = null;
    s.install(gateway);
    gateway.json['GET /api/models'] = (_) => {'models': _models};
    gateway.json['POST /api/sessions/s2/commands'] = (request) {
      final custom = commandReply;
      if (custom != null) return custom(request);
      final id = (request.json! as Map)['commandId'] as String;
      return reply(202, {
        'command': {'id': id, 'sessionId': 's2', 'status': 'accepted'},
      });
    };
  }

  final _RetryGateway gateway;
  late final FixtureSession session;
  Object? Function(ApiRequest request)? commandReply;

  List<Map> get payloads => [
    for (final request in gateway.sent('POST', '/api/sessions/s2/commands'))
      (request.json! as Map)['payload'] as Map,
  ];

  Map get lastBody =>
      gateway.sent('POST', '/api/sessions/s2/commands').last.json! as Map;
}

PendingAttachment _pendingFile(String id, String name) => PendingAttachment(
  id: id,
  name: name,
  mimeType: 'image/png',
  bytes: Uint8List.fromList([1, 2, 3]),
);

AttachmentPick _pick(String id, String name) =>
    AttachmentPick([_pendingFile(id, name)]);

AttachmentPick _photoPick() => _pick('pending-1', 'photo.png');

Future<ProviderContainer> _open(
  WidgetTester tester,
  _Work work, {
  List overrides = const [],
}) => pumpApp(
  tester,
  gateway: work.gateway,
  location: '/work?open=s2',
  overrides: overrides,
);

Future<void> _offlineAndRetry(
  WidgetTester tester,
  ProviderContainer container,
  _Work work,
) async {
  work.gateway.sendError = const TransportException('down');
  await container.read(connectionProvider.notifier).start();
  await tester.pump();
  expect(container.read(connectionProvider).phase, ConnectionPhase.offline);
  expect(container.read(connectionProvider).restoringSession, isTrue);

  work.gateway.sendError = null;
  final hold = Completer<void>();
  work.gateway.holdCapabilities = hold;
  container.read(connectionProvider.notifier).retryNow();
  await tester.pump();
  await tester.pump();
  expect(container.read(connectionProvider).phase, ConnectionPhase.connecting);
  expect(container.read(connectionProvider).restoringSession, isTrue);
  expect(container.read(connectionProvider).connection, isNull);

  work.gateway.holdCapabilities = null;
  hold.complete();
  await _pumpUntilOnline(tester, container);
  expect(container.read(connectionProvider).phase, ConnectionPhase.online);
  expect(container.read(connectionProvider).restoringSession, isFalse);
}

Future<void> _pumpUntilOnline(
  WidgetTester tester,
  ProviderContainer container,
) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 25));
    if (container.read(connectionProvider).phase == ConnectionPhase.online) {
      break;
    }
  }
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pump();
}

Future<String> _stageComposer(
  WidgetTester tester,
  ProviderContainer container,
) async {
  final field = find.byKey(const Key('composer-field'));
  await tester.enterText(field, 'Maybe sent');
  await tester.pump();
  await tester.tap(find.byTooltip('Send'));
  await tester.pumpAndSettle();
  final uncertain = container.read(composerProvider('s2')).uncertain;
  expect(uncertain, isNotNull);
  final id = uncertain!.commandId;
  expect(find.text('Not sure it arrived'), findsOneWidget);
  expect(container.read(composerProvider('s2')).draft, isEmpty);
  expect(container.read(composerProvider('s2')).attachments, isEmpty);

  await tester.enterText(field, 'Follow up after retry');
  await tester.pump();
  await tester.tap(find.text('Queue'));
  await tester.pump();
  await tester.tap(find.byTooltip('Attach files'));
  await tester.pumpAndSettle();
  expect(find.text('photo.png'), findsOneWidget);
  return id;
}

void _expectStaged(
  ProviderContainer container,
  String commandId, {
  String draft = 'Follow up after retry',
}) {
  final state = container.read(composerProvider('s2'));
  expect(state.draft, draft);
  expect(state.when, SendWhen.followUp);
  expect(state.attachments.map((a) => a.id), ['pending-1']);
  expect(state.uncertain?.commandId, commandId);
  expect(state.sending, isFalse);
  expect(state.checking, isFalse);
  expect(state.error, isNull);
}

Future<void> _waitForUpload(WidgetTester tester, _Work work) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 10));
    if (work.gateway.sent('POST', '/api/sessions/s2/uploads').isNotEmpty) {
      return;
    }
  }
  fail('upload request was not sent');
}

Future<void> _waitForCommandPost(WidgetTester tester, _Work work) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 10));
    if (work.gateway.sent('POST', '/api/sessions/s2/commands').isNotEmpty) {
      return;
    }
  }
  fail('command POST was not sent');
}

Completer<ApiResponse> _delayCommandPost(
  _Work work, {
  required void Function(String commandId) onId,
}) {
  work.gateway.json.remove('POST /api/sessions/s2/commands');
  final gate = Completer<ApiResponse>();
  work.gateway.routes.add((request) {
    if (request.method == 'POST' &&
        request.path == '/api/sessions/s2/commands') {
      onId((request.json! as Map)['commandId'] as String);
      return gate.future;
    }
    return null;
  });
  return gate;
}

Object _commandStatusReply(String id, {required bool rejected}) => rejected
    ? {
        'command': {'id': id, 'sessionId': 's2', 'status': 'rejected'},
      }
    : apiError(404, 'not_found');

void main() {
  for (final (label, includeAccount) in [
    ('named account', true),
    ('null account', false),
  ]) {
    appTest(
      'same-gateway retry keeps composer state for a $label without sending',
      (tester) async {
        final work = _Work(running: true, includeAccount: includeAccount);
        work.commandReply = (_) => throw const TransportException('dropped');
        final container = await _open(
          tester,
          work,
          overrides: [
            filePickerProvider.overrideWithValue(() async => _photoPick()),
          ],
        );
        expect(
          container.read(connectionProvider).connection?.account,
          includeAccount ? 'ana' : isNull,
        );
        final commandId = await _stageComposer(tester, container);
        final commandsBefore = work.gateway
            .sent('POST', '/api/sessions/s2/commands')
            .length;
        final oldLease = work.session.lease!['generation'] as int;
        final field = find.byKey(const Key('composer-field'));

        work.gateway.sendError = const TransportException('down');
        await container.read(connectionProvider.notifier).start();
        await tester.pump();
        expect(
          container.read(connectionProvider).phase,
          ConnectionPhase.offline,
        );
        expect(container.read(connectionProvider).restoringSession, isTrue);
        _expectStaged(container, commandId);
        expect(
          tester.widget<TextField>(field).controller!.text,
          'Follow up after retry',
        );
        expect(find.text('photo.png'), findsOneWidget);
        expect(find.text('Not sure it arrived'), findsOneWidget);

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
        _expectStaged(container, commandId);
        expect(find.text('photo.png'), findsOneWidget);
        expect(find.text('Not sure it arrived'), findsOneWidget);

        work.gateway.holdCapabilities = null;
        hold.complete();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();
        expect(
          container.read(connectionProvider).phase,
          ConnectionPhase.online,
        );
        expect(
          container.read(connectionProvider).connection?.account,
          includeAccount ? 'ana' : isNull,
        );
        expect(container.read(connectionProvider).restoringSession, isFalse);
        _expectStaged(container, commandId);
        expect(
          tester.widget<TextField>(field).controller!.text,
          'Follow up after retry',
        );
        expect(find.text('photo.png'), findsOneWidget);
        expect(find.text('Not sure it arrived'), findsOneWidget);
        expect(
          tester
              .widget<Segmented<SendWhen>>(find.byType(Segmented<SendWhen>))
              .selected,
          SendWhen.followUp,
        );

        await tester.pump(const Duration(seconds: 5));
        expect(
          work.gateway.sent('POST', '/api/sessions/s2/commands'),
          hasLength(commandsBefore),
        );
        expect(work.gateway.sent('POST', '/api/sessions/s2/uploads'), isEmpty);
        expect(
          work.gateway.sent('GET', '/api/sessions/s2/commands/$commandId'),
          isEmpty,
        );

        work.gateway.json['GET /api/sessions/s2/commands/$commandId'] = (_) => {
          'command': {'id': commandId, 'sessionId': 's2', 'status': 'accepted'},
        };
        await tester.tap(find.text('Check status'));
        await tester.pumpAndSettle();
        expect(
          work.gateway.sent('GET', '/api/sessions/s2/commands/$commandId'),
          hasLength(1),
        );
        final resolved = container.read(composerProvider('s2'));
        expect(resolved.uncertain, isNull);
        expect(resolved.checking, isFalse);
        expect(resolved.draft, 'Follow up after retry');
        expect(resolved.when, SendWhen.followUp);
        expect(resolved.attachments.map((a) => a.id), ['pending-1']);
        expect(
          work.gateway.sent('POST', '/api/sessions/s2/commands'),
          hasLength(commandsBefore),
        );

        work.commandReply = null;
        work.gateway.json['POST /api/sessions/s2/uploads'] = (_) => {
          'upload': {'id': 'u-new'},
        };
        final newLease = work.session.lease!['generation'] as int;
        expect(newLease, greaterThan(oldLease));
        await tester.tap(find.byTooltip('Send'));
        await tester.pumpAndSettle();
        expect(
          work.gateway.sent('POST', '/api/sessions/s2/uploads'),
          hasLength(1),
        );
        expect(
          work.gateway.sent('POST', '/api/sessions/s2/commands'),
          hasLength(commandsBefore + 1),
        );
        expect(work.lastBody['generation'], newLease);
        expect(work.payloads.last, {
          'type': 'follow_up',
          'message': 'Follow up after retry',
          'uploadIds': ['u-new'],
        });
        final sent = container.read(composerProvider('s2'));
        expect(sent.draft, isEmpty);
        expect(sent.attachments, isEmpty);
        expect(sent.when, SendWhen.followUp);
        expect(sent.uncertain, isNull);
      },
    );
  }

  for (final uncertain in [false, true]) {
    appTest(
      'edits and attachments added while a prompt is pending survive a late '
      '${uncertain ? 'uncertain' : 'accepted'} receipt',
      (tester) async {
        final work = _Work();
        final picks = [
          _pick('submitted-1', 'submitted.png'),
          _pick('later-2', 'later.png'),
        ];
        final container = await _open(
          tester,
          work,
          overrides: [
            filePickerProvider.overrideWithValue(() async => picks.removeAt(0)),
          ],
        );
        work.gateway.json['POST /api/sessions/s2/uploads'] = (_) => {
          'upload': {'id': 'uploaded-1'},
        };
        final field = find.byKey(const Key('composer-field'));
        await tester.enterText(field, 'Original prompt');
        await tester.pump();
        await tester.tap(find.byTooltip('Attach files'));
        await tester.pumpAndSettle();
        expect(find.text('submitted.png'), findsOneWidget);
        String? postedId;
        final post = _delayCommandPost(work, onId: (id) => postedId = id);
        await tester.tap(find.byTooltip('Send'));
        await _waitForCommandPost(tester, work);
        expect(postedId, isNotNull);
        expect(
          work.gateway.sent('POST', '/api/sessions/s2/uploads'),
          hasLength(1),
        );

        await _offlineAndRetry(tester, container, work);
        var state = container.read(composerProvider('s2'));
        expect(state.sending, isTrue);
        expect(state.draft, 'Original prompt');
        expect(state.attachments.map((a) => a.id), ['submitted-1']);

        await tester.enterText(field, 'Edited after dispatch');
        await tester.pump();
        await tester.tap(find.byTooltip('Attach files'));
        await tester.pump();
        await tester.pump();
        state = container.read(composerProvider('s2'));
        expect(state.draft, 'Edited after dispatch');
        expect(state.attachments.map((a) => a.id), ['submitted-1', 'later-2']);
        expect(find.text('later.png'), findsOneWidget);
        expect(
          work.gateway.sent('POST', '/api/sessions/s2/commands'),
          hasLength(1),
        );

        if (uncertain) {
          post.completeError(const TransportException('dropped'));
        } else {
          post.complete(
            reply(202, {
              'command': {
                'id': postedId,
                'sessionId': 's2',
                'status': 'accepted',
              },
            }),
          );
        }
        await tester.pumpAndSettle();
        state = container.read(composerProvider('s2'));
        expect(state.sending, isFalse);
        expect(state.draft, 'Edited after dispatch');
        expect(state.attachments.map((a) => a.id), ['later-2']);
        if (uncertain) {
          expect(state.uncertain?.commandId, postedId);
          expect(state.uncertain?.text, 'Original prompt');
        } else {
          expect(state.uncertain, isNull);
        }
        expect(
          container
              .read(sharedPreferencesProvider)
              .getString('${PrefKeys.draftPrefix}s2'),
          'Edited after dispatch',
        );
        expect(find.text('later.png'), findsOneWidget);
        expect(find.text('submitted.png'), findsNothing);
        expect(
          work.gateway.sent('POST', '/api/sessions/s2/commands'),
          hasLength(1),
        );
      },
    );
  }

  for (final (label, replyForError) in <(String, ApiResponse Function())>[
    ('fatal 426', () => apiError(426, 'client_upgrade_required', 'old')),
    ('server error', () => apiError(500, 'internal', 'old error')),
  ]) {
    appTest(
      'a stale $label receipt from the old transport does not affect the new '
      'connection',
      (tester) async {
        final work = _Work();
        final container = await _open(tester, work);
        final field = find.byKey(const Key('composer-field'));
        await tester.enterText(field, 'Prompt before stale error');
        await tester.pump();
        String? postedId;
        final post = _delayCommandPost(work, onId: (id) => postedId = id);
        await tester.tap(find.byTooltip('Send'));
        await _waitForCommandPost(tester, work);
        expect(postedId, isNotNull);

        await _offlineAndRetry(tester, container, work);
        await tester.enterText(field, 'Draft after reconnect');
        await tester.pump();
        expect(container.read(composerProvider('s2')).sending, isTrue);

        post.complete(replyForError());
        await tester.pumpAndSettle();
        expect(
          container.read(connectionProvider).phase,
          ConnectionPhase.online,
        );
        expect(container.read(connectionProvider).connection?.account, 'ana');
        final state = container.read(composerProvider('s2'));
        expect(state.sending, isFalse);
        expect(state.draft, 'Draft after reconnect');
        expect(state.error, isNull);
        expect(state.uncertain, isNull);
        expect(
          work.gateway.sent('POST', '/api/sessions/s2/commands'),
          hasLength(1),
        );
        expect(
          work.gateway.sent('GET', '/api/sessions/s2/commands/$postedId'),
          isEmpty,
        );
      },
    );
  }

  appTest('a late prompt outcome after composer disposal is ignored safely', (
    tester,
  ) async {
    final work = _Work();
    final container = await _open(tester, work);
    final field = find.byKey(const Key('composer-field'));
    await tester.enterText(field, 'Disposed draft');
    await tester.pump();
    String? postedId;
    final post = _delayCommandPost(work, onId: (id) => postedId = id);
    await tester.tap(find.byTooltip('Send'));
    await _waitForCommandPost(tester, work);
    expect(postedId, isNotNull);
    final prefs = container.read(sharedPreferencesProvider);
    expect(prefs.getString('${PrefKeys.draftPrefix}s2'), 'Disposed draft');

    await disposeApp(tester);
    post.complete(
      reply(202, {
        'command': {'id': postedId, 'sessionId': 's2', 'status': 'accepted'},
      }),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.takeException(), isNull);
    expect(prefs.getString('${PrefKeys.draftPrefix}s2'), 'Disposed draft');
  });

  appTest(
    'a delayed prompt receipt becomes one uncertain command after a same-gateway retry',
    (tester) async {
      final work = _Work();
      final container = await _open(tester, work);
      final field = find.byKey(const Key('composer-field'));
      await tester.enterText(field, 'Delayed prompt');
      await tester.pump();
      String? postedId;
      final post = _delayCommandPost(work, onId: (id) => postedId = id);
      await tester.tap(find.byTooltip('Send'));
      await _waitForCommandPost(tester, work);
      expect(postedId, isNotNull);
      expect(
        work.gateway.sent('POST', '/api/sessions/s2/commands'),
        hasLength(1),
      );
      expect(container.read(composerProvider('s2')).sending, isTrue);
      expect(container.read(composerProvider('s2')).draft, 'Delayed prompt');

      work.gateway.sendError = const TransportException('down');
      await container.read(connectionProvider.notifier).start();
      await tester.pump();
      expect(container.read(connectionProvider).phase, ConnectionPhase.offline);
      var state = container.read(composerProvider('s2'));
      expect(state.sending, isTrue);
      expect(state.uncertain, isNull);
      expect(state.draft, 'Delayed prompt');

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
      state = container.read(composerProvider('s2'));
      expect(state.sending, isTrue);
      expect(state.uncertain, isNull);
      expect(state.draft, 'Delayed prompt');

      work.gateway.holdCapabilities = null;
      hold.complete();
      await _pumpUntilOnline(tester, container);
      expect(container.read(connectionProvider).phase, ConnectionPhase.online);
      state = container.read(composerProvider('s2'));
      expect(state.sending, isTrue);
      expect(state.uncertain, isNull);
      expect(state.draft, 'Delayed prompt');
      expect(
        work.gateway.sent('POST', '/api/sessions/s2/commands'),
        hasLength(1),
      );
      expect(
        work.gateway.sent('GET', '/api/sessions/s2/commands/$postedId'),
        isEmpty,
      );

      await tester.tap(find.byTooltip('Send'), warnIfMissed: false);
      await tester.pump();
      await container
          .read(composerProvider('s2').notifier)
          .send(runActive: false);
      await tester.pump();
      expect(
        work.gateway.sent('POST', '/api/sessions/s2/commands'),
        hasLength(1),
      );

      post.completeError(const TransportException('dropped'));
      await tester.pumpAndSettle();
      state = container.read(composerProvider('s2'));
      expect(state.sending, isFalse);
      expect(state.draft, isEmpty);
      expect(state.uncertain?.commandId, postedId);
      expect(state.uncertain?.text, 'Delayed prompt');
      expect(find.text('Not sure it arrived'), findsOneWidget);
      expect(
        work.gateway.sent('POST', '/api/sessions/s2/commands'),
        hasLength(1),
      );
      expect(
        work.gateway.sent('GET', '/api/sessions/s2/commands/$postedId'),
        isEmpty,
      );

      work.gateway.json['GET /api/sessions/s2/commands/$postedId'] = (_) => {
        'command': {'id': postedId, 'sessionId': 's2', 'status': 'accepted'},
      };
      await tester.tap(find.text('Check status'));
      await tester.pumpAndSettle();
      final checks = work.gateway.sent(
        'GET',
        '/api/sessions/s2/commands/$postedId',
      );
      expect(checks, hasLength(1));
      expect(checks.single.path, '/api/sessions/s2/commands/$postedId');
      state = container.read(composerProvider('s2'));
      expect(state.uncertain, isNull);
      expect(
        work.gateway.sent('POST', '/api/sessions/s2/commands'),
        hasLength(1),
      );
    },
  );

  appTest('a delayed prompt success settles once after a null-account retry', (
    tester,
  ) async {
    final work = _Work(includeAccount: false);
    final container = await _open(
      tester,
      work,
      overrides: [
        filePickerProvider.overrideWithValue(() async => _photoPick()),
      ],
    );
    work.gateway.json['POST /api/sessions/s2/uploads'] = (_) => {
      'upload': {'id': 'uploaded-1'},
    };
    expect(container.read(connectionProvider).connection?.account, isNull);
    final field = find.byKey(const Key('composer-field'));
    await tester.tap(field);
    await tester.pump();
    await tester.tap(find.byTooltip('Attach files'));
    await tester.pumpAndSettle();
    expect(find.text('photo.png'), findsOneWidget);
    await tester.enterText(field, 'Delayed success');
    await tester.pump();
    String? postedId;
    final post = _delayCommandPost(work, onId: (id) => postedId = id);
    await tester.tap(find.byTooltip('Send'));
    await _waitForCommandPost(tester, work);
    expect(postedId, isNotNull);
    expect(work.gateway.sent('POST', '/api/sessions/s2/uploads'), hasLength(1));

    await _offlineAndRetry(tester, container, work);
    expect(container.read(connectionProvider).connection?.account, isNull);
    expect(container.read(composerProvider('s2')).sending, isTrue);
    expect(container.read(composerProvider('s2')).draft, 'Delayed success');
    expect(
      container.read(composerProvider('s2')).attachments.map((a) => a.id),
      ['pending-1'],
    );
    await tester.tap(find.byTooltip('Send'), warnIfMissed: false);
    await tester.pump();
    expect(
      work.gateway.sent('POST', '/api/sessions/s2/commands'),
      hasLength(1),
    );
    expect(
      work.gateway.sent('GET', '/api/sessions/s2/commands/$postedId'),
      isEmpty,
    );

    post.complete(
      reply(202, {
        'command': {'id': postedId, 'sessionId': 's2', 'status': 'accepted'},
      }),
    );
    await tester.pumpAndSettle();
    final state = container.read(composerProvider('s2'));
    expect(state.sending, isFalse);
    expect(state.draft, isEmpty);
    expect(state.attachments, isEmpty);
    expect(state.uncertain, isNull);
    expect(find.text('Not sure it arrived'), findsNothing);
    expect(
      work.gateway.sent('POST', '/api/sessions/s2/commands'),
      hasLength(1),
    );
    expect(
      work.gateway.sent('GET', '/api/sessions/s2/commands/$postedId'),
      isEmpty,
    );
  });

  appTest(
    'a delayed dispatched prompt is dropped on account change and unpair',
    (tester) async {
      final work = _Work();
      final container = await _open(tester, work);
      final field = find.byKey(const Key('composer-field'));
      await tester.enterText(field, 'Old account pending');
      await tester.pump();
      String? postedId;
      final post = _delayCommandPost(work, onId: (id) => postedId = id);
      await tester.tap(find.byTooltip('Send'));
      await _waitForCommandPost(tester, work);
      expect(postedId, isNotNull);

      work.gateway.capabilities = {
        ...capabilitiesJson(),
        'account': {'user': 'bob'},
      };
      await container.read(connectionProvider.notifier).start();
      await tester.pumpAndSettle();
      expect(container.read(connectionProvider).connection?.account, 'bob');
      var fresh = container.read(composerProvider('s2'));
      expect(fresh.sending, isFalse);
      expect(fresh.uncertain, isNull);
      container
          .read(composerProvider('s2').notifier)
          .setDraft('New account draft');
      await tester.pump();

      post.completeError(const TransportException('dropped'));
      await tester.pumpAndSettle();
      fresh = container.read(composerProvider('s2'));
      expect(fresh.draft, 'New account draft');
      expect(fresh.sending, isFalse);
      expect(fresh.uncertain, isNull);
      expect(
        work.gateway.sent('POST', '/api/sessions/s2/commands'),
        hasLength(1),
      );
      expect(
        work.gateway.sent('GET', '/api/sessions/s2/commands/$postedId'),
        isEmpty,
      );
    },
  );

  appTest('unpair drops a delayed dispatched prompt and its late reply', (
    tester,
  ) async {
    final work = _Work();
    final container = await _open(tester, work);
    final keep = container.listen(composerProvider('s2'), (_, _) {});
    final field = find.byKey(const Key('composer-field'));
    await tester.enterText(field, 'Pending before unpair');
    await tester.pump();
    String? postedId;
    final post = _delayCommandPost(work, onId: (id) => postedId = id);
    await tester.tap(find.byTooltip('Send'));
    await _waitForCommandPost(tester, work);
    expect(postedId, isNotNull);

    await container.read(connectionProvider.notifier).unpair();
    await tester.pumpAndSettle();
    expect(container.read(connectionProvider).phase, ConnectionPhase.unpaired);
    var state = container.read(composerProvider('s2'));
    expect(state.sending, isFalse);
    expect(state.draft, isEmpty);
    expect(state.uncertain, isNull);
    expect(
      work.gateway.sent('GET', '/api/sessions/s2/commands/$postedId'),
      isEmpty,
    );

    post.complete(
      reply(202, {
        'command': {'id': postedId, 'sessionId': 's2', 'status': 'accepted'},
      }),
    );
    await tester.pumpAndSettle();
    state = container.read(composerProvider('s2'));
    expect(state.sending, isFalse);
    expect(state.draft, isEmpty);
    expect(state.uncertain, isNull);
    expect(
      work.gateway.sent('POST', '/api/sessions/s2/commands'),
      hasLength(1),
    );
    expect(
      work.gateway.sent('GET', '/api/sessions/s2/commands/$postedId'),
      isEmpty,
    );
    keep.close();
  });

  appTest('a delayed old upload cannot send or overwrite a new draft', (
    tester,
  ) async {
    final work = _Work();
    final container = await _open(
      tester,
      work,
      overrides: [
        filePickerProvider.overrideWithValue(() async => _photoPick()),
      ],
    );
    final field = find.byKey(const Key('composer-field'));
    await tester.enterText(field, 'Old upload');
    await tester.pump();
    await tester.tap(find.byTooltip('Attach files'));
    await tester.pumpAndSettle();
    final upload = Completer<ApiResponse>();
    work.gateway.routes.add(
      (request) =>
          request.path == '/api/sessions/s2/uploads' ? upload.future : null,
    );
    await tester.tap(find.byTooltip('Send'));
    await _waitForUpload(tester, work);
    expect(work.gateway.sent('POST', '/api/sessions/s2/uploads'), hasLength(1));
    expect(work.gateway.sent('POST', '/api/sessions/s2/commands'), isEmpty);
    expect(container.read(composerProvider('s2')).sending, isTrue);

    work.gateway.sendError = const TransportException('down');
    await container.read(connectionProvider.notifier).start();
    await tester.pump();
    expect(container.read(connectionProvider).phase, ConnectionPhase.offline);
    final offline = container.read(composerProvider('s2'));
    expect(offline.sending, isFalse);
    expect(offline.draft, 'Old upload');
    expect(offline.attachments.map((a) => a.id), ['pending-1']);

    work.gateway.sendError = null;
    container.read(connectionProvider.notifier).retryNow();
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(container.read(connectionProvider).phase, ConnectionPhase.online);
    await tester.enterText(field, 'New draft after retry');
    await tester.pump();

    upload.complete(
      reply(200, {
        'upload': {'id': 'old-upload-id'},
      }),
    );
    await tester.pumpAndSettle();
    expect(work.gateway.sent('POST', '/api/sessions/s2/commands'), isEmpty);
    expect(work.gateway.sent('POST', '/api/sessions/s2/uploads'), hasLength(1));
    final state = container.read(composerProvider('s2'));
    expect(state.draft, 'New draft after retry');
    expect(state.sending, isFalse);
    expect(state.error, isNull);
  });

  for (final (label, rejected) in [
    ('rejected', true),
    ('never received', false),
  ]) {
    for (final (draftLabel, edit, attachLater, expectedDraft) in [
      (
        'newer edits and later attachments',
        '  Newer edits  ',
        true,
        '  Newer edits  \n\nMaybe sent',
      ),
      ('an empty draft', null, false, 'Maybe sent'),
    ]) {
      appTest('check status $label after retry recovers into $draftLabel', (
        tester,
      ) async {
        final work = _Work(running: true);
        work.commandReply = (_) => throw const TransportException('dropped');
        final container = await _open(
          tester,
          work,
          overrides: [
            filePickerProvider.overrideWithValue(() async => _photoPick()),
          ],
        );
        final field = find.byKey(const Key('composer-field'));
        await tester.enterText(field, 'Maybe sent');
        await tester.pump();
        await tester.tap(find.byTooltip('Send'));
        await tester.pumpAndSettle();
        final id = container.read(composerProvider('s2')).uncertain!.commandId;

        await _offlineAndRetry(tester, container, work);
        var state = container.read(composerProvider('s2'));
        expect(state.uncertain?.commandId, id);
        expect(state.draft, isEmpty);
        expect(
          work.gateway.sent('POST', '/api/sessions/s2/commands'),
          hasLength(1),
        );
        expect(
          work.gateway.sent('GET', '/api/sessions/s2/commands/$id'),
          isEmpty,
        );

        if (edit != null) {
          await tester.enterText(field, edit);
          await tester.pump();
        }
        if (attachLater) {
          await tester.tap(find.byTooltip('Attach files'));
          await tester.pumpAndSettle();
          expect(find.text('photo.png'), findsOneWidget);
        }
        state = container.read(composerProvider('s2'));
        expect(state.draft, edit ?? '');
        expect(
          state.attachments.map((a) => a.id),
          attachLater ? ['pending-1'] : isEmpty,
        );

        work.gateway.json['GET /api/sessions/s2/commands/$id'] = (_) =>
            _commandStatusReply(id, rejected: rejected);
        await tester.tap(find.text('Check status'));
        await tester.pumpAndSettle();
        expect(
          work.gateway.sent('GET', '/api/sessions/s2/commands/$id'),
          hasLength(1),
        );
        expect(
          work.gateway.sent('POST', '/api/sessions/s2/commands'),
          hasLength(1),
        );
        state = container.read(composerProvider('s2'));
        expect(state.uncertain, isNull);
        expect(state.checking, isFalse);
        expect(state.draft, expectedDraft);
        expect(
          state.attachments.map((a) => a.id),
          attachLater ? ['pending-1'] : isEmpty,
        );
        expect(state.error, rejected ? 'rejected' : isNull);
        expect(
          container
              .read(sharedPreferencesProvider)
              .getString('${PrefKeys.draftPrefix}s2'),
          expectedDraft,
        );
      });
    }
  }

  appTest(
    'an unsent uncertain draft syncs in-memory drafts before a disposed page '
    'reopens',
    (tester) async {
      final work = _Work(running: true);
      work.commandReply = (_) => throw const TransportException('dropped');
      final container = await _open(tester, work);
      final field = find.byKey(const Key('composer-field'));
      await tester.enterText(field, 'Maybe sent');
      await tester.pump();
      await tester.tap(find.byTooltip('Send'));
      await tester.pumpAndSettle();
      final id = container.read(composerProvider('s2')).uncertain!.commandId;
      await tester.enterText(field, 'Newer edit');
      await tester.pump();
      final drafts = container.read(composerDraftsProvider);
      expect(drafts.text('s2')?.text, 'Newer edit');

      // The page is gone while "Check status" answers; no composer listener
      // is mounted to copy the recovered state back into the shared drafts.
      final keep = container.listen(composerProvider('s2'), (_, _) {});
      container.read(routerProvider).go('/work');
      await tester.pumpAndSettle();
      expect(field, findsNothing);
      work.gateway.json['GET /api/sessions/s2/commands/$id'] = (_) =>
          apiError(404, 'not_found');
      await container.read(composerProvider('s2').notifier).checkStatus();
      await tester.pump();
      expect(drafts.text('s2')?.text, 'Newer edit\n\nMaybe sent');
      expect(
        container
            .read(sharedPreferencesProvider)
            .getString('${PrefKeys.draftPrefix}s2'),
        'Newer edit\n\nMaybe sent',
      );
      keep.close();
      await tester.pump();

      container.read(routerProvider).go('/work?open=s2');
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(field).controller!.text,
        'Newer edit\n\nMaybe sent',
      );
    },
  );

  appTest('check status does not duplicate a prompt already in the draft', (
    tester,
  ) async {
    final work = _Work(running: true);
    work.commandReply = (_) => throw const TransportException('dropped');
    final container = await _open(tester, work);
    final field = find.byKey(const Key('composer-field'));
    await tester.enterText(field, 'Maybe sent');
    await tester.pump();
    await tester.tap(find.byTooltip('Send'));
    await tester.pumpAndSettle();
    final id = container.read(composerProvider('s2')).uncertain!.commandId;
    await _offlineAndRetry(tester, container, work);
    await tester.enterText(field, '  Maybe sent  ');
    await tester.pump();
    work.gateway.json['GET /api/sessions/s2/commands/$id'] = (_) =>
        _commandStatusReply(id, rejected: false);
    await tester.tap(find.text('Check status'));
    await tester.pumpAndSettle();
    final state = container.read(composerProvider('s2'));
    expect(state.uncertain, isNull);
    expect(state.draft, '  Maybe sent  ');
    expect(
      work.gateway.sent('GET', '/api/sessions/s2/commands/$id'),
      hasLength(1),
    );
    expect(
      work.gateway.sent('POST', '/api/sessions/s2/commands'),
      hasLength(1),
    );
  });

  appTest('simultaneous Check status calls read the receipt once', (
    tester,
  ) async {
    final work = _Work(running: true);
    work.commandReply = (_) => throw const TransportException('dropped');
    final container = await _open(tester, work);
    final field = find.byKey(const Key('composer-field'));
    await tester.enterText(field, 'Maybe sent');
    await tester.pump();
    await tester.tap(find.byTooltip('Send'));
    await tester.pumpAndSettle();
    final id = container.read(composerProvider('s2')).uncertain!.commandId;
    await _offlineAndRetry(tester, container, work);

    final gate = Completer<ApiResponse>();
    work.gateway.routes.add(
      (request) =>
          request.path == '/api/sessions/s2/commands/$id' ? gate.future : null,
    );
    final notifier = container.read(composerProvider('s2').notifier);
    final first = notifier.checkStatus();
    final second = notifier.checkStatus();
    await tester.pump();
    expect(
      work.gateway.sent('GET', '/api/sessions/s2/commands/$id'),
      hasLength(1),
    );
    expect(container.read(composerProvider('s2')).checking, isTrue);
    gate.complete(apiError(404, 'not_found'));
    await first;
    await second;
    await tester.pumpAndSettle();
    final state = container.read(composerProvider('s2'));
    expect(state.uncertain, isNull);
    expect(state.checking, isFalse);
    expect(state.draft, 'Maybe sent');
    expect(
      work.gateway.sent('GET', '/api/sessions/s2/commands/$id'),
      hasLength(1),
    );
    expect(
      work.gateway.sent('POST', '/api/sessions/s2/commands'),
      hasLength(1),
    );
  });

  appTest('a late status reply cannot resolve uncertain or overwrite a draft', (
    tester,
  ) async {
    final work = _Work(running: true);
    work.commandReply = (_) => throw const TransportException('dropped');
    final container = await _open(tester, work);
    final field = find.byKey(const Key('composer-field'));
    await tester.enterText(field, 'Maybe sent');
    await tester.pump();
    await tester.tap(find.byTooltip('Send'));
    await tester.pumpAndSettle();
    final id = container.read(composerProvider('s2')).uncertain!.commandId;
    final status = Completer<ApiResponse>();
    work.gateway.routes.add(
      (request) => request.path == '/api/sessions/s2/commands/$id'
          ? status.future
          : null,
    );
    await tester.tap(find.text('Check status'));
    await tester.pump();
    expect(
      work.gateway.sent('GET', '/api/sessions/s2/commands/$id'),
      hasLength(1),
    );
    expect(container.read(composerProvider('s2')).checking, isTrue);

    await _offlineAndRetry(tester, container, work);
    expect(container.read(composerProvider('s2')).uncertain?.commandId, id);
    expect(container.read(composerProvider('s2')).checking, isFalse);
    await tester.enterText(field, 'New draft after retry');
    await tester.pump();

    status.complete(apiError(404, 'not_found'));
    await tester.pumpAndSettle();
    final state = container.read(composerProvider('s2'));
    expect(state.uncertain?.commandId, id);
    expect(state.draft, 'New draft after retry');
    expect(state.checking, isFalse);

    work.gateway.json['GET /api/sessions/s2/commands/$id'] = (_) => {
      'command': {'id': id, 'sessionId': 's2', 'status': 'accepted'},
    };
    await tester.tap(find.text('Check status'));
    await tester.pumpAndSettle();
    final resolved = container.read(composerProvider('s2'));
    expect(resolved.uncertain, isNull);
    expect(resolved.draft, 'New draft after retry');
    expect(
      work.gateway.sent('GET', '/api/sessions/s2/commands/$id'),
      hasLength(2),
    );
    expect(
      work.gateway.sent('POST', '/api/sessions/s2/commands'),
      hasLength(1),
    );
  });

  appTest('an account switch clears transient state and ignores an old upload', (
    tester,
  ) async {
    final work = _Work(running: true);
    work.commandReply = (_) => throw const TransportException('dropped');
    final container = await _open(
      tester,
      work,
      overrides: [
        filePickerProvider.overrideWithValue(() async => _photoPick()),
      ],
    );
    await _stageComposer(tester, container);
    container.read(composerProvider('s2').notifier).setDraft('');
    await tester.pump();
    final upload = Completer<ApiResponse>();
    work.gateway.routes.add(
      (request) =>
          request.path == '/api/sessions/s2/uploads' ? upload.future : null,
    );
    // A new send cannot start yet: uncertain blocks it. Resolve the old
    // uncertain command first so the upload can begin on the old account.
    work.gateway.json['GET /api/sessions/s2/commands/'
            '${container.read(composerProvider('s2')).uncertain!.commandId}'] =
        (_) => {
          'command': {
            'id': container.read(composerProvider('s2')).uncertain!.commandId,
            'sessionId': 's2',
            'status': 'accepted',
          },
        };
    await tester.tap(find.text('Check status'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('composer-field')),
      'Old account upload',
    );
    await tester.pump();
    await tester.tap(find.byTooltip('Send'));
    await _waitForUpload(tester, work);
    expect(
      work.gateway.sent('POST', '/api/sessions/s2/commands'),
      hasLength(1),
    );
    container.read(composerProvider('s2').notifier).setDraft('');
    await tester.pump();

    work.gateway.capabilities = {
      ...capabilitiesJson(),
      'account': {'user': 'bob'},
    };
    await container.read(connectionProvider.notifier).start();
    await tester.pumpAndSettle();
    expect(container.read(connectionProvider).connection?.account, 'bob');
    final fresh = container.read(composerProvider('s2'));
    expect(fresh.attachments, isEmpty);
    expect(fresh.when, SendWhen.steer);
    expect(fresh.uncertain, isNull);
    expect(fresh.draft, isEmpty);
    expect(fresh.sending, isFalse);

    container
        .read(composerProvider('s2').notifier)
        .setDraft('New account draft');
    await tester.pump();
    upload.complete(
      reply(200, {
        'upload': {'id': 'old-upload-id'},
      }),
    );
    await tester.pumpAndSettle();
    final after = container.read(composerProvider('s2'));
    expect(after.draft, 'New account draft');
    expect(after.attachments, isEmpty);
    expect(after.uncertain, isNull);
    expect(
      work.gateway.sent('POST', '/api/sessions/s2/commands'),
      hasLength(1),
    );
  });

  appTest('a gateway change and unpair clear composer transient state', (
    tester,
  ) async {
    final work = _Work(running: true);
    work.commandReply = (_) => throw const TransportException('dropped');
    final container = await _open(
      tester,
      work,
      overrides: [
        filePickerProvider.overrideWithValue(() async => _photoPick()),
      ],
    );
    await _stageComposer(tester, container);
    container.read(composerProvider('s2').notifier).setDraft('');
    await tester.pump();
    final keep = container.listen(composerProvider('s2'), (_, _) {});

    final prefs = container.read(sharedPreferencesProvider);
    await prefs.setString(PrefKeys.gatewayUrl, 'https://other.test/');
    await container.read(connectionProvider.notifier).start();
    await tester.pumpAndSettle();
    expect(
      container.read(connectionProvider).connection?.gateway,
      Uri.parse('https://other.test/'),
    );
    var state = container.read(composerProvider('s2'));
    expect(state.draft, isEmpty);
    expect(state.when, SendWhen.steer);
    expect(state.attachments, isEmpty);
    expect(state.uncertain, isNull);
    expect(state.sending, isFalse);
    expect(state.checking, isFalse);

    container
        .read(composerProvider('s2').notifier)
        .addAttachments(_photoPick());
    container.read(composerProvider('s2').notifier).setWhen(SendWhen.followUp);
    await tester.pump();
    await container.read(connectionProvider.notifier).unpair();
    await tester.pumpAndSettle();
    expect(container.read(connectionProvider).phase, ConnectionPhase.unpaired);
    state = container.read(composerProvider('s2'));
    expect(state.draft, isEmpty);
    expect(state.when, SendWhen.steer);
    expect(state.attachments, isEmpty);
    expect(state.uncertain, isNull);
    expect(state.sending, isFalse);
    expect(state.checking, isFalse);
    keep.close();
  });
}
