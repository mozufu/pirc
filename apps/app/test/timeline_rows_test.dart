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
import 'support/jump_button.dart';

Widget _app(
  Widget child, {
  Locale locale = const Locale('en'),
  Brightness brightness = Brightness.light,
}) => ProviderScope(
  overrides: [clockProvider.overrideWithValue(() => fixedNow)],
  child: MaterialApp(
    theme: appTheme(brightness),
    locale: locale,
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

Message _message(
  int i, {
  String? content,
  List<ToolCall> tools = const [],
  String? role,
}) => Message(
  id: 'm$i',
  role: role ?? (i.isEven ? 'user' : 'assistant'),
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

class _DisposeProbe extends StatefulWidget {
  const _DisposeProbe({
    required this.id,
    required this.onDispose,
    required this.child,
  });

  final String id;
  final ValueChanged<String> onDispose;
  final Widget child;

  @override
  State<_DisposeProbe> createState() => _DisposeProbeState();
}

class _DisposeProbeState extends State<_DisposeProbe> {
  @override
  void dispose() {
    widget.onDispose(widget.id);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

final _inactiveRowValue = NotifierProvider<_InactiveRowValue, String>(
  _InactiveRowValue.new,
);

class _InactiveRowValue extends Notifier<String> {
  @override
  String build() => 'one';

  void set(String value) => state = value;
}

Widget _inactiveRowBuilder(BuildContext context, Message message) => Consumer(
  builder: (context, ref, _) => Text('value ${ref.watch(_inactiveRowValue)}'),
);

Widget _inactiveBubbleBuilder(ThreadMessage message, Widget? footer) =>
    Consumer(
      builder: (context, ref, _) =>
          Text('value ${ref.watch(_inactiveRowValue)}'),
    );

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
      expect(newMessages(1), findsOneWidget);
      expect(position.pixels, greaterThan(before));
      expect(find.text(anchor.$1), findsOneWidget);
      expect(
        tester.getTopLeft(find.text(anchor.$1)).dy,
        closeTo(anchor.$2, 0.5),
      );
    });
    testWidgets(
      'streaming growth while dragging does not jump on lazy extent changes',
      (tester) async {
        await _size(tester);
        var messages = [
          for (var i = 0; i < 119; i++) _message(i, content: 'History $i'),
          _message(119, role: 'assistant', content: 'tail'),
        ];
        Widget builder(BuildContext context, Message message) {
          final index = int.parse(message.id.substring(1));
          final height = index == 119
              ? 20.0 + (message.content.length ~/ 10) * 10.0
              : index >= 110
              ? 32.0
              : 120.0;
          return SizedBox(height: height, child: Text('row ${message.id}'));
        }

        late StateSetter update;
        await tester.pumpWidget(
          _app(
            StatefulBuilder(
              builder: (context, setState) {
                update = setState;
                return WorkTimeline(
                  messages: messages,
                  messageBuilder: builder,
                );
              },
            ),
          ),
        );
        final scrollable = find.byType(Scrollable);
        final position = tester.state<ScrollableState>(scrollable).position;
        expect(position.pixels, 0);
        final gesture = await tester.startGesture(tester.getCenter(scrollable));
        var maxStep = 0.0;
        try {
          for (var i = 0; i < 45; i++) {
            final before = position.pixels;
            update(() {
              final tail = messages.last;
              messages = [
                ...messages.sublist(0, messages.length - 1),
                tail.copyWith(content: '${tail.content}12345'),
              ];
            });
            await gesture.moveBy(const Offset(0, 12));
            await tester.pump(const Duration(milliseconds: 16));
            final step = (position.pixels - before).abs();
            if (step > maxStep) maxStep = step;
          }
        } finally {
          await gesture.up();
        }
        expect(
          maxStep,
          lessThan(80),
          reason: 'a drag step must not jump through the history',
        );
        // The drag survives every streaming update; lazy extent estimates
        // changing as older tall rows are built must not move the offset.
        expect(position.pixels, greaterThan(500));
        expect(position.pixels, lessThan(1000));
      },
    );

    testWidgets(
      'replacing a message rebuilds that row and removals dispose rows',
      (tester) async {
        await _size(tester);
        final built = <String>[];
        final disposed = <String>[];
        Widget builder(BuildContext context, Message message) {
          built.add(message.id);
          return _DisposeProbe(
            id: message.id,
            onDispose: disposed.add,
            child: SizedBox(
              height: 50,
              child: Text('row ${message.id} ${message.content}'),
            ),
          );
        }

        Message row(int i, String content) => Message(
          id: 'm$i',
          role: 'assistant',
          content: content,
          createdAt: i,
        );

        var messages = [for (var i = 0; i < 6; i++) row(i, 'v1 $i')];
        Widget build() =>
            _app(WorkTimeline(messages: messages, messageBuilder: builder));
        await tester.pumpWidget(build());
        expect(find.text('row m5 v1 5'), findsOneWidget);
        final initial = built.length;

        // Same ID, new Message instance: only this row is replaced.
        messages = [...messages.sublist(0, 5), row(5, 'v2 5')];
        await tester.pumpWidget(build());
        await tester.pump();
        expect(find.text('row m5 v2 5'), findsOneWidget);
        expect(find.text('row m5 v1 5'), findsNothing);
        expect(built.length, initial + 1);
        expect(built.where((id) => id == 'm5').length, 2);

        // Removing rows disposes their mounted state; nothing stale is kept.
        messages = messages.sublist(0, 2);
        await tester.pumpWidget(build());
        await tester.pump();
        expect(find.text('row m0 v1 0'), findsOneWidget);
        expect(disposed, containsAll(<String>['m2', 'm3', 'm4', 'm5']));
      },
    );

    testWidgets('row context updates on locale and theme changes', (
      tester,
    ) async {
      await _size(tester);
      Widget builder(BuildContext context, Message message) {
        final theme = Theme.of(context);
        final language = Localizations.localeOf(context).languageCode;
        return SizedBox(
          height: 50,
          child: Text(
            'row ${message.id} ${theme.brightness.name} $language '
            '${theme.colorScheme.primary}',
          ),
        );
      }

      final messages = [_message(0)];
      Widget build(Locale locale, Brightness brightness) => _app(
        WorkTimeline(messages: messages, messageBuilder: builder),
        locale: locale,
        brightness: brightness,
      );
      await tester.pumpWidget(build(const Locale('en'), Brightness.light));
      final light = tester
          .widget<Text>(find.textContaining('row m0 light en'))
          .data!;
      expect(light, isNotEmpty);

      await tester.pumpWidget(build(const Locale('zh'), Brightness.dark));
      await tester.pumpAndSettle();
      final dark = tester
          .widget<Text>(find.textContaining('row m0 dark zh'))
          .data!;
      expect(dark, isNotEmpty);
      expect(dark, isNot(light));
    });

    testWidgets(
      'replacing the streaming tail message keeps the expanded run card',
      (tester) async {
        await _size(tester);
        final messages = [
          for (var i = 0; i < 4; i++) _message(i),
          _message(
            4,
            role: 'assistant',
            content: 'Answer 4 old',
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
        Widget build() => _app(WorkTimeline(messages: messages));
        await tester.pumpWidget(build());
        await tester.tap(find.text('1 tool step'));
        await tester.pump();
        expect(find.text('all green output'), findsOneWidget);

        // A stream delta replaces the tail message with a new instance of
        // the same ID; the expanded tool state stays with that row.
        messages[4] = messages[4].copyWith(content: 'Answer 4 new');
        await tester.pumpWidget(build());
        await tester.pump();
        expect(find.textContaining('Answer 4 new'), findsOneWidget);
        expect(find.text('all green output'), findsOneWidget);
      },
    );
    testWidgets('inactive rows refresh their child on a parent rebuild', (
      tester,
    ) async {
      await _size(tester);
      final container = ProviderContainer(
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
      );
      addTearDown(container.dispose);
      final messages = [_message(0)];
      Widget build() => UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: appTheme(Brightness.light),
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Scaffold(
            body: TickerMode(
              enabled: false,
              child: WorkTimeline(
                messages: messages,
                messageBuilder: _inactiveRowBuilder,
              ),
            ),
          ),
        ),
      );
      await tester.pumpWidget(build());
      expect(find.text('value one'), findsOneWidget);

      container.read(_inactiveRowValue.notifier).set('two');
      await tester.pump();
      expect(
        find.text('value one'),
        findsOneWidget,
        reason: 'Riverpod pauses the watched value while TickerMode is off',
      );

      // A parent rebuild while the row is inactive refreshes its child with
      // the provider value cached during the pause.
      await tester.pumpWidget(build());
      await tester.pump();
      expect(find.text('value two'), findsOneWidget);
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
            bubbleOf: (message, footer) {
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
        Widget bubbleOf(ThreadMessage message, Widget? footer) {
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
          bubbleOf: (message, footer) => Text('bubble ${message.seq} $suffix'),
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
    testWidgets(
      'inactive thread rows refresh their bubble on a parent rebuild',
      (tester) async {
        await _size(tester);
        final container = ProviderContainer(
          overrides: [clockProvider.overrideWithValue(() => fixedNow)],
        );
        addTearDown(container.dispose);
        final messages = [_threadMessage(1, body: 'Body 1')];
        Widget avatarOf(ThreadMessage _) =>
            const SizedBox.square(dimension: 20);
        Widget build() => UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: appTheme(Brightness.light),
            locale: const Locale('en'),
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            home: Scaffold(
              body: TickerMode(
                enabled: false,
                child: ThreadMessageList(
                  view: ThreadView(messages: messages),
                  avatarOf: avatarOf,
                  bubbleOf: _inactiveBubbleBuilder,
                  onLoadOlder: () {},
                  onNewestShown: () {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpWidget(build());
        expect(find.text('value one'), findsOneWidget);

        container.read(_inactiveRowValue.notifier).set('two');
        await tester.pump();
        expect(
          find.text('value one'),
          findsOneWidget,
          reason: 'Riverpod pauses the watched value while TickerMode is off',
        );

        await tester.pumpWidget(build());
        await tester.pump();
        expect(find.text('value two'), findsOneWidget);
      },
    );
  });
}
