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

import 'support/work_fixtures.dart';

Widget _app(Widget child) => ProviderScope(
  overrides: [clockProvider.overrideWithValue(() => fixedNow)],
  child: MaterialApp(
    theme: appTheme(Brightness.light),
    locale: const Locale('en'),
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    home: Scaffold(body: child),
  ),
);

Future<void> _size(WidgetTester tester, {double height = 700}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(375, height);
  addTearDown(tester.view.reset);
}

Message _message(int i, {String? content, List<ToolCall> tools = const []}) =>
    Message(
      id: 'm$i',
      role: i.isEven ? 'user' : 'assistant',
      content: content ?? 'Message $i',
      createdAt: i,
      tools: tools,
      stopReason: 'stop',
    );

ThreadMessage _threadMessage(int seq, {String? body}) => ThreadMessage(
  id: 't$seq',
  threadId: 'thread',
  seq: seq,
  authorKind: seq.isEven ? 'pot' : 'user',
  authorId: seq.isEven ? 'p1' : null,
  body: body ?? 'Body $seq',
  createdAt: seq,
);

class _ToggleBubble extends StatefulWidget {
  const _ToggleBubble({super.key, required this.label});

  final String label;

  @override
  State<_ToggleBubble> createState() => _ToggleBubbleState();
}

class _ToggleBubbleState extends State<_ToggleBubble> {
  bool _open = false;

  @override
  Widget build(BuildContext context) => TextButton(
    onPressed: () => setState(() => _open = !_open),
    child: Text('${widget.label}:${_open ? 'open' : 'closed'}'),
  );
}

