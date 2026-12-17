import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/connection.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/work/composer/attachments.dart';
import 'package:pirc_app/src/work/composer/composer_controller.dart';
import 'package:pirc_client/pirc_client.dart';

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

AttachmentPick _photoPick() => AttachmentPick([
  PendingAttachment(
    id: 'pending-1',
    name: 'photo.png',
    mimeType: 'image/png',
    bytes: Uint8List.fromList([1, 2, 3]),
  ),
]);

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
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pumpAndSettle();
  expect(container.read(connectionProvider).phase, ConnectionPhase.online);
  expect(container.read(connectionProvider).restoringSession, isFalse);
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
              .widget<SegmentedButton<SendWhen>>(
                find.byType(SegmentedButton<SendWhen>),
              )
              .selected,
          {SendWhen.followUp},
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
