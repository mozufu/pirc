import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/cache/snapshot_reads.dart';
import 'package:pirc_app/src/composer/composer_drafts.dart';
import 'package:pirc_app/src/connection/connection.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/router.dart';
import 'package:pirc_app/src/work/new_conversation/first_send_controller.dart';
import 'package:pirc_client/pirc_client.dart';

import 'support/chat_fixtures.dart';
import 'support/first_send.dart';
import 'support/harness.dart';
import 'support/session_fixture.dart';

const _canary = 'draft canary';
const _journal =
    '{"operationId":"op-legacy","workspaceId":"ws",'
    '"message":"first send canary"}';

class _SwitchGateway extends FakeGateway {
  bool refuse = false;

  @override
  Future<ApiResponse> answer(ApiRequest request) async {
    if (refuse &&
        request.method == 'GET' &&
        request.path == '/api/capabilities') {
      requests.add(request);
      return apiError(401, 'unauthenticated');
    }
    return super.answer(request);
  }
}

/// A Gateway that keeps the first prepare request open until [release].
class _HeldFirstSendGateway extends FakeGateway {
  final started = Completer<void>();
  final release = Completer<void>();
  bool _held = false;

  @override
  Future<ApiResponse> answer(ApiRequest request) async {
    if (!_held &&
        request.method == 'POST' &&
        request.path == '/api/conversation-submissions/prepare') {
      _held = true;
      started.complete();
      await release.future;
    }
    return super.answer(request);
  }
}

FakeGateway _installWork(FakeGateway gateway) {
  ConversationFixture().install(gateway);
  FixtureSession('joined-mid-stream.json').install(gateway);
  gateway.json['GET /api/models'] = (_) => {'models': <Object?>[]};
  gateway.json['GET /api/nodes'] = (_) => {
    'nodes': [
      {'id': 'laptop', 'workspaces': <Object?>[]},
    ],
  };
  gateway.json['GET /api/workspaces'] = (_) => {
    'workspaces': [
      {'id': 'laptop:pirc', 'hostId': 'h', 'displayName': 'Draft project'},
    ],
  };
  return gateway;
}

FakeGateway _workGateway() => _installWork(_SwitchGateway());

Future<ProviderContainer> _open(
  WidgetTester tester,
  String location, {
  bool shared = false,
  bool web = true,
  FakeGateway? gateway,
  Map<String, Object> prefs = const {},
  bool settle = true,
}) => pumpApp(
  tester,
  gateway: gateway ?? _workGateway(),
  web: web,
  location: location,
  reduceMotion: true,
  settle: settle,
  saved: Saved(prefs: {if (shared) PrefKeys.sharedComputer: true, ...prefs}),
);

Future<void> _type(WidgetTester tester, Finder field, String text) async {
  await tester.tap(field);
  await tester.pumpAndSettle();
  await tester.enterText(field, text);
  await tester.pumpAndSettle();
}

Set<String> _storedDraftKeys(ProviderContainer container) => container
    .read(sharedPreferencesProvider)
    .getKeys()
    .where(isStoredDraftKey)
    .toSet();

final _workField = find.byKey(const Key('composer-field'));
final _newField = find.byKey(const Key('new-conversation-field'));
final _sharedSwitch = find.byKey(const ValueKey('shared-computer'));

Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() condition, {
  int max = 40,
}) async {
  for (var i = 0; i < max && !condition(); i++) {
    await tester.pump(const Duration(milliseconds: 10));
  }
}

