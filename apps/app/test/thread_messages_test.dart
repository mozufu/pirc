import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/l10n/app_localizations.dart';
import 'package:pirc_app/src/chat/cut_message.dart';
import 'package:pirc_app/src/chat/thread_cards.dart';
import 'package:pirc_app/src/chat/thread_view.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/chat_fixtures.dart';
import 'support/harness.dart';

void main() {
  appTest('a cut answer says so and opens its full text', (tester) async {
    final fixture = ConversationFixture()
      ..messages = [
        messageJson(1, 'The first part', authorId: 'p-butler')..['cut'] = true,
      ];
    final gateway = fixture.install();
    var tries = 0;
    gateway.json['GET /api/threads/t-butler/messages/m1/full'] = (_) =>
        ++tries == 1
        ? apiError(503, 'unavailable')
        : {'body': 'The first part\nand the rest of it'};
    await pumpApp(
      tester,
      gateway: gateway,
      location: '/chat?open=t-butler',
      reduceMotion: true,
    );

    expect(
      find.text('Only the first part of this answer is shown here.'),
      findsOneWidget,
    );
    await tester.tap(find.text('Open full text'));
    await tester.pumpAndSettle();
    expect(find.byType(FullMessageScreen), findsOneWidget);
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.text('and the rest of it'), findsOneWidget);
  });

  appTest('the full text is copied whole, far past the screen', (tester) async {
    final body = [for (var i = 0; i < 2000; i++) 'line $i'].join('\n');
    final fixture = ConversationFixture()
      ..messages = [
        messageJson(1, 'line 0', authorId: 'p-butler')..['cut'] = true,
      ];
    final gateway = fixture.install();
    gateway.json['GET /api/threads/t-butler/messages/m1/full'] = (_) => {
      'body': body,
    };
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    await pumpApp(
      tester,
      gateway: gateway,
      width: 375,
      height: 812,
      location: '/chat?open=t-butler',
      reduceMotion: true,
    );
    await tester.tap(find.text('Open full text'));
    await tester.pumpAndSettle();
    expect(find.text('line 1999'), findsNothing);
    await tester.tap(find.byTooltip('Copy'));
    await tester.pumpAndSettle();
    expect(copied, body);
    await tester.tap(find.byTooltip('Back').last);
    await tester.pumpAndSettle();
    expect(find.byType(FullMessageScreen), findsNothing);
  });

  appTest('a card and a read on another device show with the hint', (
    tester,
  ) async {
    final fixture = ConversationFixture()
      ..messages = [messageJson(1, 'Working on it', authorId: 'p-butler')];
    fixture.threads[0]['unread'] = 1;
    final gateway = fixture.install();
    await pumpApp(
      tester,
      gateway: gateway,
      location: '/chat?open=t-butler',
      reduceMotion: true,
    );
    expect(find.byType(ThreadCardView), findsNothing);
    final unread = find.descendant(
      of: find.byWidgetPredicate(
        (w) => w is ChatRow && w.title == 'Mobile team',
      ),
      matching: find.text('3'),
    );
    expect(unread, findsOneWidget);

    fixture.messages = [
      ...fixture.messages,
      messageJson(
        2,
        '',
        authorKind: 'system',
        card: {'kind': 'model_approval', 'approvalId': 'a1'},
      ),
    ];
    // Another device read the group.
    fixture.threads[1]['unread'] = 0;
    gateway.socket('/api/hints')!.push({'type': 'threads_changed'});
    await tester.pumpAndSettle();
    expect(find.byType(ThreadCardView), findsOneWidget);
    expect(unread, findsNothing);
  });

  appTest('a double tap on Send sends one message and stops nothing', (
    tester,
  ) async {
    final posted = <String>[];
    var stopped = 0;
    var running = false;
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: PircTheme.of(Brightness.light),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => ThreadComposer(
              hint: 'Message',
              controller: controller,
              onStop: running ? () => stopped++ : null,
              onSend: (body) async {
                posted.add(body);
                setState(() => running = true);
                return true;
              },
            ),
          ),
        ),
      ),
    );
    await tester.enterText(find.byType(TextField), 'Go');
    await tester.pump();
    final button = find.byKey(const ValueKey('thread-send'));
    await tester.tap(button);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(button);
    await tester.pump();
    expect(posted, ['Go']);
    expect(stopped, 0);

    // Later the same button stops.
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(button);
    expect(stopped, 1);
    await tester.pumpAndSettle();
  });

  for (final shared in [false, true]) {
    appTest(
      shared
          ? 'a shared computer keeps no chat draft'
          : 'a chat draft is there after a restart',
      (tester) async {
        final gateway = ConversationFixture().install();
        final web = shared;
        Future<ProviderContainer> open(Saved saved) => pumpApp(
          tester,
          gateway: gateway,
          web: web,
          saved: saved,
          location: '/chat?open=pot:p-butler',
          reduceMotion: true,
        );
        final field = find.byKey(const ValueKey('thread-composer-field'));
        final saved = Saved();
        if (shared) saved.prefs[PrefKeys.sharedComputer] = true;
        final first = await open(saved);
        await tester.enterText(field, 'Half a thought');
        await tester.pumpAndSettle();
        await tester.pump(draftWriteDelay);
        final prefs = first.read(sharedPreferencesProvider);
        final kept = {for (final key in prefs.getKeys()) key: prefs.get(key)!};
        await disposeApp(tester);

        final again = await open(Saved(prefs: kept));
        expect(
          find.text('Half a thought'),
          shared ? findsNothing : findsOneWidget,
        );
        if (shared) {
          expect(kept.keys.where(isStoredDraftKey), isEmpty);
          return;
        }
        // A sent draft is not kept.
        await tester.tap(find.byKey(const ValueKey('thread-send')));
        await tester.pumpAndSettle();
        final after = tester.widget<TextField>(field).controller!;
        expect(after.text, isEmpty);
        expect(
          again
              .read(sharedPreferencesProvider)
              .getKeys()
              .where(isStoredDraftKey),
          isEmpty,
        );
      },
    );
  }
}
