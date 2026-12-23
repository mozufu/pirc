import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/work/composer/attachments.dart';
import 'package:pirc_app/src/work/new_conversation/first_send_controller.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/first_send.dart';
import 'support/harness.dart';

const _lost = TransportException('dropped');

var _picks = 0;

/// The new conversation draft with its folder picked.
Future<(FakeSubmissions, ProviderContainer)> _compose(
  WidgetTester tester, {
  Saved? saved,
}) async {
  final gateway = FakeGateway();
  gateway.json['GET /api/sessions'] = (_) => {'sessions': <Object?>[]};
  final submissions = FakeSubmissions(gateway);
  final container = await pumpApp(
    tester,
    gateway: gateway,
    location: '/work?open=new',
    reduceMotion: true,
    saved: saved,
    overrides: [
      filePickerProvider.overrideWithValue(
        () async => AttachmentPick([
          PendingAttachment(
            id: 'file-${++_picks}',
            name: 'notes.txt',
            mimeType: 'text/plain',
            bytes: Uint8List.fromList([1, 2]),
          ),
        ]),
      ),
    ],
  );
  await pickWorkspace(tester);
  return (submissions, container);
}

Future<void> _attach(WidgetTester tester) async {
  await tester.tap(newConversationField);
  await tester.pumpAndSettle();
  await tester.tap(find.byTooltip('Attach files'));
  await tester.pumpAndSettle();
}

Future<Map<String, Object?>?> _journal() async {
  final prefs = await SharedPreferences.getInstance();
  final raw = prefs.getString(PrefKeys.firstSendJournal);
  return raw == null ? null : (jsonDecode(raw) as Map).cast<String, Object?>();
}

String _location(WidgetTester tester) => GoRouter.of(
  tester.element(find.byType(Navigator).first),
).routeInformationProvider.value.uri.toString();

/// Fails [step] with [fault] for the next send only.
Future<void> _failing(
  WidgetTester tester,
  FakeSubmissions submissions,
  String step,
  Object? Function(FakeSubmission? submission) fault, [
  String? message = 'First',
]) async {
  submissions.faults[step] = fault;
  await sendDraft(tester, message);
  submissions.faults.clear();
}

Object? _refused(FakeSubmission? _) =>
    apiError(409, 'update_draining', 'draining');

