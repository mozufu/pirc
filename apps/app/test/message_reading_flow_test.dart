import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/message_fold.dart';
import 'package:pirc_app/src/platform/files.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/chat_fixtures.dart';
import 'support/harness.dart';

Finder _bubbleOf(String body) => find.ancestor(
  of: find.byWidgetPredicate((w) => w is PotMessageBody && w.body == body),
  matching: find.byType(Bubble),
);

void main() {
  appTest('search can open a reply queued while reading older messages', (
    tester,
  ) async {
    final fixture = ConversationFixture()
      ..messages = [
        for (var i = 1; i <= 30; i++)
          messageJson(i, 'Update $i', authorId: 'p-butler'),
      ];
    final gateway = fixture.install();
    await pumpApp(
      tester,
      gateway: gateway,
      location: '/chat?open=pot:p-butler',
      width: 375,
      height: 812,
      reduceMotion: true,
    );
    final list = find.byKey(const ValueKey('thread-list'));
    await tester.drag(list, const Offset(0, 470));
    await tester.pumpAndSettle();
    const body = 'Newly approved';
    fixture.messages.add(messageJson(31, body, authorId: 'p-butler'));
    gateway.socket('/api/hints')!.push({'type': 'threads_changed'});
    await tester.pumpAndSettle();
    expect(find.text('New messages'), findsOneWidget);
    await tester.tap(find.byTooltip('Search messages'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('message-search-field')),
      body,
    );
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    expect(find.text('1 of 1'), findsOneWidget);
    expect(
      find.descendant(of: list, matching: find.text(body)).hitTestable(),
      findsOneWidget,
    );
  });

  appTest(
    'a short expansion keeps the avatar and collapse action above the composer',
    (tester) async {
      final body = List.generate(14, (i) => 'Task $i').join('\n');
      final fixture = ConversationFixture()
        ..messages = [messageJson(1, body, authorId: 'p-butler')];
      await pumpApp(
        tester,
        gateway: fixture.install(),
        location: '/chat?open=pot:p-butler',
        width: 375,
        height: 812,
        reduceMotion: true,
      );
      await tester.tap(find.text('Show full message'));
      await tester.pumpAndSettle();
      final viewport = tester.getRect(
        find.byKey(const ValueKey('thread-list')),
      );
      expect(
        tester.getBottomLeft(find.byType(Bubble)).dy,
        lessThan(viewport.bottom),
      );
      expect(find.text('Collapse').hitTestable(), findsOneWidget);
    },
  );

  appTest('sharing a folded DM includes its hidden last line', (tester) async {
    final body = '${'Review checklist\n' * 30}Last item: publish the report';
    final fixture = ConversationFixture()
      ..messages = [messageJson(1, body, authorId: 'p-butler')];
    final files = FakeFilesPlatform();
    await pumpApp(
      tester,
      gateway: fixture.install(),
      files: files,
      location: '/chat?open=pot:p-butler',
      width: 700,
      reduceMotion: true,
    );
    expect(find.textContaining('Last item:'), findsNothing);
    final preview = find.textContaining('Review checklist');
    await tester.longPressAt(tester.getTopLeft(preview) + const Offset(18, 10));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Share'));
    await tester.pumpAndSettle();
    expect(files.sharedTexts.single.$1, body);
    expect(find.text('Show full message'), findsOneWidget);
  });

  appTest('search loads two older pages and reveals the final hidden line', (
    tester,
  ) async {
    const phrase = 'release candidate 17';
    final body = '${'Earlier task\n' * 85}$phrase';
    List<Map<String, Object?>> page(int first) => [
      for (var i = first; i < first + 50; i++)
        messageJson(i, 'Update $i', authorId: 'p-butler'),
    ];
    final fixture = ConversationFixture()
      ..messages = page(52)
      ..older[52] = page(2)
      ..older[2] = [messageJson(1, body, authorId: 'p-butler')];
    final gateway = fixture.install();
    await pumpApp(
      tester,
      gateway: gateway,
      location: '/chat?open=pot:p-butler',
      width: 375,
      height: 812,
      reduceMotion: true,
    );
    await tester.tap(find.byTooltip('Search messages'));
    await tester.pumpAndSettle();
    final search = find.byWidgetPredicate(
      (w) => w is TextField && w.decoration?.hintText == 'Search messages',
    );
    await tester.enterText(search, phrase);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    expect(find.text('1 of 1'), findsOneWidget);
    final text = find.byWidgetPredicate(
      (w) => w is RichText && w.text.toPlainText().endsWith(phrase),
    );
    final paragraph = tester.renderObject<RenderParagraph>(
      find.descendant(of: find.byType(Bubble), matching: text),
    );
    final match = paragraph
        .getBoxesForSelection(
          TextSelection(
            baseOffset: body.indexOf(phrase),
            extentOffset: body.length,
          ),
        )
        .last;
    final point = paragraph.localToGlobal(match.toRect().center);
    final viewport = tester.getRect(find.byKey(const ValueKey('thread-list')));
    expect(viewport.contains(point), isTrue, reason: '$point in $viewport');
  });

  appTest('cancelling a back drag keeps the expanded DM at its reading line', (
    tester,
  ) async {
    final body = List.generate(70, (i) => 'Review item $i').join('\n');
    final fixture = ConversationFixture()
      ..messages = [messageJson(1, body, authorId: 'p-butler')];
    await pumpApp(
      tester,
      gateway: fixture.install(),
      location: '/chat?open=pot:p-butler',
      width: 375,
      height: 812,
      settle: false,
    );
    Future<void> advance() async {
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 60));
      }
    }

    await advance();
    await tester.tap(find.text('Show full message'));
    await advance();
    final list = find.byKey(const ValueKey('thread-list'));
    await tester.drag(list, const Offset(0, -180));
    await advance();
    final bubble = _bubbleOf(body);
    final before = tester.getRect(bubble);
    expect(before.height, greaterThan(812));
    final pane = tester
        .widget<AdaptiveScaffold>(find.byType(AdaptiveScaffold))
        .paneController!;
    expect(pane.beginBack(), isTrue);
    await tester.pump();
    pane.updateBack(0.4);
    await tester.pump();
    pane.cancelBack();
    await advance();
    expect(tester.getRect(bubble), before);
    expect(
      pane.anchorRect(potId: 'p-butler', role: PircPaneAnchorRole.header),
      isNotNull,
    );
  });

  appTest('a long DM keeps the first line, draft and expansion across a new '
      'reply and the change to a persistent list', (tester) async {
    final text = List.generate(90, (i) => 'Status of task ${i + 1}').join('\n');
    final fixture = ConversationFixture()
      ..messages = [
        messageJson(1, 'What is left?', authorKind: 'user'),
        messageJson(2, text, authorId: 'p-butler'),
      ];
    final gateway = fixture.install();
    await pumpApp(
      tester,
      gateway: gateway,
      location: '/chat?open=pot:p-butler',
      width: 375,
      height: 812,
      reduceMotion: true,
    );
    final field = find.byKey(const ValueKey('thread-composer-field'));
    await tester.enterText(field, 'Draft for later');
    await tester.pumpAndSettle();
    final bubble = _bubbleOf(text);
    final top = tester.getTopLeft(bubble).dy;
    await tester.tap(find.text('Show full message'));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(bubble).dy, closeTo(top, 1));

    final list = find.byKey(const ValueKey('thread-list'));
    await tester.drag(list, const Offset(0, -260));
    await tester.pumpAndSettle();
    final reading = tester.getTopLeft(bubble).dy;
    final reads = gateway.sent('POST', '/api/threads/t-butler/read').length;
    fixture.messages.add(
      messageJson(3, 'One more update.', authorId: 'p-butler'),
    );
    gateway.socket('/api/hints')!.push({'type': 'threads_changed'});
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(bubble).dy, closeTo(reading, 1));
    expect(
      gateway.sent('POST', '/api/threads/t-butler/read'),
      hasLength(reads),
    );
    expect(find.text('New messages').hitTestable(), findsOneWidget);
    await tester.tap(find.text('New messages'));
    await tester.pumpAndSettle();
    expect(find.text('One more update.'), findsOneWidget);
    expect(find.text('Collapse').hitTestable(), findsOneWidget);

    tester.view.physicalSize = const Size(1000, 900);
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(field).controller!.text, 'Draft for later');
    expect(find.text('Collapse').hitTestable(), findsOneWidget);
    await tester.tap(find.text('Collapse'));
    await tester.pumpAndSettle();
    expect(find.text('Show full message').hitTestable(), findsOneWidget);
  });
}
