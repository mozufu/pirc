import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/message_search.dart';
import 'package:pirc_app/src/router.dart';
import 'package:pirc_app/src/settings/files_page.dart';

import 'support/chat_fixtures.dart';
import 'support/files_page.dart';
import 'support/harness.dart';
import 'support/work_fixtures.dart';

Future<(FakeFilesPage, ConversationFixture, ProviderContainer)> _open(
  WidgetTester tester, {
  String location = '/settings/files',
  void Function(FakeFilesPage files, ConversationFixture chat)? seed,
}) async {
  final chat = ConversationFixture();
  final gateway = chat.install(
    FakeGateway(
      capabilities: capabilitiesJson(
        chatFiles: true,
        filesPage: true,
        largeFiles: 100 * 1024 * 1024,
      ),
    ),
  );
  final files = FakeFilesPage(gateway);
  seed?.call(files, chat);
  final container = await pumpApp(
    tester,
    gateway: gateway,
    width: 420,
    height: 1400,
    location: location,
    reduceMotion: true,
    settle: location == '/settings/files',
    overrides: [clockProvider.overrideWithValue(() => fixedNow)],
  );
  return (files, chat, container);
}

Finder _key(String key) => find.byKey(ValueKey(key));

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Uri _uri(ProviderContainer container) =>
    container.read(routerProvider).routeInformationProvider.value.uri;

