// What the app records while it runs, what clears it, and that no text the
// user or the server wrote reaches the record or the export.
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/cache/snapshot_reads.dart';
import 'package:pirc_app/src/cache/snapshot_store.dart';
import 'package:pirc_app/src/connection/connection.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/diagnostics/diagnostic_event.dart';
import 'package:pirc_app/src/diagnostics/diagnostic_export.dart';
import 'package:pirc_app/src/diagnostics/diagnostics.dart';
import 'package:pirc_app/src/work/composer/attachments.dart';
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

List<Map<String, Object?>> _types(Diagnostics diagnostics, [String? type]) => [
  for (final event in diagnostics.record.events)
    if (type == null || event.type.wire == type) event.toJson(),
];

Diagnostics _of(ProviderContainer container) =>
    container.read(diagnosticsProvider);

void main() {
  appTest('records the start and each connection change once', (tester) async {
    final gateway = FakeGateway();
    final container = await pumpApp(tester, gateway: gateway);
    final diagnostics = _of(container);
    expect(_types(diagnostics, 'app_started'), hasLength(1));

    gateway.sendError = const TransportException('down');
    await container.read(connectionProvider.notifier).start();
    await tester.pump();
    // The retries that follow are not changes.
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(seconds: 25));
    }
    gateway.sendError = null;
    container.read(connectionProvider.notifier).retryNow();
    await tester.pumpAndSettle();

    final changes = _types(diagnostics, 'connection');
    expect(
      [for (final c in changes) c['state']],
      ['online', 'offline', 'online'],
    );
    expect(changes[1]['reason'], 'network');
    expect(changes[1]['requestId'], matches(RegExp(r'^[a-z0-9]{12}$')));
    expect(changes[2]['awayMs'], isA<int>());
    // The reconnect probe fails on a timer: not one line for each.
    final probes = _types(
      diagnostics,
      'request_failed',
    ).where((e) => e['route'] == '/api/capabilities').toList();
    expect(probes.length, lessThanOrEqualTo(3));
    await disposeApp(tester);
  });

  appTest('records going to the background and coming back', (tester) async {
    final container = await pumpApp(tester, gateway: FakeGateway());
    final diagnostics = _of(container);
    final binding = tester.binding;
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(_types(diagnostics, 'app_backgrounded'), hasLength(1));
    expect(_types(diagnostics, 'app_resumed'), hasLength(1));
    await disposeApp(tester);
  });

  appTest('unpairing clears it, on the device too', (tester) async {
    final storage = MemorySnapshotBackend();
    final container = await pumpApp(
      tester,
      gateway: FakeGateway(),
      overrides: [diagnosticStorageProvider.overrideWithValue(storage)],
    );
    final diagnostics = _of(container);
    diagnostics.add(
      DiagnosticEvent(
        DiagnosticType.commandSent,
        time: DateTime.now().millisecondsSinceEpoch,
        commandId: 'before',
      ),
    );
    await diagnostics.record.flush();
    expect(await storage.list(), isNotEmpty);

    await container.read(connectionProvider.notifier).unpair();
    await tester.pumpAndSettle();
    await diagnostics.record.flush();

    expect(_types(diagnostics, 'command_sent'), isEmpty);
    // Only what happened after is left: the app being unpaired.
    expect([for (final e in _types(diagnostics)) e['state']], ['unpaired']);
    await disposeApp(tester);
  });

  appTest('another account or Gateway clears it, a new start does not', (
    tester,
  ) async {
    final container = await pumpApp(tester, gateway: FakeGateway());
    final diagnostics = _of(container);
    diagnostics.add(
      DiagnosticEvent(
        DiagnosticType.commandSent,
        time: DateTime.now().millisecondsSinceEpoch,
        commandId: 'before',
      ),
    );
    final identity = container.read(snapshotIdentityProvider)!;
    await container.read(snapshotIdentityProvider.notifier).connected(identity);
    expect(_types(diagnostics, 'command_sent'), hasLength(1));
    await container
        .read(snapshotIdentityProvider.notifier)
        .connected(
          SnapshotScope(gateway: identity.gateway, account: 'another'),
        );
    expect(_types(diagnostics, 'command_sent'), isEmpty);
    await disposeApp(tester);
  });

  appTest('a shared computer keeps it in memory for the session', (
    tester,
  ) async {
    final storage = MemorySnapshotBackend();
    await storage.write(
      'events/old',
      utf8.encode(
        '${jsonEncode({'time': DateTime.now().millisecondsSinceEpoch, 'type': 'app_started'})}\n',
      ),
      usedAt: 0,
    );
    final container = await pumpApp(
      tester,
      gateway: FakeGateway(),
      web: true,
      saved: Saved(prefs: {PrefKeys.sharedComputer: true}),
      overrides: [diagnosticStorageProvider.overrideWithValue(storage)],
    );
    final diagnostics = _of(container);
    await diagnostics.record.flush();
    expect(await storage.list(), isEmpty);
    expect(_types(diagnostics, 'app_started'), hasLength(1));
    await disposeApp(tester);
  });

  appTest('no written text reaches the record or the export', (tester) async {
    final storage = MemorySnapshotBackend();
    final gateway = FakeGateway();
    final session = FixtureSession('joined-mid-stream.json');
    final snapshot = session.snapshot;
    (snapshot['session']! as Map)['binding'] = _binding;
    snapshot['agent'] = {
      'model': {'provider': 'anthropic', 'id': 'opus'},
      'thinkingLevel': 'medium',
    };
    snapshot['queue'] = {'steering': <String>[], 'followUp': <String>[]};
    session.lease = null;
    session.install(gateway);
    gateway.json['POST /api/sessions/s2/uploads'] = (_) => apiError(
      500,
      'MARKERcode',
      'MARKER server message about MARKER-file.png',
    );
    gateway.json['POST /api/sessions/s2/commands'] = (_) =>
        apiError(500, 'internal', 'MARKER server message');

    final container = await pumpApp(
      tester,
      gateway: gateway,
      location: '/work?open=s2',
      saved: Saved(
        prefs: {PrefKeys.gatewayUrl: 'https://MARKER-gateway.test/'},
        secrets: {deviceTokenKey: 'MARKER-token'},
      ),
      overrides: [
        diagnosticStorageProvider.overrideWithValue(storage),
        filePickerProvider.overrideWithValue(
          () async => AttachmentPick([
            PendingAttachment(
              id: 'p1',
              name: 'MARKER-file.png',
              mimeType: 'image/png',
              bytes: Uint8List.fromList([1, 2, 3]),
            ),
          ]),
        ),
      ],
    );
    final diagnostics = _of(container);

    // A message with an attachment whose upload the server refuses.
    final field = find.byKey(const Key('composer-field'));
    await tester.enterText(field, 'MARKER message');
    await tester.pump();
    await tester.tap(find.byTooltip('Attach files'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Send'));
    await tester.pumpAndSettle();
    // A message without one, refused too.
    await tester.tap(find.byTooltip('Remove MARKER-file.png'));
    await tester.pumpAndSettle();
    await tester.enterText(field, 'MARKER second message');
    await tester.pump();
    await tester.tap(find.byTooltip('Send'));
    await tester.pumpAndSettle();
    // A draft that stays unsent.
    await tester.enterText(field, 'MARKER draft');
    await tester.pump();

    final api = container.read(connectionProvider).connection!.api;
    await expectLater(
      api.get('/api/MARKER-account/files', query: {'q': 'MARKER query'}),
      throwsA(isA<ApiError>()),
    );
    diagnostics.uncaught(
      StateError('MARKER exception message'),
      StackTrace.fromString(
        'MARKER exception message\n'
        '#0      main (package:pirc_app/main.dart:1:2)\n'
        '#1      main (file:///Users/MARKER/x.dart:1:2)',
      ),
      DiagnosticSource.platform,
    );
    diagnostics.uncaught(
      'MARKER thrown string',
      StackTrace.current,
      DiagnosticSource.flutter,
    );
    await diagnostics.record.flush();

    final stored = [
      for (final info in await storage.list())
        utf8.decode((await storage.read(info.id))!),
    ].join();
    final export = utf8.decode(
      (await container.read(diagnosticExportProvider)()).bytes,
    );
    for (final text in [stored, export]) {
      expect(text.toLowerCase(), isNot(contains('marker')));
    }
    // And the record did see all of that.
    expect(
      _types(diagnostics, 'request_failed').map((e) => e['route']),
      containsAll([
        '/api/sessions/:id/uploads',
        '/api/sessions/:id/commands',
        '/api/:id/files',
      ]),
    );
    expect(_types(diagnostics, 'command_ended'), isNotEmpty);
    expect(_types(diagnostics, 'uncaught_error'), hasLength(2));
    await disposeApp(tester);
  });

  appTest('the export says what made it', (tester) async {
    final container = await pumpApp(tester, gateway: FakeGateway());
    final export = await container.read(diagnosticExportProvider)();
    expect(
      export.name,
      matches(RegExp(r'^pirc-diagnostics-\d{8}-\d{6}\.jsonl$')),
    );
    final lines = const LineSplitter().convert(utf8.decode(export.bytes));
    final header = jsonDecode(lines.first) as Map;
    expect(header.keys, [
      'type',
      'format',
      'appVersion',
      'build',
      'platform',
      'osVersion',
      'gatewayVersion',
      'apiVersion',
      'timeZoneOffsetMinutes',
      'exportedAt',
    ]);
    expect(header['apiVersion'], apiVersion);
    for (final line in lines.skip(1)) {
      expect((jsonDecode(line) as Map)['time'], isA<int>());
    }
    await disposeApp(tester);
  });
}
