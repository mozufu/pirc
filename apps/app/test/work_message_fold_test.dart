import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/l10n/app_localizations.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/message_search.dart';
import 'package:pirc_app/src/platform/files.dart';
import 'package:pirc_app/src/render_bridge.dart';
import 'package:pirc_app/src/work/timeline.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_render/pirc_render.dart';

import 'support/work_fixtures.dart';

Future<void> _size(
  WidgetTester tester, {
  double width = 375,
  double height = 700,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, height);
  addTearDown(tester.view.reset);
}

Widget _app(Widget child, {List<Override> overrides = const []}) =>
    ProviderScope(
      overrides: [
        clockProvider.overrideWithValue(() => fixedNow),
        ...overrides,
      ],
      child: MaterialApp(
        theme: appTheme(Brightness.light),
        locale: const Locale('en'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: Scaffold(body: child),
      ),
    );

String _lines(int count) =>
    [for (var i = 1; i <= count; i++) 'Status line $i'].join('\u2028');

Message _assistant(
  String id,
  String content, {
  List<ToolCall> tools = const [],
  String? stopReason,
  String? errorMessage,
  bool partial = false,
}) => Message(
  id: id,
  role: 'assistant',
  content: content,
  createdAt: 1,
  tools: tools,
  stopReason: stopReason,
  errorMessage: errorMessage,
  isPartial: partial,
);

void main() {
  testWidgets('12 lines stay open, 13 lines collapse; 12 whole lines preview', (
    tester,
  ) async {
    await _size(tester);
    final messages12 = [_assistant('m12', _lines(12))];
    await tester.pumpWidget(
      _app(WorkTimeline(messages: messages12, sessionId: 's1')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Show full message'), findsNothing);
    expect(
      find.textContaining('Status line 12', findRichText: true),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);

    final messages13 = [_assistant('m13', _lines(13))];
    await tester.pumpWidget(
      _app(WorkTimeline(messages: messages13, sessionId: 's2')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Show full message').hitTestable(), findsOneWidget);
    final bodyHeight = tester.getSize(find.byType(NativeMarkdown).first).height;
    expect(bodyHeight, lessThanOrEqualTo(12 * 24.75 + 0.5));
    await tester.tap(find.text('Show full message'));
    await tester.pumpAndSettle();
    expect(find.text('Collapse').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a malformed Markdown table leaves the message readable', (
    tester,
  ) async {
    await _size(tester);
    const content =
        'Before the table.\n\n'
        '| Name | Qty | Price |\n|---|---|\n| apple | 3 | 1.20 |\n\n'
        'After the table.';
    await tester.pumpWidget(
      _app(
        WorkTimeline(
          messages: [_assistant('table', content)],
          sessionId: 'table',
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byType(ErrorWidget), findsNothing);
    expect(find.byType(Table), findsNothing);
    for (final text in [
      'Before the table.',
      '| Name | Qty | Price |',
      '| apple | 3 | 1.20 |',
      'After the table.',
    ]) {
      expect(
        find.textContaining(text, findRichText: true),
        findsOneWidget,
        reason: 'message is missing "$text"',
      );
    }
  });

  testWidgets('a narrow conversation height lowers the line limit', (
    tester,
  ) async {
    await _size(tester, height: 400);
    for (final pair in [(8, false), (9, true)]) {
      final (count, collapsed) = pair;
      await tester.pumpWidget(
        _app(
          WorkTimeline(
            messages: [_assistant('n$count', _lines(count))],
            sessionId: 'narrow',
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('Show full message'),
        collapsed ? findsOneWidget : findsNothing,
        reason: '$count lines at half of 400',
      );
    }
  });

  testWidgets('a long first block is bounded and later blocks stay whole', (
    tester,
  ) async {
    await _size(tester);
    final code = List.generate(80, (i) => 'code line $i').join('\n');
    final onlyCode = '```text\n$code\n```';
    await tester.pumpWidget(
      _app(
        WorkTimeline(messages: [_assistant('c1', onlyCode)], sessionId: 'code'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Show full message').hitTestable(), findsOneWidget);
    final block = find.byType(NativeCodeBlock);
    expect(block, findsOneWidget);
    expect(tester.getSize(block).height, lessThanOrEqualTo(301));

    final secondCode = List.generate(30, (i) => 'code line $i').join('\n');
    final document = 'Intro paragraph\n\n```text\n$secondCode\n```';
    await tester.pumpWidget(
      _app(
        WorkTimeline(messages: [_assistant('c2', document)], sessionId: 'doc'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Show full message').hitTestable(), findsOneWidget);
    expect(
      find.textContaining('Intro paragraph', findRichText: true),
      findsOneWidget,
    );
    // The later code block does not fit whole and is not shown partially.
    expect(find.byType(NativeCodeBlock), findsNothing);
    expect(
      find.textContaining('code line 29', findRichText: true),
      findsNothing,
    );
  });

  testWidgets('tools, errors and footer cards stay outside the fold', (
    tester,
  ) async {
    await _size(tester);
    await tester.pumpWidget(
      _app(
        WorkTimeline(
          messages: [
            _assistant(
              't1',
              _lines(20),
              tools: const [
                ToolCall(
                  id: 'tool1',
                  name: 'bash',
                  title: 'run tests',
                  status: 'failed',
                  output: 'test output',
                ),
              ],
              stopReason: 'error',
              errorMessage: 'Turn failed visibly',
            ),
          ],
          footer: const [Text('Approval card')],
          sessionId: 'tools',
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Show full message').hitTestable(), findsOneWidget);
    expect(find.text('1 tool step'), findsOneWidget);
    expect(find.text('Turn failed visibly'), findsOneWidget);
    expect(find.text('Approval card'), findsOneWidget);
    await tester.tap(find.text('Show full message'));
    await tester.pumpAndSettle();
    expect(find.text('Collapse'), findsOneWidget);
    expect(find.text('1 tool step'), findsOneWidget);
    expect(find.text('Turn failed visibly'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Approval card'),
      -120,
      scrollable: find.byType(Scrollable),
    );
    expect(find.text('Approval card').hitTestable(), findsOneWidget);
  });

  testWidgets('two messages expand and collapse independently', (tester) async {
    await _size(tester, height: 900);
    await tester.pumpWidget(
      _app(
        WorkTimeline(
          messages: [_assistant('a', _lines(15)), _assistant('b', _lines(16))],
          sessionId: 'two',
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Show full message'), findsNWidgets(2));
    await tester.tap(find.text('Show full message').first);
    await tester.pumpAndSettle();
    expect(find.text('Collapse'), findsOneWidget);
    expect(find.text('Show full message'), findsOneWidget);
    await tester.ensureVisible(find.text('Collapse'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Collapse'));
    await tester.pumpAndSettle();
    expect(find.text('Show full message'), findsNWidgets(2));

    await tester.tap(find.text('Show full message').last);
    await tester.pumpAndSettle();
    expect(find.text('Collapse'), findsOneWidget);
    expect(find.text('Show full message'), findsOneWidget);
  });

  testWidgets('expanding pins the visible message start and keeps it across '
      'a later message and a width change', (tester) async {
    await _size(tester, height: 700);
    final first = _assistant('a', _lines(30));
    await tester.pumpWidget(
      _app(WorkTimeline(messages: [first], sessionId: 'anchor')),
    );
    await tester.pumpAndSettle();
    final topBefore = tester
        .getTopLeft(find.textContaining('Status line 1', findRichText: true))
        .dy;
    final scrollable = find.byType(Scrollable);
    final position = tester.state<ScrollableState>(scrollable).position;
    final offsetBefore = position.pixels;

    await tester.tap(find.text('Show full message'));
    await tester.pumpAndSettle();
    expect(find.text('Collapse'), findsOneWidget);
    final topAfter = tester
        .getTopLeft(find.textContaining('Status line 1', findRichText: true))
        .dy;
    expect(topAfter, closeTo(topBefore, 1.5));
    expect(position.pixels, greaterThan(offsetBefore));

    // A new message does not fold the expanded choice back.
    await tester.pumpWidget(
      _app(
        WorkTimeline(
          messages: [first, _assistant('b', 'A newer message')],
          sessionId: 'anchor',
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Collapse'), findsOneWidget);

    // A width change keeps the manual choice.
    await _size(tester, width: 700, height: 700);
    await tester.pumpWidget(
      _app(
        WorkTimeline(
          messages: [first, _assistant('b', 'A newer message')],
          sessionId: 'anchor',
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Collapse'), findsOneWidget);

    await tester.ensureVisible(find.text('Collapse'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Collapse'));
    await tester.pumpAndSettle();
    expect(find.text('Show full message').hitTestable(), findsOneWidget);
    expect(
      find.textContaining('Status line 1', findRichText: true),
      findsOneWidget,
    );
  });

  testWidgets('streaming stops at the preview and expand shows current text', (
    tester,
  ) async {
    await _size(tester);
    await tester.pumpWidget(
      _app(
        WorkTimeline(
          messages: [_assistant('m', _lines(5), partial: true)],
          sessionId: 'stream',
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Show full message'), findsNothing);

    await tester.pumpWidget(
      _app(
        WorkTimeline(
          messages: [_assistant('m', _lines(20), partial: true)],
          sessionId: 'stream',
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Show full message').hitTestable(), findsOneWidget);
    expect(
      find.textContaining('Status line 20', findRichText: true),
      findsNothing,
    );

    await tester.pumpWidget(
      _app(
        WorkTimeline(
          messages: [_assistant('m', _lines(21), partial: true)],
          sessionId: 'stream',
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Status line 21', findRichText: true),
      findsNothing,
    );
    await tester.tap(find.text('Show full message'));
    await tester.pumpAndSettle();
    expect(find.text('Collapse'), findsOneWidget);
    expect(
      find.textContaining('Status line 21', findRichText: true),
      findsWidgets,
    );
  });

  testWidgets(
    'a search hit expands the folded message and collapse restores it',
    (tester) async {
      await _size(tester);
      final controller = MessageSearchController();
      addTearDown(controller.dispose);
      final source = '${_lines(20)}\u2028Unique release target';
      final messages = [_assistant('hit', source)];
      await tester.pumpWidget(
        _app(
          MessageSearchScope(
            controller: controller,
            messages: [(id: 'hit', text: source)],
            child: WorkTimeline(messages: messages, sessionId: 'search'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Show full message').hitTestable(), findsOneWidget);

      controller.open();
      controller.setQuery('Unique release target');
      await tester.pumpAndSettle();
      expect(find.text('Collapse').hitTestable(), findsOneWidget);
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is RichText &&
              widget.text.toPlainText().contains('Unique release target'),
        ),
        findsOneWidget,
      );

      controller.close();
      await tester.pumpAndSettle();
      expect(find.text('Show full message').hitTestable(), findsOneWidget);
    },
  );

  testWidgets('whole-message copy and share use the complete source', (
    tester,
  ) async {
    await _size(tester);
    final clipboard = <String>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        clipboard.add((call.arguments as Map)['text'] as String);
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    final files = FakeFilesPlatform();
    final source = _lines(30);
    await tester.pumpWidget(
      _app(
        WorkTimeline(messages: [_assistant('copy', source)], sessionId: 'copy'),
        overrides: [filesPlatformProvider.overrideWithValue(files)],
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Show full message').hitTestable(), findsOneWidget);
    await tester.tap(find.byTooltip('Copy whole message'));
    await tester.pump();
    expect(clipboard.single, source);
    await tester.tap(find.byTooltip('Share'));
    await tester.pump();
    expect(files.sharedTexts.single.$1, source);
    expect(files.sharedTexts.single.$2, isNull);
  });
  testWidgets('message menu copies rendered mixed and nested code blocks', (
    tester,
  ) async {
    await _size(tester, width: 700, height: 1000);
    final clipboard = <String>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        clipboard.add((call.arguments as Map)['text'] as String);
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    const first = 'final answer = 42;';
    const second = 'echo "tilde block";';
    const nested = '```\ninside nested fence\n```';
    final source =
        'Intro paragraph\n\n'
        '```dart\n$first\n```\n\n'
        'Middle paragraph\n\n'
        '~~~sh\n$second\n~~~\n\n'
        'Outer paragraph\n\n'
        '````text\n$nested\n````';
    await tester.pumpWidget(
      _app(
        WorkTimeline(
          messages: [_assistant('mixed', source)],
          sessionId: 'mixed-code',
        ),
      ),
    );
    await tester.pumpAndSettle();
    final expand = find.text('Show full message');
    if (expand.evaluate().isNotEmpty) {
      await tester.tap(expand);
      await tester.pumpAndSettle();
    }
    expect(find.byType(NativeCodeBlock), findsNWidgets(3));

    // Pressing a tilde block targets that rendered block, not a regex match.
    final blocks = find.byType(NativeCodeBlock);
    await tester.longPressAt(tester.getCenter(blocks.at(1)));
    await tester.pumpAndSettle();
    expect(find.text('Copy code'), findsOneWidget);
    expect(find.text('Copy code 1'), findsNothing);
    await tester.tap(find.text('Copy code'));
    await tester.pumpAndSettle();
    expect(clipboard, [second]);

    // Pressing outside code blocks falls back to all rendered blocks in
    // document order, including the long fence with nested backticks.
    await tester.longPress(
      find.textContaining('Intro paragraph', findRichText: true),
    );
    await tester.pumpAndSettle();
    expect(find.text('Copy code 1'), findsOneWidget);
    expect(find.text('Copy code 2'), findsOneWidget);
    expect(find.text('Copy code 3'), findsOneWidget);
    await tester.tap(find.text('Copy code 3'));
    await tester.pumpAndSettle();
    expect(clipboard, [second, nested]);

    await tester.longPress(
      find.textContaining('Middle paragraph', findRichText: true),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Copy code 1'));
    await tester.pumpAndSettle();
    expect(clipboard, [second, nested, first]);
  });
}