void main() {
  appTest('Settings leads to the files, and only where they are listed', (
    tester,
  ) async {
    await _open(tester, location: '/settings');
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Files'));
    expect(find.byType(FilesPage), findsOneWidget);
    expect(find.text('1.2 GB of 5.0 GB used'), findsOneWidget);
    expect(_key('file-f-photo'), findsOneWidget);
    expect(find.textContaining('2.3 MB · 09:12 · Butler'), findsOneWidget);
    await disposeApp(tester);

    await pumpApp(tester, gateway: FakeGateway(), location: '/settings');
    await tester.pumpAndSettle();
    expect(find.text('Files'), findsNothing);
  });

  appTest('the list is searched and narrowed by kind, chat and size', (
    tester,
  ) async {
    final (files, _, _) = await _open(tester);
    await tester.enterText(_key('files-search'), 'plan');
    await tester.pump(const Duration(milliseconds: 301));
    await tester.pumpAndSettle();
    expect(files.asked.last, {'search': 'plan'});
    expect(_key('file-f-plan'), findsOneWidget);
    expect(_key('file-f-photo'), findsNothing);

    await tester.enterText(_key('files-search'), '');
    await tester.pump(const Duration(milliseconds: 301));
    await tester.pumpAndSettle();
    await _tap(tester, _key('files-kind'));
    await _tap(tester, find.text('Pictures').last);
    expect(files.asked.last, {'kind': 'image'});
    await _tap(tester, _key('files-order'));
    await _tap(tester, find.text('Largest first').last);
    expect(files.asked.last, {'kind': 'image', 'order': 'largest'});
    await _tap(tester, _key('files-place'));
    expect(find.text('2 files · 3.1 MB'), findsOneWidget);
    expect(find.text('Work on studio'), findsNothing);
    await _tap(tester, find.text('Butler').last);
    expect(files.asked.last, {
      'kind': 'image',
      'order': 'largest',
      'in': 't-butler',
    });
    await tester.enterText(_key('files-search'), 'nothing like this');
    await tester.pump(const Duration(milliseconds: 301));
    await tester.pumpAndSettle();
    expect(find.text('No file matches'), findsOneWidget);
  });

  appTest('a long list goes on when asked', (tester) async {
    final (files, _, _) = await _open(
      tester,
      seed: (files, _) => files.later = [
        {...files.files.last, 'id': 'f-older', 'name': 'older.txt'},
      ],
    );
    expect(_key('file-f-older'), findsNothing);
    await _tap(tester, _key('files-more'));
    expect(files.asked.last, {'after': '1.f-plan'});
    expect(_key('file-f-older'), findsOneWidget);
    expect(_key('files-more'), findsNothing);
  });

  appTest('a file is deleted after a question, and a refusal is shown', (
    tester,
  ) async {
    final (files, _, _) = await _open(tester);
    await _tap(tester, _key('file-menu-f-photo'));
    await _tap(tester, find.text('Delete'));
    expect(find.text('Delete harbour at night.png?'), findsOneWidget);
    await _tap(tester, find.text('Cancel'));
    expect(files.deleted, isEmpty);

    files.refusal = apiError(503, 'unavailable', 'Not now');
    await _tap(tester, _key('file-menu-f-photo'));
    await _tap(tester, find.text('Delete'));
    await _tap(tester, _key('confirm-file-delete'));
    expect(_key('files-error'), findsOneWidget);
    expect(_key('file-f-photo'), findsOneWidget);

    files.refusal = null;
    await _tap(tester, _key('file-menu-f-photo'));
    await _tap(tester, find.text('Delete'));
    await _tap(tester, _key('confirm-file-delete'));
    expect(_key('file-f-photo'), findsNothing);
    expect(find.text('harbour at night.png was deleted'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
  });

  appTest('the space can be changed, and says when it is nearly used up', (
    tester,
  ) async {
    final (files, _, _) = await _open(
      tester,
      seed: (files, _) => files
        ..usedBytes = 4 * gib + gib ~/ 2
        ..trashBytes = gib,
    );
    expect(
      find.textContaining(
        'More than 80% of the space for files in Chat is used',
      ),
      findsOneWidget,
    );
    expect(find.text('1.0 GB of it is in the trash'), findsOneWidget);
    await _tap(tester, _key('files-space-max'));
    await _tap(tester, find.text('2 GB').last);
    expect(files.maxBytes, 2 * gib);
    expect(find.textContaining('The space is used up'), findsOneWidget);
    await _tap(tester, _key('files-space-max'));
    await _tap(tester, find.text('10 GB').last);
    expect(_key('files-space-notice'), findsNothing);
  });

  appTest('the files of Work are those of a host, and are not deleted here', (
    tester,
  ) async {
    final (files, _, container) = await _open(tester);
    await _tap(tester, _key('files-place'));
    await _tap(tester, find.text('Work on laptop').last);
    expect(find.textContaining('Fix the parser'), findsOneWidget);
    expect(
      find.textContaining('deleted with their conversation'),
      findsOneWidget,
    );
    await _tap(tester, _key('file-menu-upload-1'));
    expect(find.text('Delete'), findsNothing);
    await _tap(tester, find.text('Open conversation'));
    expect(_uri(container).queryParameters['open'], 's-parser');
    await disposeApp(tester);

    files.hostRefusal = apiError(409, 'files_unsupported', 'Too old');
    final (older, _, _) = await _open(tester);
    older.hostRefusal = apiError(409, 'files_unsupported', 'Too old');
    await _tap(tester, _key('files-place'));
    await _tap(tester, find.text('Work on laptop').last);
    expect(find.textContaining('Too old'), findsOneWidget);
  });

  appTest('the message of a file is gone to, also one further up', (
    tester,
  ) async {
    final (_, _, container) = await _open(
      tester,
      seed: (_, chat) {
        chat.messages = [
          for (var seq = 101; seq <= 150; seq++)
            messageJson(seq, 'Line $seq\n' * 3, authorId: 'p-butler'),
        ];
        chat.older[101] = [
          for (var seq = 51; seq <= 100; seq++)
            messageJson(seq, 'Line $seq\n' * 3, authorId: 'p-butler'),
        ];
        chat.older[51] = [
          for (var seq = 10; seq <= 50; seq++)
            {
              ...messageJson(seq, 'Line $seq\n' * 3, authorId: 'p-butler'),
              if (seq == 30) 'id': 'm-old',
            },
        ];
      },
    );
    await _tap(tester, _key('file-menu-f-plan'));
    await _tap(tester, find.text('Go to message'));
    expect(_uri(container).queryParameters['open'], 'pot:p-butler');
    final message = find.byKey(const ValueKey('message-30'));
    expect(message, findsOneWidget);
    final box = tester.getRect(message);
    expect(box.top, greaterThan(0));
    expect(box.bottom, lessThan(1400));
    expect(container.read(wantedMessageProvider), isNull);
    await tester.pump(const Duration(seconds: 3));
  });

  appTest('a message on the newest page is gone to and marked for a moment', (
    tester,
  ) async {
    final (_, _, container) = await _open(tester);
    await _tap(tester, _key('file-menu-f-photo'));
    await tester.tap(find.text('Go to message'));
    for (var at = 0; at < 10; at++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.text('That message is no longer here'), findsNothing);
    expect(container.read(wantedMessageProvider), isNull);
    double marked(String id) {
      final row = tester.widget<AnimatedContainer>(
        find.descendant(
          of: find.byKey(ValueKey(id)),
          matching: _key('shown-message'),
        ),
      );
      return (row.decoration! as BoxDecoration).color!.a;
    }

    expect(marked('message-2'), greaterThan(0));
    expect(marked('message-1'), 0);
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(marked('message-2'), 0);
  });

  appTest('leaving before the message was found forgets it', (tester) async {
    final (_, _, container) = await _open(tester);
    container
        .read(wantedMessageProvider.notifier)
        .show('pot:p-butler', 'm-never');
    container.read(routerProvider).go('/chat?open=pot:p-butler');
    await tester.pump();
    await tester.pump();
    container.read(routerProvider).go('/settings/files');
    await tester.pumpAndSettle();
    expect(container.read(wantedMessageProvider), isNull);
    await tester.pump(const Duration(seconds: 5));
  });

  appTest('a message that is gone says so', (tester) async {
    final (_, _, container) = await _open(tester);
    await _tap(tester, _key('file-menu-f-plan'));
    await _tap(tester, find.text('Go to message'));
    expect(find.text('That message is no longer here'), findsOneWidget);
    expect(container.read(wantedMessageProvider), isNull);
    await tester.pump(const Duration(seconds: 5));
  });

  appTest('the Chat tab says when the space is nearly used up, until hidden', (
    tester,
  ) async {
    final (files, chat, _) = await _open(
      tester,
      location: '/chat',
      seed: (files, _) => files.usedBytes = 4 * gib + 1,
    );
    Future<void> settle() async {
      for (var at = 0; at < 10; at++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await settle();
    expect(_key('files-banner'), findsOneWidget);
    await tester.tap(_key('files-banner-hide'));
    await settle();
    expect(_key('files-banner'), findsNothing);
    final hints = files.gateway.socket('/api/hints')!;
    hints.push({'type': 'threads_changed'});
    await settle();
    expect(_key('files-banner'), findsNothing);
    files.usedBytes = 5 * gib - 1;
    hints.push({'type': 'threads_changed'});
    await settle();
    expect(
      find.text('More than 95% of the space for files in Chat is used'),
      findsOneWidget,
    );
    expect(chat.messages, isNotEmpty);
  });
}