void main() {
  group('shared computer', () {
    appTest(
      'startup deletes legacy saved drafts and journal, restores neither, '
      'and keeps new and Work drafts in memory only',
      (tester) async {
        final gateway = _workGateway();
        final container = await _open(
          tester,
          '/work?open=new',
          shared: true,
          gateway: gateway,
          prefs: {
            PrefKeys.language: 'en',
            '${PrefKeys.draftPrefix}new': 'old new $_canary',
            '${PrefKeys.draftPrefix}s2': 'old work $_canary',
            '${PrefKeys.draftPrefix}legacy-session': 'old legacy $_canary',
            PrefKeys.firstSendJournal: _journal,
          },
        );
        final prefs = container.read(sharedPreferencesProvider);
        expect(_storedDraftKeys(container), isEmpty);
        expect(prefs.getString(PrefKeys.language), 'en');
        expect(tester.widget<TextField>(_newField).controller!.text, isEmpty);
        expect(
          gateway.requests.where(
            (request) => request.path.endsWith('/op-legacy/receipt'),
          ),
          isEmpty,
        );

        await _type(tester, _newField, 'new $_canary');
        expect(
          tester.widget<TextField>(_newField).controller!.text,
          'new $_canary',
        );
        expect(_storedDraftKeys(container), isEmpty);

        container.read(routerProvider).go('/work?open=s2');
        await tester.pumpAndSettle();
        expect(tester.widget<TextField>(_workField).controller!.text, isEmpty);
        await _type(tester, _workField, 'work $_canary');
        expect(
          tester.widget<TextField>(_workField).controller!.text,
          'work $_canary',
        );
        expect(_storedDraftKeys(container), isEmpty);
        final drafts = container.read(composerDraftsProvider);
        expect(drafts.text('new')?.text, 'new $_canary');
        expect(drafts.text('s2')?.text, 'work $_canary');
      },
    );

    appTest(
      'turning it on purges saved drafts at once and keeps current new and '
      'Work drafts in memory',
      (tester) async {
        final container = await _open(
          tester,
          '/work?open=new',
          prefs: {
            PrefKeys.language: 'en',
            '${PrefKeys.draftPrefix}legacy-session': 'old $_canary',
            PrefKeys.firstSendJournal: _journal,
          },
        );
        await _type(tester, _newField, 'new $_canary');
        container.read(routerProvider).go('/work?open=s2');
        await tester.pumpAndSettle();
        await _type(tester, _workField, 'work $_canary');
        await tester.pump(draftWriteDelay);
        expect(
          container
              .read(sharedPreferencesProvider)
              .getString('${PrefKeys.draftPrefix}new'),
          'new $_canary',
        );
        expect(
          container
              .read(sharedPreferencesProvider)
              .getString('${PrefKeys.draftPrefix}s2'),
          'work $_canary',
        );

        container.read(routerProvider).go('/settings/account');
        await tester.pumpAndSettle();
        await tester.tap(_sharedSwitch);
        await tester.pumpAndSettle();
        expect(container.read(sharedComputerProvider), isTrue);
        expect(_storedDraftKeys(container), isEmpty);
        expect(
          container
              .read(sharedPreferencesProvider)
              .getString(PrefKeys.language),
          'en',
        );

        final drafts = container.read(composerDraftsProvider);
        expect(drafts.text('new')?.text, 'new $_canary');
        expect(drafts.text('s2')?.text, 'work $_canary');

        container.read(routerProvider).go('/work?open=new');
        await tester.pumpAndSettle();
        expect(
          tester.widget<TextField>(_newField).controller!.text,
          'new $_canary',
        );
        container.read(routerProvider).go('/work?open=s2');
        await tester.pumpAndSettle();
        expect(
          tester.widget<TextField>(_workField).controller!.text,
          'work $_canary',
        );
        expect(_storedDraftKeys(container), isEmpty);
      },
    );

    appTest('a first message stays in memory without persisting its journal', (
      tester,
    ) async {
      final gateway = FakeGateway();
      final submissions = FakeSubmissions(gateway);
      submissions.faults['prepare'] = (_) =>
          apiError(503, 'node_offline', 'The host is offline');
      final container = await _open(
        tester,
        '/work?open=new',
        shared: true,
        gateway: gateway,
      );
      await pickWorkspace(tester);
      await sendDraft(tester, _canary);
      expect(find.text('Not sent.'), findsOneWidget);
      expect(container.read(firstSendProvider).phase, FirstSendPhase.notSent);
      expect(container.read(firstSendProvider).message, _canary);
      expect(_storedDraftKeys(container), isEmpty);
    });
  });

  group('Web identity', () {
    appTest('a transient offline retry keeps persisted and in-memory drafts', (
      tester,
    ) async {
      final gateway = _SwitchGateway();
      _installWork(gateway);
      final container = await _open(
        tester,
        '/work?open=s2',
        gateway: gateway,
        prefs: {
          '${PrefKeys.draftPrefix}other': 'other $_canary',
          PrefKeys.firstSendJournal: _journal,
        },
      );
      await _type(tester, _workField, 'retry $_canary');
      await tester.pump(draftWriteDelay);
      gateway.sendError = const TransportException('down');
      await container.read(connectionProvider.notifier).start();
      await tester.pump();
      expect(container.read(connectionProvider).phase, ConnectionPhase.offline);
      expect(
        container
            .read(sharedPreferencesProvider)
            .getString('${PrefKeys.draftPrefix}s2'),
        'retry $_canary',
      );
      expect(
        container
            .read(sharedPreferencesProvider)
            .getString('${PrefKeys.draftPrefix}other'),
        'other $_canary',
      );
      expect(
        container
            .read(sharedPreferencesProvider)
            .getString(PrefKeys.firstSendJournal),
        _journal,
      );
      expect(
        container.read(composerDraftsProvider).text('s2')?.text,
        'retry $_canary',
      );

      gateway.sendError = null;
      container.read(connectionProvider.notifier).retryNow();
      await tester.pumpAndSettle();
      expect(container.read(connectionProvider).phase, ConnectionPhase.online);
      expect(
        container
            .read(sharedPreferencesProvider)
            .getString('${PrefKeys.draftPrefix}s2'),
        'retry $_canary',
      );
      expect(
        container
            .read(sharedPreferencesProvider)
            .getString(PrefKeys.firstSendJournal),
        _journal,
      );
      expect(
        tester.widget<TextField>(_workField).controller!.text,
        'retry $_canary',
      );
    });

    appTest(
      'a sign-out clears persisted and in-memory drafts and the journal',
      (tester) async {
        final gateway = _SwitchGateway();
        _installWork(gateway);
        final container = await _open(
          tester,
          '/work?open=s2',
          gateway: gateway,
          prefs: {
            PrefKeys.language: 'en',
            '${PrefKeys.draftPrefix}other': 'other $_canary',
          },
        );
        await _type(tester, _workField, 'sign out $_canary');
        container
            .read(composerDraftsProvider)
            .setText(
              'pot:other',
              const TextEditingValue(text: 'chat $_canary'),
            );
        final prefs = container.read(sharedPreferencesProvider);
        await prefs.setString('${PrefKeys.draftPrefix}other', 'other $_canary');
        await prefs.setString(PrefKeys.firstSendJournal, _journal);

        gateway.refuse = true;
        await container.read(connectionProvider.notifier).start();
        await tester.pumpAndSettle();
        expect(
          container.read(connectionProvider).phase,
          ConnectionPhase.signedOut,
        );
        expect(_storedDraftKeys(container), isEmpty);
        expect(prefs.getString(PrefKeys.language), 'en');
        expect(container.read(composerDraftsProvider).text('s2'), isNull);
        expect(
          container.read(composerDraftsProvider).text('pot:other'),
          isNull,
        );
      },
    );

    appTest(
      'an account switch clears the old account and starts the new one empty',
      (tester) async {
        final gateway = _SwitchGateway();
        _installWork(gateway);
        final container = await _open(
          tester,
          '/work?open=s2',
          gateway: gateway,
        );
        await _type(tester, _workField, 'old account $_canary');
        container
            .read(composerDraftsProvider)
            .setText(
              'pot:other',
              const TextEditingValue(text: 'chat $_canary'),
            );
        final prefs = container.read(sharedPreferencesProvider);
        await prefs.setString('${PrefKeys.draftPrefix}new', 'new $_canary');
        await prefs.setString('${PrefKeys.draftPrefix}other', 'other $_canary');
        await prefs.setString(PrefKeys.firstSendJournal, _journal);

        gateway.capabilities = {
          ...capabilitiesJson(),
          'account': {'user': 'bob'},
        };
        await container.read(connectionProvider.notifier).start();
        await tester.pumpAndSettle();
        expect(container.read(connectionProvider).connection?.account, 'bob');
        expect(_storedDraftKeys(container), isEmpty);
        final drafts = container.read(composerDraftsProvider);
        expect(drafts.text('s2'), isNull);
        expect(drafts.text('new'), isNull);
        expect(drafts.text('pot:other'), isNull);

        container.read(routerProvider).go('/work?open=new');
        await tester.pumpAndSettle();
        expect(tester.widget<TextField>(_newField).controller!.text, isEmpty);
      },
    );
  });

  group('late writes', () {
    appTest(
      'a first-send result after enabling a shared computer does not write a '
      'journal',
      (tester) async {
        final gateway = _HeldFirstSendGateway();
        final submissions = FakeSubmissions(gateway);
        final container = await _open(
          tester,
          '/work?open=new',
          gateway: gateway,
        );
        await pickWorkspace(tester);
        await tester.enterText(_newField, _canary);
        await tester.pump();
        await tester.tap(find.byTooltip('Send'));
        await tester.pump();
        await _pumpUntil(tester, () => gateway.started.isCompleted);
        expect(gateway.started.isCompleted, isTrue);
        expect(
          container
              .read(sharedPreferencesProvider)
              .getString(PrefKeys.firstSendJournal),
          contains(_canary),
        );

        container.read(sharedComputerProvider.notifier).select(true);
        await tester.pump();
        expect(_storedDraftKeys(container), isEmpty);

        submissions.faults['prepare'] = (_) =>
            apiError(503, 'node_offline', 'The host is offline');
        gateway.release.complete();
        await tester.pumpAndSettle();
        expect(find.text('Not sent.'), findsOneWidget);
        expect(_storedDraftKeys(container), isEmpty);
        expect(container.read(firstSendProvider).phase, FirstSendPhase.notSent);
      },
    );

    appTest(
      'a first-send result from the old account cannot write a journal after '
      'the account switches',
      (tester) async {
        final gateway = _HeldFirstSendGateway();
        final submissions = FakeSubmissions(gateway);
        final container = await _open(
          tester,
          '/work?open=new',
          gateway: gateway,
        );
        await pickWorkspace(tester);
        await tester.enterText(_newField, _canary);
        await tester.pump();
        await tester.tap(find.byTooltip('Send'));
        await tester.pump();
        await _pumpUntil(tester, () => gateway.started.isCompleted);
        expect(gateway.started.isCompleted, isTrue);

        gateway.capabilities = {
          ...capabilitiesJson(),
          'account': {'user': 'bob'},
        };
        await container.read(connectionProvider.notifier).start();
        await tester.pumpAndSettle();
        expect(container.read(connectionProvider).connection?.account, 'bob');
        expect(_storedDraftKeys(container), isEmpty);
        expect(container.read(firstSendProvider).phase, FirstSendPhase.idle);

        submissions.faults['prepare'] = (_) =>
            apiError(503, 'node_offline', 'The host is offline');
        gateway.release.complete();
        await tester.pumpAndSettle();
        expect(_storedDraftKeys(container), isEmpty);
        expect(container.read(firstSendProvider).phase, FirstSendPhase.idle);
      },
    );

    appTest('a late first-send result after unmounting is ignored safely', (
      tester,
    ) async {
      final gateway = _HeldFirstSendGateway();
      final submissions = FakeSubmissions(gateway);
      final container = await _open(tester, '/work?open=new', gateway: gateway);
      await pickWorkspace(tester);
      await tester.enterText(_newField, _canary);
      await tester.pump();
      await tester.tap(find.byTooltip('Send'));
      await tester.pump();
      await _pumpUntil(tester, () => gateway.started.isCompleted);
      expect(gateway.started.isCompleted, isTrue);
      final prefs = container.read(sharedPreferencesProvider);
      final journal = prefs.getString(PrefKeys.firstSendJournal);
      expect(journal, contains(_canary));

      await disposeApp(tester);
      submissions.faults['prepare'] = (_) =>
          apiError(503, 'node_offline', 'The host is offline');
      gateway.release.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.takeException(), isNull);
      expect(prefs.getString(PrefKeys.firstSendJournal), journal);
    });
  });
}