void main() {
  group('WorkTimeline rows', () {
    testWidgets('builds only the visible rows, not the whole history', (
      tester,
    ) async {
      await _size(tester);
      final built = <String>[];
      Widget builder(BuildContext context, Message message) {
        built.add(message.id);
        return SizedBox(height: 60, child: Text('row ${message.id}'));
      }

      final messages = [
        for (var i = 0; i < 200; i++) _message(i, content: 'Message $i'),
      ];
      await tester.pumpWidget(
        _app(WorkTimeline(messages: messages, messageBuilder: builder)),
      );
      expect(find.text('row m199'), findsOneWidget);
      expect(find.text('row m0'), findsNothing);
      expect(built.length, lessThan(40));
      final initialBuilds = built.length;

      await tester.drag(find.byType(Scrollable), const Offset(0, 2000));
      await tester.pumpAndSettle();
      expect(built.length, greaterThan(initialBuilds));
      expect(built.length, lessThan(200));
    });

    testWidgets(
      'appending messages and footer keeps row state and only builds the new row',
      (tester) async {
        await _size(tester);
        final messages = [
          for (var i = 0; i < 5; i++) _message(i),
          _message(
            5,
            content: 'Answer 5',
            tools: const [
              ToolCall(
                id: 'tool1',
                name: 'bash',
                title: 'run tests',
                status: 'succeeded',
                output: 'all green output',
              ),
            ],
          ),
        ];
        Widget build({required List<Widget> footer}) =>
            _app(WorkTimeline(messages: messages, footer: footer));
        await tester.pumpWidget(build(footer: const []));
        expect(find.text('1 tool step'), findsOneWidget);
        await tester.tap(find.text('1 tool step'));
        await tester.pump();
        expect(find.text('all green output'), findsOneWidget);

        var assistantBuilds = 0;
        debugOnRebuildDirtyWidget = (element, _) {
          if (element.widget.runtimeType == AssistantMessage) {
            assistantBuilds++;
          }
        };
        addTearDown(() => debugOnRebuildDirtyWidget = null);
        // The provider supplies a new list whose old message instances stay.
        final next = [...messages, _message(6, content: 'Answer 6')];
        await tester.pumpWidget(
          _app(
            WorkTimeline(messages: next, footer: const [Text('question card')]),
          ),
        );
        expect(find.text('Answer 6'), findsOneWidget);
        expect(find.text('question card'), findsOneWidget);
        // The existing rows were reused; their state and expanded tool step
        // stayed with the same message while the new tail and footer shifted
        // its index.
        expect(assistantBuilds, 0);
        expect(find.text('all green output'), findsOneWidget);

        final later = [...next, _message(7, content: 'Answer 7')];
        await tester.pumpWidget(
          _app(
            WorkTimeline(
              messages: later,
              footer: const [Text('question card'), Text('later footer')],
            ),
          ),
        );
        expect(find.text('all green output'), findsOneWidget);
        expect(find.text('later footer'), findsOneWidget);
      },
    );

    testWidgets('keeps the anchor when content grows while scrolled away', (
      tester,
    ) async {
      await _size(tester);
      Widget builder(BuildContext context, Message message) =>
          SizedBox(height: 50, child: Text('row ${message.id}'));
      var messages = [for (var i = 0; i < 60; i++) _message(i)];
      Widget build() =>
          _app(WorkTimeline(messages: messages, messageBuilder: builder));
      await tester.pumpWidget(build());
      final scrollable = find.byType(Scrollable);
      final position = tester.state<ScrollableState>(scrollable).position;
      expect(position.pixels, 0);

      // At the bottom, a new tail keeps the list at the bottom.
      messages = [...messages, _message(60)];
      await tester.pumpWidget(build());
      await tester.pump();
      expect(position.pixels, 0);
      expect(find.text('row m60'), findsOneWidget);

      position.jumpTo(500);
      await tester.pump();
      expect(position.pixels, 500);
      final anchorFinder = find.textContaining(RegExp(r'^row m'));
      final anchor = anchorFinder
          .evaluate()
          .map((element) {
            final text = element.widget as Text;
            final rect = tester.getRect(find.byWidget(text));
            return (text.data!, rect.top);
          })
          .firstWhere((item) => item.$2 > 100 && item.$2 < 600);
      final before = position.pixels;

      messages = [...messages, _message(61)];
      await tester.pumpWidget(build());
      await tester.pumpAndSettle();
      expect(find.text('New content'), findsOneWidget);
      expect(position.pixels, greaterThan(before));
      expect(find.text(anchor.$1), findsOneWidget);
      expect(
        tester.getTopLeft(find.text(anchor.$1)).dy,
        closeTo(anchor.$2, 0.5),
      );
    });
  });

  group('ThreadMessageList rows', () {
    Finder threadList() => find.byKey(const ValueKey('thread-list'));

    testWidgets('builds only the visible rows, not the whole thread', (
      tester,
    ) async {
      await _size(tester);
      final built = <int>[];
      final messages = [
        for (var seq = 1; seq <= 200; seq++) _threadMessage(seq),
      ];
      await tester.pumpWidget(
        _app(
          ThreadMessageList(
            view: ThreadView(messages: messages),
            avatarOf: (_) => const SizedBox.square(dimension: 20),
            bubbleOf: (message) {
              built.add(message.seq);
              return SizedBox(height: 60, child: Text('bubble ${message.seq}'));
            },
            onLoadOlder: () {},
            onNewestShown: () {},
          ),
        ),
      );
      expect(find.text('bubble 200'), findsOneWidget);
      expect(find.text('bubble 1'), findsNothing);
      expect(built.length, lessThan(40));
      final initial = built.length;

      final position = tester
          .state<ScrollableState>(
            find.descendant(
              of: threadList(),
              matching: find.byType(Scrollable),
            ),
          )
          .position;
      position.jumpTo(position.maxScrollExtent);
      await tester.pump();
      expect(find.text('bubble 1'), findsOneWidget);
      expect(built.length, greaterThan(initial));
    });

    testWidgets(
      'reusing unchanged bubbles and keeping identity when the tail grows',
      (tester) async {
        await _size(tester);
        final built = <int>[];
        var messages = [
          for (var seq = 1; seq <= 20; seq++) _threadMessage(seq),
        ];
        Widget avatarOf(ThreadMessage _) =>
            const SizedBox.square(dimension: 20);
        void onLoadOlder() {}
        void onNewestShown() {}
        Widget bubbleOf(ThreadMessage message) {
          built.add(message.seq);
          return _ToggleBubble(
            key: ValueKey('bubble-${message.seq}'),
            label: 'bubble ${message.seq}',
          );
        }

        Widget build() => _app(
          ThreadMessageList(
            view: ThreadView(messages: messages),
            avatarOf: avatarOf,
            bubbleOf: bubbleOf,
            onLoadOlder: onLoadOlder,
            onNewestShown: onNewestShown,
          ),
        );
        await tester.pumpWidget(build());
        await tester.tap(find.text('bubble 20:closed'));
        await tester.pump();
        expect(find.text('bubble 20:open'), findsOneWidget);
        final initialBuilds = built.length;
        final before20 = built.where((seq) => seq == 20).length;

        messages = [...messages, _threadMessage(21)];
        await tester.pumpWidget(build());
        await tester.pump();
        expect(find.text('bubble 21:closed'), findsOneWidget);
        // The existing bubbles were reused; only the new tail was built.
        expect(built.length, initialBuilds + 1);
        expect(built.where((seq) => seq == 20).length, before20);
        // The expanded state stays with its message, not the shifted index.
        expect(find.text('bubble 20:open'), findsOneWidget);
        expect(find.text('bubble 21:closed'), findsOneWidget);
      },
    );

    testWidgets('invalidates cached rows when a callback changes', (
      tester,
    ) async {
      await _size(tester);
      final messages = [for (var seq = 1; seq <= 4; seq++) _threadMessage(seq)];
      Widget build(String suffix) => _app(
        ThreadMessageList(
          view: ThreadView(messages: messages),
          avatarOf: (_) => const SizedBox.square(dimension: 20),
          bubbleOf: (message) => Text('bubble ${message.seq} $suffix'),
          onLoadOlder: () {},
          onNewestShown: () {},
        ),
      );
      await tester.pumpWidget(build('one'));
      expect(find.text('bubble 1 one'), findsOneWidget);
      await tester.pumpWidget(build('two'));
      expect(find.text('bubble 1 two'), findsOneWidget);
      expect(find.text('bubble 1 one'), findsNothing);
    });
  });
}
