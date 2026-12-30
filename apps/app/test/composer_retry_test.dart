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
  double width = 1300,
  double height = 900,
}) => pumpApp(
  tester,
  gateway: work.gateway,
  width: width,
  height: height,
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
          expect(state.uncertain?.attachments.map((a) => a.name), [
            'submitted.png',
          ]);
        } else {
          expect(state.uncertain, isNull);
        }
        await tester.pump(draftWriteDelay);
        expect(
          container
              .read(sharedPreferencesProvider)
              .getString('${PrefKeys.draftPrefix}s2'),
          'Edited after dispatch',
        );
        expect(find.text('later.png'), findsOneWidget);
        expect(
          find.text('submitted.png'),
          uncertain ? findsOneWidget : findsNothing,
          reason: 'an uncertain entry keeps its attachment preview',
        );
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
        '  Newer edits  ',
      ),
      ('an empty draft', null, false, 'Maybe sent'),
    ]) {
      appTest('check status $label after retry keeps $draftLabel', (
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
        expect(state.checking, isFalse);
        expect(state.draft, expectedDraft);
        expect(
          state.attachments.map((a) => a.id),
          attachLater ? ['pending-1'] : isEmpty,
        );
        if (edit != null) {
          expect(state.draft, isNot(contains('Maybe sent')));
          expect(state.uncertainSends, hasLength(1));
          expect(state.uncertainSends.single.commandId, id);
          expect(state.uncertainSends.single.notSent, isTrue);
          expect(state.uncertainSends.single.text, 'Maybe sent');
          expect(find.text('Not sent'), findsOneWidget);
          final restore = tester.widget<TextButton>(
            find.byKey(ValueKey('restore-not-sent-$id')),
          );
          expect(restore.onPressed, isNull);
          expect(find.byKey(ValueKey('restore-blocked-$id')), findsOneWidget);
          expect(find.byKey(ValueKey('check-status-$id')), findsNothing);
        } else {
          expect(state.uncertain, isNull);
          expect(find.text('Not sent'), findsNothing);
        }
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
      final drafts = container.read(composerDraftsProvider);
      expect(drafts.text('s2')?.text ?? '', isEmpty);

      // The page is gone while "Check status" answers; no composer listener
      // is mounted to copy the recovered state back into the shared drafts.
      final keep = container.listen(composerProvider('s2'), (_, _) {});
      container.read(routerProvider).go('/work');
      await tester.pumpAndSettle();
      expect(field, findsNothing);
      work.gateway.json['GET /api/sessions/s2/commands/$id'] = (_) =>
          apiError(404, 'not_found');
      await container.read(composerProvider('s2').notifier).checkStatus(id);
      await tester.pump();
      expect(drafts.text('s2')?.text, 'Maybe sent');
      expect(
        container
            .read(sharedPreferencesProvider)
            .getString('${PrefKeys.draftPrefix}s2'),
        'Maybe sent',
      );
      keep.close();
      await tester.pump();

      container.read(routerProvider).go('/work?open=s2');
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(field).controller!.text, 'Maybe sent');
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
    expect(state.uncertainSends, hasLength(1));
    expect(state.uncertainSends.single.commandId, id);
    expect(state.uncertainSends.single.notSent, isTrue);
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
    final first = notifier.checkStatus(id);
    final second = notifier.checkStatus(id);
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

  appTest(
    'an unknown delivery keeps its entry while a separate message sends new '
    'text and attachments only',
    (tester) async {
      final work = _Work();
      final picks = [_pick('old-1', 'old.png'), _pick('new-2', 'new.png')];
      final container = await _open(
        tester,
        work,
        overrides: [
          filePickerProvider.overrideWithValue(() async => picks.removeAt(0)),
        ],
      );
      var uploads = 0;
      work.gateway.json['POST /api/sessions/s2/uploads'] = (_) => {
        'upload': {'id': 'upload-${++uploads}'},
      };
      work.commandReply = (_) => throw const TransportException('dropped');
      final field = find.byKey(const Key('composer-field'));
      await tester.enterText(field, 'Old message');
      await tester.pump();
      await tester.tap(find.byTooltip('Attach files'));
      await tester.pumpAndSettle();
      expect(find.text('old.png'), findsOneWidget);
      await tester.tap(find.byTooltip('Send'));
      await tester.pumpAndSettle();
      var state = container.read(composerProvider('s2'));
      expect(state.uncertainSends, hasLength(1));
      final oldId = state.uncertainSends.single.commandId;
      expect(state.uncertainSends.single.text, 'Old message');
      expect(state.uncertainSends.single.attachments.map((a) => a.name), [
        'old.png',
      ]);
      expect(state.draft, isEmpty);
      expect(state.attachments, isEmpty);
      expect(find.text('Not sure it arrived'), findsOneWidget);
      expect(find.text('Old message'), findsOneWidget);
      expect(find.text('old.png'), findsOneWidget);
      expect(find.textContaining(oldId), findsNothing);
      expect(work.payloads, [
        {
          'type': 'prompt',
          'message': 'Old message',
          'uploadIds': ['upload-1'],
        },
      ]);

      work.commandReply = null;
      await tester.enterText(field, 'New message');
      await tester.pump();
      await tester.tap(find.byTooltip('Attach files'));
      await tester.pumpAndSettle();
      expect(find.text('new.png'), findsOneWidget);
      expect(find.text('Not sure it arrived'), findsOneWidget);
      await tester.tap(find.byTooltip('Send'));
      await tester.pumpAndSettle();
      expect(
        work.gateway.sent('POST', '/api/sessions/s2/uploads'),
        hasLength(2),
      );
      expect(
        work.gateway.sent('POST', '/api/sessions/s2/commands'),
        hasLength(2),
      );
      expect(work.payloads.last, {
        'type': 'prompt',
        'message': 'New message',
        'uploadIds': ['upload-2'],
      });
      state = container.read(composerProvider('s2'));
      expect(state.draft, isEmpty);
      expect(state.attachments, isEmpty);
      expect(state.uncertainSends.map((send) => send.commandId), [oldId]);
      expect(find.text('Not sure it arrived'), findsOneWidget);
      expect(find.text('Old message'), findsOneWidget);
      expect(find.text('old.png'), findsOneWidget);
      expect(find.textContaining(oldId), findsNothing);
      expect(find.byKey(ValueKey('check-status-$oldId')), findsOneWidget);
    },
  );

  appTest('an attachment-only pending entry previews its file names', (
    tester,
  ) async {
    final work = _Work();
    work.gateway.json['POST /api/sessions/s2/uploads'] = (_) => {
      'upload': {'id': 'upload-1'},
    };
    work.commandReply = (_) => throw const TransportException('dropped');
    final container = await _open(
      tester,
      work,
      overrides: [
        filePickerProvider.overrideWithValue(
          () async => _pick(
            'att-1',
            'a-very-long-attachment-name-that-identifies-the-message.pdf',
          ),
        ),
      ],
    );
    await tester.enterText(find.byKey(const Key('composer-field')), '   \n');
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Attach files'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Send'));
    await tester.pumpAndSettle();
    final state = container.read(composerProvider('s2'));
    expect(state.uncertainSends, hasLength(1));
    final send = state.uncertainSends.single;
    expect(send.text, '   \n');
    expect(send.attachments.single.name, contains('identifies-the-message'));
    expect(work.payloads.single['message'], '');
    expect(find.text('Not sure it arrived'), findsOneWidget);
    expect(
      find.byKey(ValueKey('pending-text-${send.commandId}')),
      findsNothing,
    );
    final preview = find.byKey(
      ValueKey('pending-attachments-${send.commandId}'),
    );
    expect(preview, findsOneWidget);
    expect(
      tester.widget<Text>(preview).data,
      'a-very-long-attachment-name-that-identifies-the-message.pdf',
    );
    expect(tester.widget<Text>(preview).maxLines, 1);
    expect(tester.widget<Text>(preview).overflow, TextOverflow.ellipsis);
    expect(find.textContaining(send.commandId), findsNothing);
  });

  appTest('not received restores the original text and attachment only into an '
      'empty draft', (tester) async {
    final work = _Work();
    work.gateway.json['POST /api/sessions/s2/uploads'] = (_) => {
      'upload': {'id': 'upload-1'},
    };
    work.commandReply = (_) => throw const TransportException('dropped');
    final container = await _open(
      tester,
      work,
      overrides: [
        filePickerProvider.overrideWithValue(
          () async => _pick('old-1', 'report.pdf'),
        ),
      ],
    );
    final field = find.byKey(const Key('composer-field'));
    const originalDraft = '\n  Maybe sent with file\n';
    await tester.enterText(field, originalDraft);
    await tester.pump();
    await tester.tap(find.byTooltip('Attach files'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Send'));
    await tester.pumpAndSettle();
    final id = container.read(composerProvider('s2')).uncertain!.commandId;
    expect(
      container.read(composerProvider('s2')).uncertain!.text,
      originalDraft,
    );
    expect(work.payloads.single['message'], 'Maybe sent with file');
    work.gateway.json['GET /api/sessions/s2/commands/$id'] = (_) =>
        apiError(404, 'not_found');
    await tester.tap(find.byKey(ValueKey('check-status-$id')));
    await tester.pumpAndSettle();
    final state = container.read(composerProvider('s2'));
    expect(state.uncertainSends, isEmpty);
    expect(state.draft, originalDraft);
    expect(state.attachments.map((a) => a.name), ['report.pdf']);
    expect(find.text('report.pdf'), findsOneWidget);
    expect(find.text('Not sure it arrived'), findsNothing);
    expect(work.payloads, hasLength(1));
    expect(work.payloads.single['message'], 'Maybe sent with file');
  });

  appTest(
    'two unknown sends keep both receipts and check status stays tied to each id',
    (tester) async {
      final work = _Work();
      work.commandReply = (_) => throw const TransportException('dropped');
      final container = await _open(tester, work);
      final field = find.byKey(const Key('composer-field'));
      await tester.enterText(field, 'First unknown');
      await tester.pump();
      await tester.tap(find.byTooltip('Send'));
      await tester.pumpAndSettle();
      await tester.enterText(field, 'Second unknown');
      await tester.pump();
      await tester.tap(find.byTooltip('Send'));
      await tester.pumpAndSettle();
      final posts = work.gateway
          .sent('POST', '/api/sessions/s2/commands')
          .toList();
      expect(posts, hasLength(2));
      final firstId = (posts[0].json! as Map)['commandId'] as String;
      final secondId = (posts[1].json! as Map)['commandId'] as String;
      var state = container.read(composerProvider('s2'));
      expect(state.uncertainSends.map((send) => send.commandId), [
        firstId,
        secondId,
      ]);
      expect(state.uncertainSends.map((send) => send.text), [
        'First unknown',
        'Second unknown',
      ]);
      expect(find.text('Not sure it arrived'), findsNWidgets(2));
      expect(find.text('Check status'), findsNWidgets(2));
      await tester.enterText(field, 'Later draft');
      await tester.pump();

      work.gateway.json['GET /api/sessions/s2/commands/$firstId'] = (_) => {
        'command': {'id': firstId, 'sessionId': 's2', 'status': 'accepted'},
      };
      work.gateway.json['GET /api/sessions/s2/commands/$secondId'] = (_) =>
          apiError(404, 'not_found');
      await tester.tap(find.byKey(ValueKey('check-status-$firstId')));
      await tester.pumpAndSettle();
      expect(
        work.gateway.sent('GET', '/api/sessions/s2/commands/$firstId'),
        hasLength(1),
      );
      expect(
        work.gateway.sent('GET', '/api/sessions/s2/commands/$secondId'),
        isEmpty,
      );
      state = container.read(composerProvider('s2'));
      expect(state.uncertainSends.map((send) => send.commandId), [secondId]);
      expect(state.draft, 'Later draft');
      expect(find.text('Not sure it arrived'), findsOneWidget);
      expect(find.byKey(ValueKey('check-status-$secondId')), findsOneWidget);

      await tester.tap(find.byKey(ValueKey('check-status-$secondId')));
      await tester.pumpAndSettle();
      expect(
        work.gateway.sent('GET', '/api/sessions/s2/commands/$secondId'),
        hasLength(1),
      );
      expect(
        work.gateway.sent('POST', '/api/sessions/s2/commands'),
        hasLength(2),
      );
      state = container.read(composerProvider('s2'));
      expect(state.uncertainSends, hasLength(1));
      expect(state.uncertainSends.single.commandId, secondId);
      expect(state.uncertainSends.single.notSent, isTrue);
      expect(state.draft, 'Later draft');
      expect(find.text('Not sent'), findsOneWidget);
      expect(find.text('Not sure it arrived'), findsNothing);
      expect(find.byKey(ValueKey('check-status-$secondId')), findsNothing);
      final restore = tester.widget<TextButton>(
        find.byKey(ValueKey('restore-not-sent-$secondId')),
      );
      expect(restore.onPressed, isNull);
    },
  );

  appTest('many pending entries scroll inside a bounded area on a narrow short '
      'screen with the keyboard open', (tester) async {
    final work = _Work();
    work.gateway.json['POST /api/sessions/s2/uploads'] = (_) => {
      'upload': {'id': 'upload-1'},
    };
    work.commandReply = (_) => throw const TransportException('dropped');
    final container = await _open(
      tester,
      work,
      width: 320,
      height: 640,
      overrides: [
        filePickerProvider.overrideWithValue(
          () async => _pick(
            'att-9',
            'a-long-attachment-name-that-needs-truncation-on-a-phone.png',
          ),
        ),
      ],
    );
    tester.view.viewInsets = const FakeViewPadding(bottom: 220);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    final notifier = container.read(composerProvider('s2').notifier);
    for (var i = 0; i < 6; i++) {
      if (i == 0) {
        notifier.addAttachments(
          _pick(
            'att-$i',
            'a-long-attachment-name-that-needs-truncation-$i.png',
          ),
        );
        await tester.pump();
      }
      notifier.setDraft(
        'Pending message $i with enough words to wrap on a narrow screen',
      );
      await tester.pump();
      await notifier.send(runActive: false);
      await tester.pumpAndSettle();
    }
    final state = container.read(composerProvider('s2'));
    expect(state.uncertainSends, hasLength(6));
    expect(tester.takeException(), isNull);
    final pending = find.byKey(const ValueKey('composer-pending'));
    expect(pending, findsOneWidget);
    final available = 640.0 - 220.0;
    expect(
      tester.getSize(pending).height,
      lessThanOrEqualTo(available / 3 + 0.5),
    );
    final scrollable = find.descendant(
      of: find.byKey(const ValueKey('composer-pending-scroll')),
      matching: find.byType(Scrollable),
    );
    expect(scrollable, findsOneWidget);
    expect(
      tester.state<ScrollableState>(scrollable).position.maxScrollExtent,
      greaterThan(0),
    );
    final field = find.byKey(const Key('composer-field'));
    expect(field.hitTestable(), findsOneWidget);
    expect(tester.getRect(field).bottom, lessThanOrEqualTo(available + 0.5));
    await tester.enterText(field, 'Separate draft');
    await tester.pump();
    final send = find
        .ancestor(of: find.byTooltip('Send'), matching: find.byType(IconButton))
        .first;
    expect(tester.widget<IconButton>(send).onPressed, isNotNull);
    expect(tester.getRect(send).bottom, lessThanOrEqualTo(available + 0.5));
    expect(
      find.textContaining(state.uncertainSends.first.commandId),
      findsNothing,
    );
    final preview = find.byKey(
      ValueKey('pending-text-${state.uncertainSends.first.commandId}'),
    );
    expect(tester.widget<Text>(preview).maxLines, 2);
    expect(tester.widget<Text>(preview).overflow, TextOverflow.ellipsis);

    final firstId = state.uncertainSends.first.commandId;
    work.gateway.json['GET /api/sessions/s2/commands/$firstId'] = (_) => {
      'command': {'id': firstId, 'sessionId': 's2', 'status': 'rejected'},
    };
    await notifier.checkStatus(firstId);
    await tester.pumpAndSettle();
    final failed = container.read(composerProvider('s2'));
    expect(failed.uncertainSends.first.notSent, isTrue);
    expect(find.text('Not sent'), findsOneWidget);
    expect(
      tester
          .widget<TextButton>(find.byKey(ValueKey('restore-not-sent-$firstId')))
          .onPressed,
      isNull,
    );
    expect(
      tester
          .widget<TextButton>(find.byKey(ValueKey('remove-not-sent-$firstId')))
          .onPressed,
      isNotNull,
    );
    expect(find.byKey(ValueKey('restore-blocked-$firstId')), findsOneWidget);
    expect(tester.takeException(), isNull);
    expect(
      tester.getSize(pending).height,
      lessThanOrEqualTo(available / 3 + 0.5),
    );
    expect(field.hitTestable(), findsOneWidget);
    expect(tester.widget<IconButton>(send).onPressed, isNotNull);
    expect(tester.getRect(send).bottom, lessThanOrEqualTo(available + 0.5));
  });

  appTest(
    'pending entries survive leaving and reopening Work and settle by their '
    'original id',
    (tester) async {
      final work = _Work();
      work.gateway.json['POST /api/sessions/s2/uploads'] = (_) => {
        'upload': {
          'id':
              'upload-${work.gateway.sent('POST', '/api/sessions/s2/uploads').length}',
        },
      };
      work.commandReply = (_) => throw const TransportException('dropped');
      final picks = [_pick('p1', 'first.pdf'), _pick('p2', 'second.png')];
      final container = await _open(
        tester,
        work,
        overrides: [
          filePickerProvider.overrideWithValue(() async => picks.removeAt(0)),
        ],
      );
      final field = find.byKey(const Key('composer-field'));
      await tester.enterText(field, 'First pending');
      await tester.pump();
      await tester.tap(find.byTooltip('Attach files'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Send'));
      await tester.pumpAndSettle();
      var state = container.read(composerProvider('s2'));
      final firstId = state.uncertainSends.single.commandId;
      expect(state.uncertainSends.single.attachments.map((a) => a.name), [
        'first.pdf',
      ]);

      await tester.tap(find.byTooltip('Attach files'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Send'));
      await tester.pumpAndSettle();
      state = container.read(composerProvider('s2'));
      final secondId = state.uncertainSends.last.commandId;
      expect(state.uncertainSends, hasLength(2));
      expect(state.uncertainSends.last.text, isEmpty);
      expect(state.uncertainSends.last.attachments.map((a) => a.name), [
        'second.png',
      ]);
      expect(
        work.gateway.sent('POST', '/api/sessions/s2/commands'),
        hasLength(2),
      );

      container.read(routerProvider).go('/work');
      await tester.pumpAndSettle();
      expect(field, findsNothing);
      expect(container.read(composerProvider('s2').exists), isFalse);
      container.read(routerProvider).go('/work?open=s2');
      await tester.pumpAndSettle();
      state = container.read(composerProvider('s2'));
      expect(state.uncertainSends.map((send) => send.commandId), [
        firstId,
        secondId,
      ]);
      expect(find.text('First pending'), findsOneWidget);
      expect(find.text('first.pdf'), findsOneWidget);
      expect(find.text('second.png'), findsOneWidget);
      expect(find.text('Check status'), findsNWidgets(2));

      work.gateway.json['GET /api/sessions/s2/commands/$firstId'] = (_) => {
        'command': {'id': firstId, 'sessionId': 's2', 'status': 'accepted'},
      };
      await tester.tap(find.byKey(ValueKey('check-status-$firstId')));
      await tester.pumpAndSettle();
      expect(
        work.gateway.sent('GET', '/api/sessions/s2/commands/$firstId'),
        hasLength(1),
      );
      expect(
        work.gateway.sent('POST', '/api/sessions/s2/commands'),
        hasLength(2),
      );
      state = container.read(composerProvider('s2'));
      expect(state.uncertainSends.map((send) => send.commandId), [secondId]);

      container.read(routerProvider).go('/work');
      await tester.pumpAndSettle();
      container.read(routerProvider).go('/work?open=s2');
      await tester.pumpAndSettle();
      state = container.read(composerProvider('s2'));
      expect(state.uncertainSends.map((send) => send.commandId), [secondId]);
      expect(find.text('First pending'), findsNothing);
      expect(find.byKey(ValueKey('check-status-$firstId')), findsNothing);

      work.gateway.json['GET /api/sessions/s2/commands/$secondId'] = (_) => {
        'command': {'id': secondId, 'sessionId': 's2', 'status': 'accepted'},
      };
      await tester.tap(find.byKey(ValueKey('check-status-$secondId')));
      await tester.pumpAndSettle();
      expect(
        work.gateway.sent('GET', '/api/sessions/s2/commands/$secondId'),
        hasLength(1),
      );
      state = container.read(composerProvider('s2'));
      expect(state.uncertainSends, isEmpty);
      container.read(routerProvider).go('/work');
      await tester.pumpAndSettle();
      container.read(routerProvider).go('/work?open=s2');
      await tester.pumpAndSettle();
      expect(container.read(composerProvider('s2')).uncertainSends, isEmpty);
      expect(find.text('Not sure it arrived'), findsNothing);
      expect(
        work.gateway.sent('POST', '/api/sessions/s2/commands'),
        hasLength(2),
      );
    },
  );

  appTest(
    'an in-flight dispatched send survives navigating away and back without '
    'a second POST and saves its unknown entry',
    (tester) async {
      final work = _Work();
      final container = await _open(tester, work);
      final field = find.byKey(const Key('composer-field'));
      await tester.enterText(field, 'Held across navigation');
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

      container.read(routerProvider).go('/work');
      await tester.pumpAndSettle();
      expect(field, findsNothing);
      expect(container.read(composerProvider('s2').exists), isTrue);
      container.read(routerProvider).go('/work?open=s2');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      var state = container.read(composerProvider('s2'));
      expect(state.sending, isTrue);
      expect(
        tester.widget<TextField>(field).controller!.text,
        'Held across navigation',
      );
      await tester.tap(find.byTooltip('Send'), warnIfMissed: false);
      await tester.pump();
      expect(
        work.gateway.sent('POST', '/api/sessions/s2/commands'),
        hasLength(1),
      );

      container.read(routerProvider).go('/work');
      await tester.pumpAndSettle();
      post.completeError(const TransportException('dropped'));
      await tester.pumpAndSettle();
      container.read(routerProvider).go('/work?open=s2');
      await tester.pumpAndSettle();
      state = container.read(composerProvider('s2'));
      expect(state.sending, isFalse);
      expect(state.draft, isEmpty);
      expect(state.uncertainSends.single.commandId, postedId);
      expect(find.text('Held across navigation'), findsOneWidget);
      expect(
        work.gateway.sent('POST', '/api/sessions/s2/commands'),
        hasLength(1),
      );

      work.gateway.json['GET /api/sessions/s2/commands/$postedId'] = (_) => {
        'command': {'id': postedId, 'sessionId': 's2', 'status': 'accepted'},
      };
      await tester.tap(find.byKey(ValueKey('check-status-$postedId')));
      await tester.pumpAndSettle();
      state = container.read(composerProvider('s2'));
      expect(state.uncertainSends, isEmpty);
      expect(
        work.gateway.sent('GET', '/api/sessions/s2/commands/$postedId'),
        hasLength(1),
      );
      expect(
        work.gateway.sent('POST', '/api/sessions/s2/commands'),
        hasLength(1),
      );
    },
  );

  appTest(
    'an accepted in-flight send completed while away is not resurrected on '
    'return',
    (tester) async {
      final work = _Work();
      final container = await _open(tester, work);
      final field = find.byKey(const Key('composer-field'));
      await tester.enterText(field, 'Accepted while away');
      await tester.pump();
      String? postedId;
      final post = _delayCommandPost(work, onId: (id) => postedId = id);
      await tester.tap(find.byTooltip('Send'));
      await _waitForCommandPost(tester, work);
      expect(postedId, isNotNull);

      container.read(routerProvider).go('/work');
      await tester.pumpAndSettle();
      expect(container.read(composerProvider('s2').exists), isTrue);
      post.complete(
        reply(202, {
          'command': {'id': postedId, 'sessionId': 's2', 'status': 'accepted'},
        }),
      );
      await tester.pumpAndSettle();
      container.read(routerProvider).go('/work?open=s2');
      await tester.pumpAndSettle();
      final state = container.read(composerProvider('s2'));
      expect(state.draft, isEmpty);
      expect(state.uncertainSends, isEmpty);
      expect(state.sending, isFalse);
      expect(tester.widget<TextField>(field).controller!.text, isEmpty);
      expect(find.text('Not sure it arrived'), findsNothing);
      expect(find.text('Accepted while away'), findsNothing);
      expect(
        work.gateway.sent('POST', '/api/sessions/s2/commands'),
        hasLength(1),
      );
    },
  );

  appTest(
    'a failed entry stays not sent for an identical draft and restores its '
    'text and attachments only by its id',
    (tester) async {
      final work = _Work();
      work.gateway.json['POST /api/sessions/s2/uploads'] = (_) => {
        'upload': {'id': 'upload-1'},
      };
      work.commandReply = (_) => throw const TransportException('dropped');
      final container = await _open(
        tester,
        work,
        overrides: [
          filePickerProvider.overrideWithValue(
            () async => _pick('old-1', 'report.pdf'),
          ),
        ],
      );
      final field = find.byKey(const Key('composer-field'));
      await tester.enterText(field, 'Other pending');
      await tester.pump();
      await tester.tap(find.byTooltip('Send'));
      await tester.pumpAndSettle();
      final otherId = container
          .read(composerProvider('s2'))
          .uncertainSends
          .single
          .commandId;

      const originalDraft = '\n  Original text\n';
      await tester.enterText(field, originalDraft);
      await tester.pump();
      await tester.tap(find.byTooltip('Attach files'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Send'));
      await tester.pumpAndSettle();
      expect(work.payloads, hasLength(2));
      expect(work.payloads.last['message'], 'Original text');
      final id = container
          .read(composerProvider('s2'))
          .uncertainSends
          .last
          .commandId;
      await tester.enterText(field, originalDraft);
      await tester.pump();

      work.gateway.json['GET /api/sessions/s2/commands/$id'] = (_) => {
        'command': {'id': id, 'sessionId': 's2', 'status': 'rejected'},
      };
      await tester.tap(find.byKey(ValueKey('check-status-$id')));
      await tester.pumpAndSettle();
      var state = container.read(composerProvider('s2'));
      expect(state.uncertainSends.map((send) => send.commandId), [otherId, id]);
      final failed = state.uncertainSends.last;
      expect(failed.notSent, isTrue);
      expect(failed.text, originalDraft);
      expect(failed.attachments.map((a) => a.name), ['report.pdf']);
      expect(state.draft, originalDraft);
      expect(state.attachments, isEmpty);
      expect(state.error, 'rejected');
      expect(work.payloads, hasLength(2));
      expect(work.payloads.last['message'], 'Original text');
      expect(find.text('Not sent'), findsOneWidget);
      expect(find.byKey(ValueKey('check-status-$id')), findsNothing);
      expect(find.byKey(ValueKey('check-status-$otherId')), findsOneWidget);
      expect(
        tester
            .widget<TextButton>(find.byKey(ValueKey('restore-not-sent-$id')))
            .onPressed,
        isNull,
      );
      expect(find.byKey(ValueKey('restore-blocked-$id')), findsOneWidget);

      await tester.enterText(field, '');
      await tester.pumpAndSettle();
      expect(find.byKey(ValueKey('restore-blocked-$id')), findsNothing);
      expect(
        tester
            .widget<TextButton>(find.byKey(ValueKey('restore-not-sent-$id')))
            .onPressed,
        isNotNull,
      );
      await tester.enterText(field, 'Occupied again');
      await tester.pump();
      expect(find.byKey(ValueKey('restore-blocked-$id')), findsOneWidget);
      expect(
        tester
            .widget<TextButton>(find.byKey(ValueKey('restore-not-sent-$id')))
            .onPressed,
        isNull,
      );
      await tester.enterText(field, '');
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextButton>(find.byKey(ValueKey('restore-not-sent-$id')))
            .onPressed,
        isNotNull,
      );
      final notifier = container.read(composerProvider('s2').notifier);
      notifier.addAttachments(_pick('later-1', 'later.png'));
      await tester.pump();
      expect(find.byKey(ValueKey('restore-blocked-$id')), findsOneWidget);
      expect(
        tester
            .widget<TextButton>(find.byKey(ValueKey('restore-not-sent-$id')))
            .onPressed,
        isNull,
      );
      notifier.removeAttachment('later-1');
      await tester.pump();
      expect(find.byKey(ValueKey('restore-blocked-$id')), findsNothing);
      expect(
        tester
            .widget<TextButton>(find.byKey(ValueKey('restore-not-sent-$id')))
            .onPressed,
        isNotNull,
      );
      await tester.tap(find.byKey(ValueKey('restore-not-sent-$id')));
      await tester.pumpAndSettle();
      state = container.read(composerProvider('s2'));
      expect(state.uncertainSends.map((send) => send.commandId), [otherId]);
      expect(state.draft, originalDraft);
      expect(state.attachments.map((a) => a.name), ['report.pdf']);
      expect(state.error, isNull);
      expect(find.text('Not sent'), findsNothing);
      expect(find.text('Not sure it arrived'), findsOneWidget);
      expect(work.payloads, hasLength(2));
      expect(work.payloads.last['message'], 'Original text');
      expect(
        work.gateway.sent('GET', '/api/sessions/s2/commands/$id'),
        hasLength(1),
      );
    },
  );

  appTest(
    'Remove drops only its failed entry and keeps unknown entries check-only '
    'across reopening',
    (tester) async {
      final work = _Work();
      work.commandReply = (_) => throw const TransportException('dropped');
      final container = await _open(tester, work);
      final field = find.byKey(const Key('composer-field'));
      await tester.enterText(field, 'Keep unknown');
      await tester.pump();
      await tester.tap(find.byTooltip('Send'));
      await tester.pumpAndSettle();
      final keepId = container
          .read(composerProvider('s2'))
          .uncertainSends
          .single
          .commandId;
      await tester.enterText(field, 'Failed item');
      await tester.pump();
      await tester.tap(find.byTooltip('Send'));
      await tester.pumpAndSettle();
      final failedId = container
          .read(composerProvider('s2'))
          .uncertainSends
          .last
          .commandId;
      await tester.enterText(field, 'Draft stays');
      await tester.pump();
      work.gateway.json['GET /api/sessions/s2/commands/$failedId'] = (_) => {
        'command': {'id': failedId, 'sessionId': 's2', 'status': 'rejected'},
      };
      await tester.tap(find.byKey(ValueKey('check-status-$failedId')));
      await tester.pumpAndSettle();
      var state = container.read(composerProvider('s2'));
      expect(state.uncertainSends.map((send) => send.commandId), [
        keepId,
        failedId,
      ]);
      expect(state.uncertainSends.last.notSent, isTrue);
      expect(find.text('Not sure it arrived'), findsOneWidget);
      expect(find.text('Not sent'), findsOneWidget);
      expect(find.byKey(ValueKey('check-status-$keepId')), findsOneWidget);
      expect(find.byKey(ValueKey('check-status-$failedId')), findsNothing);

      await container
          .read(composerProvider('s2').notifier)
          .checkStatus(failedId);
      await tester.pump();
      expect(
        work.gateway.sent('GET', '/api/sessions/s2/commands/$failedId'),
        hasLength(1),
      );
      await tester.tap(find.byKey(ValueKey('remove-not-sent-$failedId')));
      await tester.pumpAndSettle();
      state = container.read(composerProvider('s2'));
      expect(state.uncertainSends.map((send) => send.commandId), [keepId]);
      expect(state.draft, 'Draft stays');
      expect(state.error, isNull);
      expect(work.payloads, hasLength(2));

      container.read(routerProvider).go('/work');
      await tester.pumpAndSettle();
      container.read(routerProvider).go('/work?open=s2');
      await tester.pumpAndSettle();
      state = container.read(composerProvider('s2'));
      expect(state.uncertainSends.map((send) => send.commandId), [keepId]);
      expect(find.text('Failed item'), findsNothing);
      expect(find.byKey(ValueKey('check-status-$keepId')), findsOneWidget);

      work.gateway.json['GET /api/sessions/s2/commands/$keepId'] = (_) => {
        'command': {'id': keepId, 'sessionId': 's2', 'status': 'accepted'},
      };
      await tester.tap(find.byKey(ValueKey('check-status-$keepId')));
      await tester.pumpAndSettle();
      state = container.read(composerProvider('s2'));
      expect(state.uncertainSends, isEmpty);
      expect(
        work.gateway.sent('POST', '/api/sessions/s2/commands'),
        hasLength(2),
      );
    },
  );

  appTest(
    'Restore stays disabled while another send is in progress even after its '
    'draft is cleared',
    (tester) async {
      final work = _Work();
      work.commandReply = (_) => throw const TransportException('dropped');
      final container = await _open(tester, work);
      final field = find.byKey(const Key('composer-field'));
      await tester.enterText(field, 'Original entry');
      await tester.pump();
      await tester.tap(find.byTooltip('Send'));
      await tester.pumpAndSettle();
      final id = container.read(composerProvider('s2')).uncertain!.commandId;
      await tester.enterText(field, 'Occupied draft');
      await tester.pump();
      work.gateway.json['GET /api/sessions/s2/commands/$id'] = (_) => {
        'command': {'id': id, 'sessionId': 's2', 'status': 'rejected'},
      };
      await tester.tap(find.byKey(ValueKey('check-status-$id')));
      await tester.pumpAndSettle();
      await tester.enterText(field, '');
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextButton>(find.byKey(ValueKey('restore-not-sent-$id')))
            .onPressed,
        isNotNull,
      );

      await tester.enterText(field, 'New message in flight');
      await tester.pump();
      String? postedId;
      final post = _delayCommandPost(work, onId: (value) => postedId = value);
      await tester.tap(find.byTooltip('Send'));
      await _waitForCommandPost(tester, work);
      expect(postedId, isNotNull);
      await tester.enterText(field, '');
      await tester.pump();
      final notifier = container.read(composerProvider('s2').notifier);
      expect(container.read(composerProvider('s2')).sending, isTrue);
      expect(notifier.restoreNotSent(id), isFalse);
      expect(notifier.canRestoreNotSent(id), isFalse);
      expect(
        tester
            .widget<TextButton>(find.byKey(ValueKey('restore-not-sent-$id')))
            .onPressed,
        isNull,
      );
      expect(find.byKey(ValueKey('restore-blocked-$id')), findsOneWidget);
      expect(
        container.read(composerProvider('s2')).uncertainSends,
        hasLength(1),
      );

      post.complete(
        reply(202, {
          'command': {'id': postedId, 'sessionId': 's2', 'status': 'accepted'},
        }),
      );
      await tester.pumpAndSettle();
      final done = container.read(composerProvider('s2'));
      expect(done.sending, isFalse);
      expect(done.draft, isEmpty);
      await tester.tap(find.byKey(ValueKey('restore-not-sent-$id')));
      await tester.pumpAndSettle();
      final restored = container.read(composerProvider('s2'));
      expect(restored.uncertainSends, isEmpty);
      expect(restored.draft, 'Original entry');
      expect(
        work.gateway.sent('POST', '/api/sessions/s2/commands'),
        hasLength(2),
      );
    },
  );

  for (final status in ['rejected', 'outcome_unknown']) {
    appTest('a duplicate $status receipt is classified by its stored status', (
      tester,
    ) async {
      final work = _Work();
      work.commandReply = (request) {
        final id = (request.json! as Map)['commandId'] as String;
        return reply(200, {
          'command': {'id': id, 'sessionId': 's2', 'status': status},
          'duplicate': true,
        });
      };
      final container = await _open(tester, work);
      final field = find.byKey(const Key('composer-field'));
      await tester.enterText(field, 'Duplicate message');
      await tester.pump();
      await tester.tap(find.byTooltip('Send'));
      await tester.pumpAndSettle();
      final state = container.read(composerProvider('s2'));
      expect(work.payloads, hasLength(1));
      if (status == 'outcome_unknown') {
        expect(state.draft, isEmpty);
        expect(state.uncertainSends, hasLength(1));
        expect(state.uncertainSends.single.text, 'Duplicate message');
        expect(find.text('Not sure it arrived'), findsOneWidget);
      } else {
        expect(state.draft, 'Duplicate message');
        expect(state.uncertainSends, isEmpty);
        expect(state.error, 'rejected');
        expect(find.text('The work refused this message.'), findsOneWidget);
      }
    });
  }

  appTest('a check status reply cannot touch a new account or its draft', (
    tester,
  ) async {
    final work = _Work();
    work.commandReply = (_) => throw const TransportException('dropped');
    final container = await _open(tester, work);
    final field = find.byKey(const Key('composer-field'));
    await tester.enterText(field, 'Old account unknown');
    await tester.pump();
    await tester.tap(find.byTooltip('Send'));
    await tester.pumpAndSettle();
    final id = container.read(composerProvider('s2')).uncertain!.commandId;
    final gate = Completer<ApiResponse>();
    work.gateway.routes.add(
      (request) =>
          request.path == '/api/sessions/s2/commands/$id' ? gate.future : null,
    );
    await tester.tap(find.byKey(ValueKey('check-status-$id')));
    await tester.pump();
    expect(
      work.gateway.sent('GET', '/api/sessions/s2/commands/$id'),
      hasLength(1),
    );
    expect(container.read(composerProvider('s2')).isChecking(id), isTrue);

    work.gateway.capabilities = {
      ...capabilitiesJson(),
      'account': {'user': 'bob'},
    };
    await container.read(connectionProvider.notifier).start();
    await tester.pumpAndSettle();
    await tester.enterText(field, 'New account draft');
    await tester.pump();
    gate.complete(
      reply(200, {
        'command': {'id': id, 'sessionId': 's2', 'status': 'accepted'},
      }),
    );
    await tester.pumpAndSettle();
    final state = container.read(composerProvider('s2'));
    expect(state.uncertainSends, isEmpty);
    expect(state.checking, isFalse);
    expect(state.draft, 'New account draft');
    expect(work.payloads, hasLength(1));
  });

  appTest(
    'an account switch clears transient state and ignores an old upload',
    (tester) async {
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
      // Another message starts while the old receipt is still uncertain; the
      // account switch drops both the pending receipt and the old upload.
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
      expect(fresh.uncertainSends, isEmpty);
      expect(fresh.draft, isEmpty);
      expect(fresh.sending, isFalse);
      expect(
        container.read(composerDraftsProvider).extra('s2', 'uncertainSends'),
        isNull,
      );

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
    },
  );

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
    expect(state.uncertainSends, isEmpty);
    expect(state.sending, isFalse);
    expect(state.checking, isFalse);
    expect(
      container.read(composerDraftsProvider).extra('s2', 'uncertainSends'),
      isNull,
    );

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
    expect(state.uncertainSends, isEmpty);
    expect(state.sending, isFalse);
    expect(state.checking, isFalse);
    expect(
      container.read(composerDraftsProvider).extra('s2', 'uncertainSends'),
      isNull,
    );
    keep.close();
  });
}
