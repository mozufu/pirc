@Tags(['golden'])
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/message_fold.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/activity_fixtures.dart';
import 'support/chat_fixtures.dart';
import 'support/fonts.dart';
import 'support/harness.dart';
import 'support/session_fixture.dart';
import 'support/work_fixtures.dart';
import 'support/jump_button.dart';

// F §3.7: exercise the same controls in a plain bubble, a mention, a
// read-only point of view and a document. No approval or result is folded.
enum _Reading {
  direct('dm_preview', '/chat?open=pot:p-butler'),
  selection('dm_selection', '/chat?open=pot:p-butler'),
  copied('dm_copied', '/chat?open=pot:p-butler'),
  expanded('dm_expanded', '/chat?open=pot:p-butler'),
  search('search_match', '/chat?open=pot:p-butler'),
  empty('search_empty', '/chat?open=pot:p-butler'),
  loading('search_loading', '/chat?open=pot:p-butler'),
  failed('search_failed', '/chat?open=pot:p-butler'),
  group('group_mention', '/chat?open=t-mobile'),
  readOnly('read_only', '/activity?open=pov:p-tester&thread=t-dm&kind=dm'),
  work('work_preview', '/work?open=s2'),
  workExpanded('work_expanded', '/work?open=s2');

  const _Reading(this.name, this.location);
  final String name;
  final String location;

  FakeGateway install() {
    const checklist = '''Release checklist
01  Review the changes
02  Update the release notes
03  Check translations
04  Verify the app icons
05  Open a new conversation
06  Send a group message
07  Try a long reply
08  Copy the final paragraph
09  Check light and dark mode
10  Rotate the device
11  Reopen the conversation
12  Review the results
13  Share the report''';
    switch (this) {
      case loading:
      case failed:
        return (ConversationFixture()
              ..messages = [
                for (var i = 51; i <= 100; i++)
                  messageJson(i, 'Build $i passed.', authorId: 'p-butler'),
              ])
            .install();
      case direct:
      case selection:
      case copied:
      case expanded:
      case search:
      case empty:
        return (ConversationFixture()
              ..messages = [
                messageJson(1, 'What should we check?', authorKind: 'user'),
                messageJson(2, checklist, authorId: 'p-butler'),
              ])
            .install();
      case group:
        return (GroupFixture()
              ..messages = [
                messageJson(
                  1,
                  checklist,
                  threadId: 't-mobile',
                  authorKind: 'user',
                )..['mentions'] = ['p-tester'],
              ])
            .install();
      case readOnly:
        return (ActivityFixture()
              ..dmMessages = [
                messageJson(
                  1,
                  checklist,
                  authorId: 'p-tester',
                  threadId: 't-dm',
                ),
              ])
            .install();
      case work:
      case workExpanded:
        final session = FixtureSession('joined-mid-stream.json');
        session.snapshot['history'] = [
          {
            'role': 'user',
            'content': 'Show me the checklist.',
            'timestamp': at(10),
          },
          {
            'role': 'assistant',
            'content': [
              {'type': 'text', 'text': '```text\n$checklist\n```'},
            ],
            'stopReason': 'stop',
            'timestamp': at(10, 1),
          },
        ];
        return WorkFixture().install(session.install());
    }
  }
}

