import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/l10n/app_localizations.dart';
import 'package:pirc_app/src/chat/thread_data.dart';
import 'package:pirc_app/src/chat/thread_view.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/render_bridge.dart';
import 'package:pirc_app/src/work/timeline.dart';
import 'package:pirc_client/pirc_client.dart';

import 'support/jump_button.dart';
import 'support/work_fixtures.dart';

Widget _chat(int count) => ThreadMessageList(
  view: ThreadView(
    messages: [
      for (var i = 1; i <= count; i++)
        ThreadMessage(
          id: 'm$i',
          threadId: 't',
          seq: i,
          authorKind: 'pot',
          authorId: 'p',
          body: 'Message $i',
          createdAt: at(9),
        ),
    ],
  ),
  avatarOf: (_) => const SizedBox.square(dimension: 28),
  onLoadOlder: () {},
  onNewestShown: () {},
);

Widget _work(int count) => WorkTimeline(
  sessionId: 's',
  messages: [
    for (var i = 1; i <= count; i++) ...[
      Message(
        id: 'm$i',
        role: 'assistant',
        content: 'Message $i',
        createdAt: i,
      ),
      // A step without words is not a message to the reader.
      if (i > 60)
        Message(id: 's$i', role: 'assistant', content: '', createdAt: i),
    ],
  ],
);

void main() {
  for (final (name, list) in [('Chat', _chat), ('Work', _work)]) {
    testWidgets('$name leads back to the newest message', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(375, 600);
      addTearDown(tester.view.reset);
      Future<void> show(int count) async {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [clockProvider.overrideWithValue(() => fixedNow)],
            child: MaterialApp(
              theme: appTheme(Brightness.light),
              supportedLocales: AppLocalizations.supportedLocales,
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              home: Scaffold(body: list(count)),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await show(60);
      final position = tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position;
      Future<void> go(double to) async {
        position.jumpTo(to);
        await tester.pumpAndSettle();
      }

      expect(jumpButton, findsNothing);
      await go(590);
      expect(jumpButton, findsNothing);
      await go(610);
      expect(jumpButton, findsOneWidget);
      expect(newMessages(0), findsNothing);
      expect(find.bySemanticsLabel('Go to the newest message'), findsOneWidget);
      // It stays until the end.
      await go(300);
      expect(jumpButton, findsOneWidget);
      await go(0);
      expect(jumpButton, findsNothing);

      // A new message shows it at once, and the number grows.
      await go(300);
      expect(jumpButton, findsNothing);
      await show(61);
      expect(newMessages(1), findsOneWidget);
      await show(63);
      expect(newMessages(3), findsOneWidget);
      await go(1500);
      await tester.tap(jumpButton);
      await tester.pumpAndSettle();
      expect(position.pixels, 0);
      expect(jumpButton, findsNothing);
      expect(find.text('Message 63'), findsOneWidget);
      await go(700);
      expect(jumpButton, findsOneWidget);
      expect(newMessages(3), findsNothing);
    });
  }
}