void main() {
  appTest('changed after a lost staging reply: the earlier one is discarded', (
    tester,
  ) async {
    final (submissions, _) = await _compose(tester);
    await _attach(tester);
    await _failing(tester, submissions, 'upload', (_) => throw _lost);
    expect(find.text('Not sent.'), findsOneWidget);

    await sendDraft(tester, 'Second');

    final [first, second] = submissions.preparedIds;
    expect(second, isNot(first));
    expect(submissions.operations[first]!.state, 'cancelled');
    expect(submissions.delivered, ['Second']);
    expect(await _journal(), isNull);
  });

  appTest('changed after acceptance was refused: discarded, then sent', (
    tester,
  ) async {
    final (submissions, _) = await _compose(tester);
    await _failing(tester, submissions, 'accept', _refused);

    await sendDraft(tester, 'Second');

    expect(submissions.operations.values.first.state, 'cancelled');
    expect(submissions.deleted, isEmpty);
    expect(submissions.delivered, ['Second']);
  });

  appTest('a lost acceptance reply is settled by the Gateway, not assumed', (
    tester,
  ) async {
    final (submissions, _) = await _compose(tester);
    await _failing(tester, submissions, 'accept', (s) {
      s!
        ..accepted = true
        ..state = 'accepted';
      throw _lost;
    });

    await sendDraft(tester, 'Second');

    // The discard was refused, so the receipt decided.
    expect(submissions.deleted, ['new-1']);
    expect(submissions.delivered, ['Second']);
  });

  appTest('changed after it was accepted and never dispatched: its empty '
      'conversation is deleted before the new one', (tester) async {
    final (submissions, _) = await _compose(tester);
    await _failing(tester, submissions, 'dispatch', _refused);

    await sendDraft(tester, 'Second');

    expect(submissions.deleted, ['new-1']);
    expect(submissions.delivered, ['Second']);
    final paths = [
      for (final r in submissions.gateway.requests) '${r.method} ${r.path}',
    ];
    expect(
      paths.indexOf('DELETE /api/sessions/new-1'),
      lessThan(paths.lastIndexOf('POST /api/conversation-submissions/prepare')),
    );
  });

  for (final step in ['prepare', 'accept', 'materialize', 'dispatch']) {
    appTest('unchanged after $step failed: the same operation, sent once', (
      tester,
    ) async {
      final (submissions, _) = await _compose(tester);
      await _attach(tester);
      await _failing(tester, submissions, step, _refused);

      await sendDraft(tester);

      expect(submissions.preparedIds.toSet(), hasLength(1));
      expect(submissions.delivered, ['First']);
      expect(submissions.deleted, isEmpty);
    });
  }

  for (final (name, change) in <(String, Future<void> Function(WidgetTester))>[
    ('an attachment', _attach),
    (
      'the model',
      (tester) async {
        await tester.tap(newConversationField);
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(TextButton, 'Default model'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(ListTile, 'Model'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(ListTile, 'GPT'));
        await tester.pumpAndSettle();
      },
    ),
  ]) {
    appTest('changing only $name starts a new operation', (tester) async {
      final (submissions, _) = await _compose(tester);
      await _failing(tester, submissions, 'dispatch', _refused);
      await change(tester);

      await sendDraft(tester);

      expect(submissions.preparedIds.toSet(), hasLength(2));
      expect(submissions.delivered, ['First']);
      expect(submissions.deleted, ['new-1']);
    });
  }

  appTest('changing only the folder starts a new operation', (tester) async {
    final (submissions, container) = await _compose(tester);
    await _failing(tester, submissions, 'accept', _refused);

    await container
        .read(firstSendProvider.notifier)
        .send(workspaceId: 'laptop:other', message: 'First');
    await tester.pumpAndSettle();

    expect(submissions.preparedIds.toSet(), hasLength(2));
    expect(
      submissions.operations[submissions.preparedIds.last]!.spec['workspaceId'],
      'laptop:other',
    );
  });

  appTest('a dispatch that ran but answered with an error is not followed by '
      'a second message', (tester) async {
    final (submissions, _) = await _compose(tester);
    await _failing(tester, submissions, 'dispatch', (s) {
      submissions.deliver(s!);
      return apiError(500, 'internal', 'Internal error');
    });
    expect(find.text('Not sent.'), findsOneWidget);

    await sendDraft(tester, 'Second');

    expect(submissions.delivered, ['First']);
    expect(submissions.preparedIds, hasLength(1));
    expect(submissions.deleted, isEmpty);
    // The conversation of the delivered message opens; the change stays.
    expect(_location(tester), '/work?open=new-1');
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('${PrefKeys.draftPrefix}new'), 'Second');
  });

  appTest('discarding what was never accepted may fail: the send goes on', (
    tester,
  ) async {
    final (submissions, _) = await _compose(tester);
    await _failing(tester, submissions, 'prepare', _refused);
    submissions.faults['discard'] = (_) => apiError(500, 'internal', 'broken');

    await sendDraft(tester, 'Second');

    expect(submissions.delivered, ['Second']);
  });

  for (final (step, fault) in <(String, Object? Function(FakeSubmission?))>[
    ('discard', (_) => throw _lost),
    ('receipt', (_) => throw _lost),
    (
      'delete',
      (_) => apiError(
        400,
        'invalid_input',
        'Conversations in this workspace cannot be deleted',
      ),
    ),
  ]) {
    appTest('an accepted one that $step cannot settle holds the new one', (
      tester,
    ) async {
      final (submissions, _) = await _compose(tester);
      await _failing(tester, submissions, 'dispatch', _refused);
      submissions.faults[step] = fault;

      await sendDraft(tester, 'Second');

      expect(submissions.preparedIds, hasLength(1));
      expect(submissions.delivered, isEmpty);
      expect(find.text('Not sent.'), findsOneWidget);
      expect(
        find.textContaining('may still hold the earlier message'),
        findsOneWidget,
      );
      expect(
        (await _journal())!['operationId'],
        submissions.preparedIds.single,
      );

      // The message as it was still goes out under its own operation.
      submissions.faults.clear();
      await sendDraft(tester, 'First');
      expect(submissions.preparedIds.toSet(), hasLength(1));
      expect(submissions.delivered, ['First']);
    });
  }

  appTest('a second send while the earlier one is being discarded does '
      'nothing', (tester) async {
    final (submissions, container) = await _compose(tester);
    await _failing(tester, submissions, 'dispatch', _refused);
    final controller = container.read(firstSendProvider.notifier);

    final one = controller.send(workspaceId: 'laptop:pirc', message: 'Second');
    final two = controller.send(workspaceId: 'laptop:pirc', message: 'Third');
    await Future.wait([one, two]);
    await tester.pumpAndSettle();

    expect(submissions.delivered, ['Second']);
  });

  appTest('after its conversation was deleted the message is sent as a new '
      'one', (tester) async {
    final (submissions, _) = await _compose(tester);
    await _failing(tester, submissions, 'dispatch', _refused);
    submissions.operations.values.single.state = 'cancelled';

    await sendDraft(tester);

    expect(submissions.preparedIds.toSet(), hasLength(2));
    expect(submissions.delivered, ['First']);
  });

  group('after a restart', () {
    /// Leaves "First" not sent and starts the app again with what was saved.
    Future<(FakeSubmissions, FakeSubmissions)> restarted(
      WidgetTester tester, {
      required String step,
      String? draft,
      void Function(Map<String, Object?> journal)? edit,
      String? state,
    }) async {
      final (before, _) = await _compose(tester);
      await _failing(tester, before, step, _refused);
      final journal = (await _journal())!;
      edit?.call(journal);
      final prefs = await SharedPreferences.getInstance();
      final saved = draft ?? prefs.getString('${PrefKeys.draftPrefix}new')!;
      await disposeApp(tester);

      final gateway = FakeGateway();
      gateway.json['GET /api/sessions'] = (_) => {'sessions': <Object?>[]};
      final after = FakeSubmissions(gateway);
      after.operations.addAll(before.operations);
      if (state != null) after.operations.values.single.state = state;
      await pumpApp(
        tester,
        gateway: gateway,
        location: '/work?open=new',
        reduceMotion: true,
        saved: Saved(
          prefs: {
            PrefKeys.gatewayUrl: 'https://gateway.test/',
            PrefKeys.firstSendJournal: jsonEncode(journal),
            '${PrefKeys.draftPrefix}new': saved,
          },
        ),
      );
      return (before, after);
    }

    for (final step in ['accept', 'dispatch']) {
      appTest('the unchanged message resumes the operation ($step)', (
        tester,
      ) async {
        final (before, after) = await restarted(tester, step: step);
        await pickWorkspace(tester);

        await sendDraft(tester);

        expect(after.preparedIds, before.preparedIds);
        expect(after.delivered, ['First']);
      });

      appTest('a changed draft is shown and replaces the operation ($step)', (
        tester,
      ) async {
        final (before, after) = await restarted(
          tester,
          step: step,
          draft: 'Second',
        );
        expect(find.widgetWithText(TextField, 'Second'), findsOneWidget);
        await pickWorkspace(tester);

        await sendDraft(tester);

        expect(after.preparedIds.single, isNot(before.preparedIds.single));
        expect(after.delivered, ['Second']);
      });
    }

    appTest('a journal of an earlier version is replaced, not repeated', (
      tester,
    ) async {
      final (before, after) = await restarted(
        tester,
        step: 'dispatch',
        edit: (journal) => journal
          ..remove('digest')
          ..remove('accepting')
          ..remove('draftKept'),
      );
      await pickWorkspace(tester);

      await sendDraft(tester);

      expect(after.preparedIds.single, isNot(before.preparedIds.single));
      expect(after.deleted, ['new-1']);
      expect(after.delivered, ['First']);
    });

    appTest('a deleted conversation leaves the draft editable', (tester) async {
      final (_, after) = await restarted(
        tester,
        step: 'dispatch',
        state: 'cancelled',
      );
      expect(find.text('The first message was refused.'), findsNothing);
      expect(
        tester
            .widget<TextField>(
              find.descendant(
                of: newConversationField,
                matching: find.byType(TextField),
                matchRoot: true,
              ),
            )
            .enabled,
        isNot(isFalse),
      );
      await pickWorkspace(tester);

      await sendDraft(tester);

      expect(after.delivered, ['First']);
    });
  });
}
