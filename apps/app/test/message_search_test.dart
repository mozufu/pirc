import 'dart:collection';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:pirc_app/l10n/app_localizations.dart';
import 'package:pirc_app/src/message_search.dart';
import 'package:pirc_app/src/render_bridge.dart';
import 'package:pirc_render/pirc_render.dart';
import 'package:pirc_ui/pirc_ui.dart';

typedef _Message = ({String id, String text});

Widget _app({
  required MessageSearchController controller,
  required List<_Message> messages,
  Locale locale = const Locale('en'),
  bool long = false,
}) => ProviderScope(
  child: MaterialApp(
    theme: PircTheme.of(Brightness.light),
    locale: locale,
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    home: Scaffold(
      body: MessageSearchScope(
        controller: controller,
        messages: messages,
        child: _TestTimeline(messages: messages, long: long),
      ),
    ),
  ),
);

class _TestTimeline extends StatelessWidget {
  const _TestTimeline({required this.messages, required this.long});

  final List<_Message> messages;
  final bool long;

  @override
  Widget build(BuildContext context) => ListView.builder(
    key: const ValueKey('test-timeline'),
    reverse: true,
    padding: EdgeInsets.zero,
    itemCount: messages.length,
    itemBuilder: (context, index) {
      final message = messages[messages.length - 1 - index];
      return _TestRow(
        key: ValueKey('row-${message.id}'),
        message: message,
        long: long && message.id == 'm2',
      );
    },
  );
}

class _TestRow extends StatelessWidget {
  const _TestRow({super.key, required this.message, required this.long});

  final _Message message;
  final bool long;

  @override
  Widget build(BuildContext context) {
    final expanded = MessageSearchScope.shouldExpand(context, message.id);
    final Widget body;
    if (long) {
      body = expanded
          ? Padding(
              padding: const EdgeInsets.all(8),
              child: Text(message.text, key: ValueKey('text-${message.id}')),
            )
          : SizedBox(
              height: 64,
              child: Align(
                alignment: Alignment.centerLeft,
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Text(
                    message.text.split('\n').first,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            );
    } else {
      body = SizedBox(
        height: 64,
        child: Align(
          alignment: Alignment.centerLeft,
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Text(
              message.text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
      );
    }
    return MessageSearchRow(id: message.id, child: body);
  }
}

String _longBody() => [
  for (var i = 0; i < 80; i++) 'Filler line $i',
  'release candidate 17',
].join('\n');

Finder _paragraphWith(String text) => find.byWidgetPredicate(
  (widget) => widget is RichText && widget.text.toPlainText().contains(text),
);

int _occurrenceStart(String text, String needle, int occurrence) {
  var from = 0;
  var found = -1;
  for (var i = 0; i <= occurrence; i++) {
    found = text.indexOf(needle, from);
    if (found < 0) fail('occurrence $occurrence of "$needle" not found');
    from = found + needle.length;
  }
  return found;
}

Rect _matchRect(
  WidgetTester tester,
  String messageId,
  String text,
  String needle, {
  int occurrence = 0,
}) {
  final paragraph = tester.renderObject<RenderParagraph>(
    find.descendant(
      of: find.byKey(ValueKey('row-$messageId')),
      matching: _paragraphWith(needle),
    ),
  );
  final start = _occurrenceStart(text, needle, occurrence);
  final boxes = paragraph.getBoxesForSelection(
    TextSelection(baseOffset: start, extentOffset: start + needle.length),
  );
  expect(boxes, isNotEmpty);
  return MatrixUtils.transformRect(
    paragraph.getTransformTo(null),
    boxes.last.toRect(),
  );
}

Finder _highlightPaint(String rowId) => find.descendant(
  of: find.byKey(ValueKey('row-$rowId')),
  matching: find.byWidgetPredicate(
    (widget) => widget is CustomPaint && widget.foregroundPainter != null,
  ),
);

Future<Rect?> _paintedHighlight(WidgetTester tester, String rowId) async {
  final paint = _highlightPaint(rowId);
  expect(paint, findsOneWidget);
  final widget = tester.widget<CustomPaint>(paint);
  final size = tester.getSize(paint);
  return tester.runAsync<Rect?>(() async {
    final recorder = ui.PictureRecorder();
    widget.foregroundPainter!.paint(ui.Canvas(recorder), size);
    final picture = recorder.endRecording();
    final image = await picture.toImage(size.width.ceil(), size.height.ceil());
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    image.dispose();
    picture.dispose();
    final rgba = data!.buffer.asUint8List();
    final width = size.width.ceil();
    final height = size.height.ceil();
    int? minX;
    int? minY;
    int? maxX;
    int? maxY;
    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        final alpha = rgba[(y * width + x) * 4 + 3];
        if (alpha == 0) continue;
        minX = minX == null || x < minX ? x : minX;
        minY = minY == null || y < minY ? y : minY;
        maxX = maxX == null || x > maxX ? x : maxX;
        maxY = maxY == null || y > maxY ? y : maxY;
      }
    }
    if (minX == null || minY == null || maxX == null || maxY == null) {
      return null;
    }
    return Rect.fromLTRB(
      minX.toDouble(),
      minY.toDouble(),
      maxX + 1.0,
      maxY + 1.0,
    );
  });
}

void _expectInside(Rect inner, Rect outer) {
  expect(
    inner.center.dx >= outer.left &&
        inner.center.dx <= outer.right &&
        inner.center.dy >= outer.top &&
        inner.center.dy <= outer.bottom,
    isTrue,
    reason: 'match center ${inner.center} should be inside $outer',
  );
}

Future<void> _pressCtrlF(WidgetTester tester) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  await tester.sendKeyDownEvent(LogicalKeyboardKey.keyF);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.keyF);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  await tester.pumpAndSettle();
}