void main() {
  for (final scene in _Reading.values) {
    for (final width in goldenWidths) {
      for (final mode in [ThemeMode.light, ThemeMode.dark]) {
        final name = 'reading_${scene.name}_${width.toInt()}_${mode.name}';
        appTest(name, (tester) async {
          await tester.runAsync(loadGoldenFonts);
          final gateway = scene.install();
          final container = await pumpApp(
            tester,
            gateway: gateway,
            width: width,
            height: goldenHeight(width),
            location: scene.location,
            overrides: [clockProvider.overrideWithValue(() => fixedNow)],
            reduceMotion: true,
          );
          container.read(themeModeProvider.notifier).select(mode);
          await tester.pumpAndSettle();
          final expand = find.text('Show full message');
          if (scene == _Reading.loading || scene == _Reading.failed) {
            const path = '/api/threads/t-butler/messages';
            gateway.json.remove('GET $path');
            gateway.routes.insert(0, (request) async {
              if (request.path != path) return null;
              if (scene == _Reading.loading) {
                await Future<void>.delayed(const Duration(seconds: 1));
                return reply(200, {'messages': []});
              }
              return apiError(500, 'internal');
            });
            await tester.tap(find.byTooltip('Search messages'));
            await tester.pumpAndSettle();
            await tester.enterText(
              find.byKey(const ValueKey('message-search-field')),
              'Android',
            );
            await tester.pump(const Duration(milliseconds: 500));
            await tester.pump();
            expect(
              find.text(
                scene == _Reading.loading
                    ? 'Searching older messages…'
                    : 'Could not search all messages.',
              ),
              findsOneWidget,
            );
          } else {
            expect(expand.hitTestable(), findsOneWidget);
          }
          if (scene == _Reading.selection) {
            final preview = find.textContaining('Release checklist');
            await tester.longPressAt(
              tester.getTopLeft(preview) + const Offset(18, 10),
            );
            await tester.pumpAndSettle();
            expect(find.text('Copy whole message'), findsOneWidget);
            await tester.tap(find.text('Select text'));
            await tester.pumpAndSettle();
            expect(find.byType(PircTextSelectionToolbar), findsOneWidget);
            expect(find.byType(AdaptiveTextSelectionToolbar), findsNothing);
            expect(find.text('Copy'), findsOneWidget);
            // Behind "More".
            expect(find.byKey(const Key('selection-more')), findsOneWidget);
            expect(find.text('Copy whole message'), findsNothing);
          }
          if (scene == _Reading.copied) {
            final preview = find.textContaining('Release checklist');
            await tester.longPressAt(
              tester.getTopLeft(preview) + const Offset(18, 10),
            );
            await tester.pumpAndSettle();
            expect(find.text('Copy whole message'), findsOneWidget);
            final messenger = tester.binding.defaultBinaryMessenger;
            String? copied;
            messenger.setMockMethodCallHandler(SystemChannels.platform, (
              call,
            ) async {
              if (call.method == 'Clipboard.setData') {
                copied = (call.arguments as Map)['text'] as String;
              }
              return null;
            });
            addTearDown(
              () => messenger.setMockMethodCallHandler(
                SystemChannels.platform,
                null,
              ),
            );
            await tester.tap(find.text('Copy whole message'));
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 300));
            expect(copied, endsWith('13  Share the report'));
            expect(find.byType(PircToast), findsOneWidget);
            expect(find.text('Copied'), findsOneWidget);
          }
          if (scene == _Reading.search || scene == _Reading.empty) {
            await tester.tap(find.byTooltip('Search messages'));
            await tester.pumpAndSettle();
            final hit = scene == _Reading.search;
            await tester.enterText(
              find.byWidgetPredicate(
                (w) =>
                    w is TextField &&
                    w.decoration?.hintText == 'Search messages',
              ),
              hit ? 'Share the report' : 'Android',
            );
            await tester.pump(const Duration(milliseconds: 500));
            await tester.pumpAndSettle();
            expect(find.text(hit ? '1 of 1' : 'No matches'), findsOneWidget);
          }
          if (scene == _Reading.expanded || scene == _Reading.workExpanded) {
            await tester.tap(expand);
            await tester.pumpAndSettle();
            expect(find.text('Collapse').hitTestable(), findsOneWidget);
            if (scene == _Reading.expanded) {
              final viewport = tester.getRect(
                find.byKey(const ValueKey('thread-list')),
              );
              final bubble = tester.getRect(
                find.ancestor(
                  of: find.text('Collapse'),
                  matching: find.byType(Bubble),
                ),
              );
              expect(bubble.bottom, lessThanOrEqualTo(viewport.bottom));
            }
          }
          await expectLater(
            find.byType(MaterialApp),
            matchesGoldenFile('goldens/$name.png'),
          );
          if (scene == _Reading.loading) {
            await tester.pump(const Duration(seconds: 1));
            await tester.pumpAndSettle();
          }
          if (scene == _Reading.copied) {
            await tester.pump(const Duration(seconds: 3));
            await tester.pumpAndSettle();
            expect(find.text('Copied'), findsNothing);
          }
        });
      }
    }
  }
  for (final width in goldenWidths) {
    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      for (final state in [
        'enter',
        'sent',
        'reply',
        'reveal',
        'new_messages',
      ]) {
        final name = 'reading_${state}_${width.toInt()}_${mode.name}';
        appTest(name, (tester) async {
          await tester.runAsync(loadGoldenFonts);
          final fixture = ConversationFixture()
            ..messages = [
              if (state == 'new_messages')
                for (var i = 1; i < 32; i++)
                  messageJson(i, 'Build $i passed.', authorId: 'p-butler'),
              messageJson(
                32,
                'How did the latest build go?',
                authorKind: 'user',
              ),
            ];
          fixture.pots.first['needsYou'] = 0;
          final gateway = fixture.install();
          await pumpApp(
            tester,
            gateway: gateway,
            width: width,
            height: goldenHeight(width),
            location: state == 'enter' ? '/chat' : '/chat?open=pot:p-butler',
            overrides: [clockProvider.overrideWithValue(() => fixedNow)],
            settle: false,
            saved: Saved(
              prefs: {
                PrefKeys.gatewayUrl: 'https://gateway.test/',
                PrefKeys.appearance: mode.name,
                PrefKeys.characterReveal: state == 'reveal',
                PrefKeys.idleMotion: false,
                if (state == 'enter') PrefKeys.avatarMovement: true,
              },
            ),
          );
          for (var i = 0; i < 12; i++) {
            await tester.pump(const Duration(milliseconds: 60));
          }
          if (state == 'enter') {
            await tester.tap(
              find.byWidgetPredicate(
                (w) => w is ChatRow && w.title == 'Butler',
              ),
            );
          } else if (state == 'sent') {
            await tester.enterText(
              find.byKey(const ValueKey('thread-composer-field')),
              'Please include the tablet checks.',
            );
            await tester.pump();
            await tester.tap(find.byKey(const ValueKey('thread-send')));
          } else {
            if (state == 'new_messages') {
              final list = find.byKey(const ValueKey('thread-list'));
              tester
                  .state<ScrollableState>(
                    find.descendant(
                      of: list,
                      matching: find.byType(Scrollable),
                    ),
                  )
                  .position
                  .jumpTo(330);
              await tester.pump();
            }
            fixture.messages.add({
              ...messageJson(
                33,
                'The build passed. All 32 checks finished successfully, including the new tablet layout tests.',
                authorId: 'p-butler',
              ),
              'wakeId': 'w1',
            });
            gateway.socket('/api/hints')!.push({'type': 'threads_changed'});
          }
          await tester.pump();
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 150));
          if (state == 'new_messages') {
            expect(newMessages(1), findsOneWidget);
          } else if (state == 'sent') {
            expect(
              find.text('Please include the tablet checks.'),
              findsOneWidget,
            );
          } else if (state == 'reply' || state == 'reveal') {
            expect(
              find.byWidgetPredicate(
                (w) =>
                    w is PotMessageBody &&
                    w.body.startsWith('The build passed.'),
              ),
              findsOneWidget,
            );
          } else {
            expect(find.byKey(const ValueKey('thread-list')), findsOneWidget);
            expect(
              find.byKey(PircPaneKeys.flight),
              width < PircBreakpoints.landscape ? findsOneWidget : findsNothing,
            );
          }
          await expectLater(
            find.byType(MaterialApp),
            matchesGoldenFile('goldens/$name.png'),
          );
          if (state == 'reveal') {
            String visible() => tester
                .widgetList<RichText>(
                  find.descendant(
                    of: find.byType(Bubble),
                    matching: find.byType(RichText),
                  ),
                )
                .map((w) => w.text.toPlainText(includePlaceholders: false))
                .singleWhere((text) => text.startsWith('The '));
            final before = visible();
            await tester.pump(const Duration(milliseconds: 150));
            expect(visible().length, greaterThan(before.length));
          }
        });
      }
    }
  }
}