/// Counts the messages anyone reads from it.
class _CountingList extends ListBase<_Message> {
  _CountingList(this._items);
  final List<_Message> _items;
  int reads = 0;
  @override
  int get length => _items.length;
  @override
  set length(int value) => _items.length = value;
  @override
  _Message operator [](int index) {
    reads++;
    return _items[index];
  }

  @override
  void operator []=(int index, _Message value) => _items[index] = value;
}

void main() {
  testWidgets('a closed search reads no message and finds them once opened', (
    tester,
  ) async {
    final controller = MessageSearchController();
    addTearDown(controller.dispose);
    final lists = <_CountingList>[];
    late StateSetter rebuild;
    var text = 'alpha';
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          theme: PircTheme.of(Brightness.light),
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                rebuild = setState;
                final messages = _CountingList([(id: 'a', text: text)]);
                lists.add(messages);
                return MessageSearchScope(
                  controller: controller,
                  messages: messages,
                  child: const SizedBox.expand(),
                );
              },
            ),
          ),
        ),
      ),
    );
    rebuild(() => text = 'alpha beta');
    await tester.pump();
    expect([for (final list in lists) list.reads], everyElement(0));

    controller.open();
    controller.setQuery('beta');
    await tester.pump();
    expect(controller.matches, hasLength(1));
  });

  test(
    'controller finds every occurrence oldest first and keeps the match',
    () {
      final controller = MessageSearchController();
      addTearDown(controller.dispose);
      const messages = <_Message>[
        (id: 'a', text: 'Alpha beta ALPHA'),
        (id: 'b', text: 'beta alpha'),
      ];
      controller.open();
      controller.updateMessages(messages);
      controller.setQuery('alpha');
      expect(controller.matches, const [
        MessageSearchMatch(messageId: 'a', start: 0, end: 5),
        MessageSearchMatch(messageId: 'a', start: 11, end: 16),
        MessageSearchMatch(messageId: 'b', start: 5, end: 10),
      ]);
      expect(controller.currentIndex, 0);
      final serial = controller.navigationSerial;

      controller.nextMatch();
      expect(controller.currentIndex, 1);
      controller.nextMatch();
      expect(controller.currentIndex, 2);
      controller.nextMatch();
      expect(controller.currentIndex, 0);
      controller.previousMatch();
      expect(controller.currentIndex, 2);
      expect(controller.navigationSerial, greaterThan(serial));

      controller.setQuery('beta');
      expect(
        controller.current,
        const MessageSearchMatch(messageId: 'a', start: 6, end: 10),
      );

      // An older page arrives before the current match: the index moves, the
      // selection and its navigation state stay on the same occurrence.
      final before = controller.navigationSerial;
      controller.updateMessages(const [
        (id: 'z', text: 'beta from before'),
        (id: 'a', text: 'Alpha beta ALPHA'),
        (id: 'b', text: 'beta alpha'),
      ]);
      expect(controller.matches, hasLength(3));
      expect(controller.currentIndex, 1);
      expect(
        controller.current,
        const MessageSearchMatch(messageId: 'a', start: 6, end: 10),
      );
      expect(controller.navigationSerial, before);

      controller.close();
      expect(controller.isOpen, isFalse);
      expect(controller.query, isEmpty);
      expect(controller.matches, isEmpty);
      expect(controller.current, isNull);
    },
  );

  testWidgets(
    'a collapsed old hit expands and the exact last line is visible',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(375, 600);
      addTearDown(tester.view.reset);

      const needle = 'release candidate 17';
      final body = _longBody();
      final messages = <_Message>[
        (id: 'm0', text: 'Oldest message'),
        (id: 'm1', text: 'A message between'),
        (id: 'm2', text: body),
        for (var i = 3; i < 70; i++) (id: 'm$i', text: 'Ordinary message $i'),
      ];
      final controller = MessageSearchController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _app(controller: controller, messages: messages, long: true),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('text-m2')), findsNothing);
      expect(find.byKey(const ValueKey('row-m2')), findsNothing);

      controller.open();
      controller.setQuery(needle);
      await tester.pumpAndSettle();

      expect(find.text('1 of 1'), findsOneWidget);
      expect(find.byKey(const ValueKey('row-m2')), findsOneWidget);
      expect(find.byKey(const ValueKey('text-m2')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('row-m2')),
          matching: _paragraphWith(needle),
        ),
        findsOneWidget,
      );
      final viewport = tester.getRect(
        find.byKey(const ValueKey('test-timeline')),
      );
      final match = _matchRect(tester, 'm2', body, needle);
      _expectInside(match, viewport);
      expect(
        find.byType(MessageSearchRow).evaluate().length,
        lessThan(messages.length),
      );
    },
  );

  testWidgets(
    'the current match is painted at its text range and clears on close',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(375, 600);
      addTearDown(tester.view.reset);
      const needle = 'release candidate 17';
      final body = [
        for (var i = 0; i < 70; i++)
          i == 8 || i == 64 ? needle : 'Filler line $i',
      ].join('\n');
      final messages = <_Message>[(id: 'm2', text: body)];
      final controller = MessageSearchController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _app(controller: controller, messages: messages, long: true),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('text-m2')), findsNothing);

      controller.open();
      controller.setQuery(needle);
      await tester.pumpAndSettle();
      expect(find.text('1 of 2'), findsOneWidget);

      Future<void> expectHighlightAt(int occurrence) async {
        final row = find.byKey(const ValueKey('row-m2'));
        final rowTopLeft = tester.getTopLeft(row);
        final local = _matchRect(
          tester,
          'm2',
          body,
          needle,
          occurrence: occurrence,
        ).shift(-rowTopLeft);
        final painted = await _paintedHighlight(tester, 'm2');
        expect(painted, isNotNull);
        final rect = painted!;
        final allowed = Rect.fromLTRB(
          local.left - 4,
          local.top - 3,
          local.right + 4,
          local.bottom + 3,
        );
        expect(allowed.intersect(rect).width, closeTo(rect.width, 0.01));
        expect(allowed.intersect(rect).height, closeTo(rect.height, 0.01));
        expect(rect.contains(local.center), isTrue);
        expect(rect.height, lessThan(local.height + 8));
      }

      await expectHighlightAt(0);
      controller.nextMatch();
      await tester.pumpAndSettle();
      expect(find.text('2 of 2'), findsOneWidget);
      await expectHighlightAt(1);

      controller.close();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('text-m2')), findsNothing);
      expect(await _paintedHighlight(tester, 'm2'), isNull);
    },
  );

  testWidgets(
    'next and previous reveal unbuilt matches and collapse the old one',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(375, 600);
      addTearDown(tester.view.reset);

      final messages = <_Message>[
        for (var i = 0; i < 60; i++)
          (
            id: 'm$i',
            text: switch (i) {
              5 => 'first hit here',
              24 => 'second hit here',
              48 => 'third hit here',
              _ => 'message $i',
            },
          ),
      ];
      final controller = MessageSearchController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(_app(controller: controller, messages: messages));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('row-m5')), findsNothing);

      controller.open();
      controller.setQuery('hit');
      await tester.pumpAndSettle();
      final timeline = find.byKey(const ValueKey('test-timeline'));
      final viewport = tester.getRect(timeline);
      expect(find.text('1 of 3'), findsOneWidget);
      _expectInside(
        _matchRect(tester, 'm5', messages[5].text, 'hit'),
        viewport,
      );

      await tester.tap(find.byKey(const ValueKey('message-search-next')));
      await tester.pumpAndSettle();
      expect(find.text('2 of 3'), findsOneWidget);
      _expectInside(
        _matchRect(tester, 'm24', messages[24].text, 'hit'),
        viewport,
      );

      await tester.tap(find.byKey(const ValueKey('message-search-previous')));
      await tester.pumpAndSettle();
      expect(find.text('1 of 3'), findsOneWidget);
      _expectInside(
        _matchRect(tester, 'm5', messages[5].text, 'hit'),
        viewport,
      );
    },
  );

  testWidgets('a match across bold text and inline code is marked whole', (
    tester,
  ) async {
    const source = 'first `make all` here\n\nrun `make all` **right** now';
    final controller = MessageSearchController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: appTheme(Brightness.light),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Scaffold(
            body: MessageSearchScope(
              controller: controller,
              messages: const [(id: 'm1', text: source)],
              textOf: const {'m1': NativeMarkdown.visibleText},
              child: ListView(
                children: const [
                  MessageSearchRow(
                    key: ValueKey('row-m1'),
                    id: 'm1',
                    child: NativeMarkdown(source: source),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    controller.open();
    controller.setQuery('run make all right now');
    await tester.pumpAndSettle();
    expect(find.text('1 of 1'), findsOneWidget);
    final origin = tester.getTopLeft(find.byKey(const ValueKey('row-m1')));
    final code = tester
        .getRect(find.text('make all', findRichText: true).last)
        .shift(-origin);
    final painted = (await _paintedHighlight(tester, 'm1'))!;
    expect(painted.left, lessThan(code.left - 10));
    expect(painted.right, greaterThan(code.right + 10));
    expect(painted.contains(code.center), isTrue);

    controller.setQuery('make all');
    await tester.pumpAndSettle();
    controller.nextMatch();
    await tester.pumpAndSettle();
    expect(find.text('2 of 2'), findsOneWidget);
    expect((await _paintedHighlight(tester, 'm1'))!.top, closeTo(code.top, 6));
  });

  testWidgets('Ctrl/Cmd+F opens the bar and Escape closes it', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(375, 600);
    addTearDown(tester.view.reset);
    final controller = MessageSearchController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _app(
        controller: controller,
        messages: const [(id: 'a', text: 'hello world')],
      ),
    );
    await tester.pumpAndSettle();

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.keyF);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.keyF);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(controller.isOpen, isTrue);
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is TextField &&
            widget.decoration?.hintText == 'Search messages',
      ),
      findsOneWidget,
    );

    await tester.enterText(
      find.byKey(const ValueKey('message-search-field')),
      'hello',
    );
    await tester.pumpAndSettle();
    expect(find.text('1 of 1'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(controller.isOpen, isFalse);
    expect(find.byKey(const ValueKey('message-search-bar')), findsNothing);
  });

  testWidgets(
    'hidden branches and editors in another pane do not claim the shortcuts',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(900, 600);
      addTearDown(tester.view.reset);
      final hidden = MessageSearchController();
      final visible = MessageSearchController();
      addTearDown(hidden.dispose);
      addTearDown(visible.dispose);
      const hiddenMessages = <_Message>[(id: 'h', text: 'hidden')];
      const visibleMessages = <_Message>[(id: 'v', text: 'visible')];
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: PircTheme.of(Brightness.light),
            locale: const Locale('en'),
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            home: Scaffold(
              body: Row(
                children: [
                  Expanded(
                    child: Scaffold(
                      body: Center(
                        child: TextField(
                          key: const ValueKey('list-editor'),
                          decoration: const InputDecoration(hintText: 'list'),
                        ),
                      ),
                    ),
                  ),
                  Expanded(
                    child: Scaffold(
                      body: TickerMode(
                        enabled: false,
                        child: MessageSearchScope(
                          controller: hidden,
                          messages: hiddenMessages,
                          child: const SizedBox.expand(),
                        ),
                      ),
                    ),
                  ),
                  Expanded(
                    child: Scaffold(
                      body: TickerMode(
                        enabled: true,
                        child: MessageSearchScope(
                          controller: visible,
                          messages: visibleMessages,
                          child: const Center(
                            child: TextField(
                              key: ValueKey('conversation-editor'),
                              decoration: InputDecoration(hintText: 'reply'),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await _pressCtrlF(tester);
      expect(hidden.isOpen, isFalse);
      expect(visible.isOpen, isTrue);
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is TextField &&
              widget.decoration?.hintText == 'Search messages',
        ),
        findsOneWidget,
      );

      // Focus an editor in the persistent list pane while the conversation
      // search is open: Escape belongs to that editor, not the conversation.
      await tester.tap(find.byKey(const ValueKey('list-editor')));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(visible.isOpen, isTrue);

      visible.close();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('list-editor')));
      await tester.pumpAndSettle();
      await _pressCtrlF(tester);
      expect(visible.isOpen, isFalse);

      // An editor in the conversation page but outside the scope (the
      // composer) still uses the conversation shortcut.
      await tester.tap(find.byKey(const ValueKey('conversation-editor')));
      await tester.pumpAndSettle();
      await _pressCtrlF(tester);
      expect(visible.isOpen, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(visible.isOpen, isFalse);
    },
  );

  testWidgets('system back closes the search before leaving the conversation', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(375, 600);
    addTearDown(tester.view.reset);
    final controller = MessageSearchController();
    addTearDown(controller.dispose);
    const messages = <_Message>[(id: 'a', text: 'hello world')];
    final router = GoRouter(
      initialLocation: '/list',
      routes: [
        GoRoute(
          path: '/list',
          builder: (context, state) =>
              const Scaffold(body: Center(child: Text('list page'))),
        ),
        GoRoute(
          path: '/chat',
          builder: (context, state) => Scaffold(
            body: MessageSearchScope(
              controller: controller,
              messages: messages,
              child: const _TestTimeline(messages: messages, long: false),
            ),
          ),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp.router(
          routerConfig: router,
          theme: PircTheme.of(Brightness.light),
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
        ),
      ),
    );
    await tester.pumpAndSettle();
    router.push('/chat');
    await tester.pumpAndSettle();
    controller.open();
    controller.setQuery('hello');
    await tester.pumpAndSettle();
    expect(find.text('1 of 1'), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(controller.isOpen, isFalse);
    expect(find.byKey(const ValueKey('test-timeline')), findsOneWidget);
    expect(find.text('list page'), findsNothing);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('list page'), findsOneWidget);
  });

  testWidgets('empty matches and the localized bar labels', (tester) async {
    final controller = MessageSearchController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _app(
        controller: controller,
        messages: const [(id: 'a', text: 'hello world')],
        locale: const Locale('zh', 'TW'),
      ),
    );
    await tester.pumpAndSettle();
    controller.open();
    await tester.pumpAndSettle();
    expect(find.byTooltip('上一筆'), findsOneWidget);
    expect(find.byTooltip('下一筆'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('message-search-field')),
      'missing',
    );
    await tester.pumpAndSettle();
    expect(find.text('找不到符合的訊息'), findsOneWidget);
  });
}
