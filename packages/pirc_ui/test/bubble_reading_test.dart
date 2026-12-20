import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_ui/pirc_ui.dart';

Future<void> _pump(
  WidgetTester tester,
  Widget child, {
  Size size = const Size(375, 900),
  PircMotionPreference motion = PircMotionPreference.full,
  double textScale = 1.0,
  bool systemReduced = false,
  Brightness brightness = Brightness.light,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: PircTheme.of(brightness),
      builder: (context, appChild) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(textScale),
          disableAnimations: systemReduced,
        ),
        child: PircMotionScope(preference: motion, child: appChild!),
      ),
      home: Scaffold(
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: SizedBox(
            width: size.width - 32,
            child: KeyedSubtree(key: UniqueKey(), child: child),
          ),
        ),
      ),
    ),
  );
}

class _ReadingHost extends StatefulWidget {
  const _ReadingHost({
    required this.text,
    this.viewportHeight = 900,
    this.reveal = false,
    this.meta,
    this.onChanged,
    this.onCopyWhole,
    this.copyWholeLabel,
    this.shareLabel = 'Share message',
    this.onShareWhole,
    this.mine = false,
  });

  final Object text;
  final double viewportHeight;
  final bool reveal;
  final String? meta;
  final ValueChanged<bool>? onChanged;
  final VoidCallback? onCopyWhole;
  final String? copyWholeLabel;
  final String? shareLabel;
  final VoidCallback? onShareWhole;
  final bool mine;

  @override
  State<_ReadingHost> createState() => _ReadingHostState();
}

class _ReadingHostState extends State<_ReadingHost> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    return BubbleReading(
      viewportHeight: widget.viewportHeight,
      expanded: _expanded,
      onExpandedChanged: (value) {
        widget.onChanged?.call(value);
        setState(() => _expanded = value);
      },
      expandLabel: 'Show full message',
      collapseLabel: 'Collapse',
      reveal: widget.reveal,
      onCopyWhole: widget.onCopyWhole,
      copyWholeLabel: widget.copyWholeLabel,
      shareLabel: widget.shareLabel,
      onShareWhole: widget.onShareWhole,
      child: widget.mine
          ? Bubble.mine(text: widget.text, meta: widget.meta)
          : Bubble(text: widget.text, meta: widget.meta),
    );
  }
}

Text _bodyTextWidget(WidgetTester tester) {
  final bubble = find.byType(Bubble);
  final texts = find.descendant(of: bubble, matching: find.byType(Text));
  return tester.widget<Text>(texts.first);
}

String _visibleText(WidgetTester tester) {
  final text = _bodyTextWidget(tester);
  if (text.data != null) return text.data!;
  return text.textSpan!.toPlainText(
    includeSemanticsLabels: false,
    includePlaceholders: false,
  );
}

String _numberedLines(int count, {int start = 1}) =>
    List.generate(count, (index) => 'Line ${start + index}').join('\n');

const _revealCaret = ValueKey('bubble-reveal-caret');

Future<void> _finishReveal(WidgetTester tester) async {
  for (var i = 0; i < 100; i++) {
    if (find.byKey(_revealCaret).evaluate().isEmpty) break;
    await tester.pump(const Duration(milliseconds: 50));
  }
  await tester.pump();
}

void main() {
  testWidgets(
    'without BubbleReading a bubble keeps its exact body and layout',
    (tester) async {
      const text = 'Hello there';
      await _pump(tester, const Bubble(text: text, meta: 'Woke Tester'));
      final plainRect = tester.getRect(find.text(text));
      final plainBubble = tester.getSize(find.byType(Bubble));
      expect(find.byType(SelectionArea), findsNothing);
      expect(find.text('Woke Tester'), findsOneWidget);

      await _pump(tester, const _ReadingHost(text: text, meta: 'Woke Tester'));
      expect(find.text(text), findsOneWidget);
      expect(find.text('Woke Tester'), findsOneWidget);
      expect(find.text('Show full message'), findsNothing);
      expect(find.byType(SelectionArea), findsOneWidget);
      expect(tester.getRect(find.text(text)), plainRect);
      expect(tester.getSize(find.byType(Bubble)), plainBubble);
    },
  );

  testWidgets('a short mention bubble keeps its Text.rich and mention style', (
    tester,
  ) async {
    await _pump(
      tester,
      Builder(
        builder: (context) => _ReadingHost(
          text: TextSpan(
            children: [
              Bubble.mention(context, '@Tester'),
              const TextSpan(text: ' is ready'),
            ],
          ),
        ),
      ),
    );
    expect(find.text('Show full message'), findsNothing);
    final widget = _bodyTextWidget(tester);
    expect(widget.textSpan?.toPlainText(), '@Tester is ready');
    final mention = widget.textSpan! as TextSpan;
    final first = mention.children!.first as TextSpan;
    final light = PircTheme.colors(Brightness.light);
    expect(first.style?.color, light['accent.pressed']);
    expect(first.style?.fontWeight, FontWeight.w600);
    expect(_visibleText(tester), '@Tester is ready');
  });

  testWidgets('12 visual lines stay whole and 13 fold on a whole line', (
    tester,
  ) async {
    final twelve = _numberedLines(12);
    await _pump(tester, _ReadingHost(text: twelve, meta: 'Woke Tester'));
    expect(find.text('Show full message'), findsNothing);
    expect(_visibleText(tester), twelve);
    expect(find.text('Woke Tester'), findsOneWidget);

    final changes = <bool>[];
    final thirteen = _numberedLines(13);
    await _pump(
      tester,
      _ReadingHost(text: thirteen, meta: 'Woke Tester', onChanged: changes.add),
    );
    expect(find.text('Show full message'), findsOneWidget);
    expect(_visibleText(tester), _numberedLines(12));
    expect(_bodyTextWidget(tester).overflow, isNull);
    expect(find.text('Woke Tester'), findsOneWidget);
    expect(find.textContaining('Line 13'), findsNothing);

    await tester.tap(find.text('Show full message'));
    await tester.pumpAndSettle();
    expect(changes, [true]);
    expect(find.text('Collapse'), findsOneWidget);
    expect(_visibleText(tester), thirteen);
    expect(find.text('Woke Tester'), findsOneWidget);

    await tester.tap(find.text('Collapse'));
    await tester.pumpAndSettle();
    expect(changes, [true, false]);
    expect(find.text('Show full message'), findsOneWidget);
    expect(_visibleText(tester), _numberedLines(12));
    expect(find.text('Woke Tester'), findsOneWidget);
  });

  testWidgets('own messages fold through the same body', (tester) async {
    final changes = <bool>[];
    await _pump(
      tester,
      _ReadingHost(
        text: _numberedLines(13),
        mine: true,
        onChanged: changes.add,
      ),
    );
    expect(find.text('Show full message'), findsOneWidget);
    expect(_visibleText(tester), _numberedLines(12));
    await tester.tap(find.text('Show full message'));
    await tester.pumpAndSettle();
    expect(changes, [true]);
    expect(find.text('Collapse'), findsOneWidget);
    expect(_visibleText(tester), _numberedLines(13));
  });

  testWidgets(
    'the stable viewport half-height and a minimum of 3 lines apply',
    (tester) async {
      await _pump(
        tester,
        _ReadingHost(text: _numberedLines(10), viewportHeight: 400),
      );
      expect(find.text('Show full message'), findsOneWidget);
      expect(_visibleText(tester), _numberedLines(9));

      await _pump(
        tester,
        _ReadingHost(text: _numberedLines(4), viewportHeight: 100),
      );
      expect(find.text('Show full message'), findsOneWidget);
      expect(_visibleText(tester), _numberedLines(3));

      await _pump(
        tester,
        _ReadingHost(text: _numberedLines(3), viewportHeight: 100),
      );
      expect(find.text('Show full message'), findsNothing);
      expect(_visibleText(tester), _numberedLines(3));
    },
  );

  testWidgets('large text scale reduces the line budget by actual height', (
    tester,
  ) async {
    await _pump(
      tester,
      _ReadingHost(text: _numberedLines(8), viewportHeight: 500),
      textScale: 1.5,
    );
    expect(find.text('Show full message'), findsOneWidget);
    expect(_visibleText(tester), _numberedLines(7));

    await _pump(
      tester,
      _ReadingHost(text: _numberedLines(7), viewportHeight: 500),
      textScale: 1.5,
    );
    expect(find.text('Show full message'), findsNothing);
    expect(_visibleText(tester), _numberedLines(7));
  });

  testWidgets('a narrow content width wraps and reaches the line limit', (
    tester,
  ) async {
    final text = List.filled(30, 'word').join(' ');
    await _pump(tester, _ReadingHost(text: text), size: const Size(150, 900));
    expect(find.text('Show full message'), findsOneWidget);

    await _pump(tester, _ReadingHost(text: text));
    expect(find.text('Show full message'), findsNothing);
    expect(_visibleText(tester), text);
  });

  testWidgets('rich spans keep mention style, links and whole emoji on fold', (
    tester,
  ) async {
    final recognizer = TapGestureRecognizer();
    addTearDown(recognizer.dispose);
    await _pump(
      tester,
      Builder(
        builder: (context) => _ReadingHost(
          text: TextSpan(
            children: [
              Bubble.mention(context, '@Tester'),
              const TextSpan(text: ' '),
              TextSpan(text: 'x.test', recognizer: recognizer),
              TextSpan(text: '\n${_numberedLines(12, start: 2)}'),
            ],
          ),
        ),
      ),
    );
    expect(find.text('Show full message'), findsOneWidget);
    final widget = _bodyTextWidget(tester);
    final span = widget.textSpan! as TextSpan;
    final visible = span.toPlainText(
      includeSemanticsLabels: false,
      includePlaceholders: false,
    );
    expect(visible, startsWith('@Tester x.test'));
    expect(visible, endsWith('Line 12'));
    expect(visible, isNot(contains('Line 13')));
    final all = <TextSpan>[];
    void collect(InlineSpan node) {
      if (node is TextSpan) {
        all.add(node);
        for (final child in node.children ?? const <InlineSpan>[]) {
          collect(child);
        }
      }
    }

    collect(span);
    expect(
      all.any((part) => part.text == '@Tester'),
      isTrue,
      reason: 'mention span stays styled and whole',
    );
    expect(
      all.any(
        (part) =>
            part.recognizer != null && (part.text ?? '').contains('x.test'),
      ),
      isTrue,
      reason: 'link range keeps its recognizer',
    );
    expect(
      all.any((part) => part.style?.fontWeight == FontWeight.w600),
      isTrue,
    );
  });

  testWidgets('emoji stay whole at the fold and in grapheme reveal batches', (
    tester,
  ) async {
    const emoji = '👨‍👩‍👧‍👦';
    final folded = List.filled(13, emoji).join('\n');
    await _pump(tester, _ReadingHost(text: folded));
    expect(_visibleText(tester), List.filled(12, emoji).join('\n'));

    await _pump(
      tester,
      _ReadingHost(text: List.filled(10, emoji).join(), reveal: true),
    );
    expect(_visibleText(tester), '$emoji$emoji');
    expect(find.byKey(_revealCaret), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 50));
    expect(_visibleText(tester), '$emoji$emoji$emoji$emoji');
    await tester.pumpAndSettle();
    expect(_visibleText(tester), List.filled(10, emoji).join());
    expect(find.byKey(_revealCaret), findsNothing);
  });

  testWidgets('reveal shows batches, tap finishes, and selection stays', (
    tester,
  ) async {
    const reply = 'The quick brown fox jumps over the lazy dog.';
    await _pump(tester, _ReadingHost(text: reply, reveal: true));
    expect(_visibleText(tester), 'Th');
    expect(find.byKey(_revealCaret), findsOneWidget);
    expect(find.text(reply), findsNothing);

    await tester.pump(const Duration(milliseconds: 50));
    expect(_visibleText(tester), 'The ');
    expect(find.byKey(_revealCaret), findsOneWidget);

    final bodyText = find
        .descendant(of: find.byType(Bubble), matching: find.byType(Text))
        .first;
    await tester.tapAt(tester.getTopLeft(bodyText) + const Offset(4, 6));
    await tester.pump();
    expect(_visibleText(tester), reply);
    expect(find.byKey(_revealCaret), findsNothing);
    expect(find.text(reply), findsOneWidget);
    await tester.pumpAndSettle();
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('reveal finishes naturally and does not replay on rebuilds', (
    tester,
  ) async {
    const reply = 'The quick brown fox jumps over the lazy dog.';
    final rebuild = ValueNotifier<int>(0);
    addTearDown(rebuild.dispose);
    await _pump(
      tester,
      ValueListenableBuilder<int>(
        valueListenable: rebuild,
        builder: (context, value, _) => _ReadingHost(text: reply, reveal: true),
      ),
    );
    expect(_visibleText(tester), 'Th');
    await tester.pump(const Duration(milliseconds: 50));
    expect(_visibleText(tester), 'The ');
    await tester.pump(const Duration(milliseconds: 50));
    expect(_visibleText(tester), 'The qu');

    rebuild.value++;
    await tester.pump();
    expect(_visibleText(tester), 'The qu');
    expect(find.byKey(_revealCaret), findsOneWidget);

    await _finishReveal(tester);
    expect(_visibleText(tester), reply);
    expect(find.byKey(_revealCaret), findsNothing);

    rebuild.value++;
    await tester.pump();
    expect(_visibleText(tester), reply);
    expect(find.byKey(_revealCaret), findsNothing);
    await tester.pump(const Duration(milliseconds: 100));
    expect(_visibleText(tester), reply);
  });

  testWidgets('reduced motion, off motion and system limits skip reveal', (
    tester,
  ) async {
    const reply = 'The quick brown fox jumps over the lazy dog.';
    for (final option in [
      (PircMotionPreference.reduced, false),
      (PircMotionPreference.off, false),
      (PircMotionPreference.full, true),
    ]) {
      await _pump(
        tester,
        const _ReadingHost(text: reply, reveal: true),
        motion: option.$1,
        systemReduced: option.$2,
      );
      expect(_visibleText(tester), reply);
      expect(find.byKey(_revealCaret), findsNothing);
      expect(find.text(reply), findsOneWidget);
    }
  });

  testWidgets('a motion change mid-reveal completes and does not replay', (
    tester,
  ) async {
    const reply = 'The quick brown fox jumps over the lazy dog.';
    final preference = ValueNotifier(PircMotionPreference.full);
    addTearDown(preference.dispose);
    await _pump(
      tester,
      ValueListenableBuilder<PircMotionPreference>(
        valueListenable: preference,
        builder: (context, value, _) => PircMotionScope(
          preference: value,
          child: const _ReadingHost(text: reply, reveal: true),
        ),
      ),
    );
    expect(_visibleText(tester), 'Th');
    await tester.pump(const Duration(milliseconds: 50));
    expect(_visibleText(tester), 'The ');

    preference.value = PircMotionPreference.reduced;
    await tester.pump();
    expect(_visibleText(tester), reply);
    expect(find.byKey(_revealCaret), findsNothing);

    preference.value = PircMotionPreference.full;
    await tester.pump();
    expect(_visibleText(tester), reply);
    expect(find.byKey(_revealCaret), findsNothing);
    await tester.pump(const Duration(milliseconds: 100));
    expect(_visibleText(tester), reply);
  });

  testWidgets('widget/block spans appear whole in reveal, not split', (
    tester,
  ) async {
    const blockKey = ValueKey('inline-block');
    await _pump(
      tester,
      const _ReadingHost(
        text: TextSpan(
          children: [
            TextSpan(text: 'ab'),
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: SizedBox(key: blockKey, width: 20, height: 20),
            ),
            TextSpan(text: 'cdefghijklmnopqrstuvwxyz'),
          ],
        ),
        reveal: true,
      ),
    );
    expect(find.byKey(blockKey), findsNothing);
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byKey(blockKey), findsOneWidget);
    expect(tester.getSize(find.byKey(blockKey)), const Size(20, 20));
    expect(find.byKey(_revealCaret), findsOneWidget);
    await _finishReveal(tester);
    expect(find.byKey(blockKey), findsOneWidget);
    expect(find.byKey(_revealCaret), findsNothing);
  });

  testWidgets(
    'changing reveal false to true on the same text does not replay',
    (tester) async {
      const reply = 'The quick brown fox jumps over the lazy dog.';
      final reveal = ValueNotifier<bool>(false);
      addTearDown(reveal.dispose);
      await _pump(
        tester,
        ValueListenableBuilder<bool>(
          valueListenable: reveal,
          builder: (context, value, _) =>
              _ReadingHost(text: reply, reveal: value),
        ),
      );
      expect(_visibleText(tester), reply);
      expect(find.byKey(_revealCaret), findsNothing);
      reveal.value = true;
      await tester.pump();
      expect(_visibleText(tester), reply);
      expect(find.byKey(_revealCaret), findsNothing);
      await tester.pump(const Duration(milliseconds: 100));
      expect(_visibleText(tester), reply);
    },
  );

  testWidgets('the reveal exposes the whole label once, never per character', (
    tester,
  ) async {
    const reply = 'The quick brown fox jumps over the lazy dog.';
    final handle = tester.ensureSemantics();
    await _pump(tester, const _ReadingHost(text: reply, reveal: true));
    expect(find.bySemanticsLabel(reply), findsOneWidget);
    expect(find.bySemanticsLabel('Th'), findsNothing);
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.bySemanticsLabel(reply), findsOneWidget);
    expect(find.bySemanticsLabel('The '), findsNothing);
    await _finishReveal(tester);
    expect(find.bySemanticsLabel(reply), findsOneWidget);
    handle.dispose();
  });

  testWidgets('Show full message during reveal shows all received text now', (
    tester,
  ) async {
    final text = _numberedLines(13);
    await _pump(tester, _ReadingHost(text: text, reveal: true));
    expect(find.byKey(_revealCaret), findsOneWidget);
    await tester.tap(find.text('Show full message'));
    await tester.pumpAndSettle();
    expect(find.text('Collapse'), findsOneWidget);
    expect(_visibleText(tester), text);
    expect(find.byKey(_revealCaret), findsNothing);
  });

  testWidgets('collapsed hidden content is absent from focus and semantics', (
    tester,
  ) async {
    const hiddenKey = ValueKey('hidden-block');
    final focus = FocusNode(debugLabel: 'hidden');
    addTearDown(focus.dispose);
    final handle = tester.ensureSemantics();
    final text = TextSpan(
      children: [
        TextSpan(text: '${_numberedLines(12)}\n'),
        WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: Focus(
            focusNode: focus,
            child: const SizedBox(key: hiddenKey, width: 20, height: 20),
          ),
        ),
      ],
    );
    await _pump(tester, _ReadingHost(text: text));
    expect(find.text('Show full message'), findsOneWidget);
    expect(find.byKey(hiddenKey, skipOffstage: false), findsNothing);
    expect(focus.hasFocus, isFalse);
    await tester.tap(find.text('Show full message'));
    await tester.pumpAndSettle();
    expect(find.byKey(hiddenKey), findsOneWidget);
    expect(_visibleText(tester), '${_numberedLines(12)}\n');
    handle.dispose();
  });

  testWidgets(
    'selection toolbar offers whole copy and share, partial copy stays',
    (tester) async {
      var copied = 0;
      var shared = 0;
      await _pump(
        tester,
        _ReadingHost(
          text: 'Hello world',
          meta: 'Woke Tester',
          onCopyWhole: () => copied++,
          copyWholeLabel: 'Copy whole message',
          shareLabel: 'Share message',
          onShareWhole: () => shared++,
        ),
      );
      expect(find.byType(SelectionArea), findsOneWidget);
      await tester.longPress(find.text('Hello world'));
      await tester.pumpAndSettle();
      expect(find.text('Copy whole message'), findsOneWidget);
      expect(find.text('Share message'), findsOneWidget);
      expect(find.text('Copy'), findsOneWidget);
      await tester.tap(find.text('Copy whole message'));
      await tester.pumpAndSettle();
      expect(copied, 1);
      expect(find.text('Copy whole message'), findsNothing);

      await tester.longPress(find.text('Hello world'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Share message'));
      await tester.pumpAndSettle();
      expect(shared, 1);
      expect(copied, 1);
    },
  );

  testWidgets('a link or mention crossing the preview cut is not split', (
    tester,
  ) async {
    final recognizer = TapGestureRecognizer();
    addTearDown(recognizer.dispose);
    const link = 'LINKLINKLINKLINKLINKLINK';
    await _pump(
      tester,
      Builder(
        builder: (context) => _ReadingHost(
          text: TextSpan(
            children: [
              TextSpan(text: '${_numberedLines(11)}\nLine 12 '),
              TextSpan(text: link, recognizer: recognizer),
              const TextSpan(text: '\nLine 13'),
            ],
          ),
        ),
      ),
    );
    expect(find.text('Show full message'), findsOneWidget);
    final linkWidget = _bodyTextWidget(tester);
    final linkSpan = linkWidget.textSpan!;
    final linkVisible = linkSpan.toPlainText(
      includeSemanticsLabels: false,
      includePlaceholders: false,
    );
    expect(linkVisible, endsWith('Line 12 '));
    expect(linkVisible, isNot(contains('LINK')));
    final linkParts = <TextSpan>[];
    void collectLink(InlineSpan node) {
      if (node is TextSpan) {
        linkParts.add(node);
        for (final child in node.children ?? const <InlineSpan>[]) {
          collectLink(child);
        }
      }
    }

    collectLink(linkSpan);
    expect(linkParts.every((part) => part.recognizer == null), isTrue);

    await _pump(
      tester,
      Builder(
        builder: (context) => _ReadingHost(
          text: TextSpan(
            children: [
              TextSpan(text: '${_numberedLines(11)}\n'),
              Bubble.mention(context, '@VeryLongMentionNameThatWraps'),
            ],
          ),
        ),
      ),
    );
    expect(find.text('Show full message'), findsOneWidget);
    final mentionWidget = _bodyTextWidget(tester);
    final mentionVisible = mentionWidget.textSpan!.toPlainText(
      includeSemanticsLabels: false,
      includePlaceholders: false,
    );
    expect(mentionVisible, isNot(contains('@Very')));
    final mentionParts = <TextSpan>[];
    void collectMention(InlineSpan node) {
      if (node is TextSpan) {
        mentionParts.add(node);
        for (final child in node.children ?? const <InlineSpan>[]) {
          collectMention(child);
        }
      }
    }

    collectMention(mentionWidget.textSpan!);
    expect(
      mentionParts.every((part) => part.style?.fontWeight == null),
      isTrue,
    );
  });

  testWidgets(
    'selection in a revealing body stays selected and pauses reveal',
    (tester) async {
      const reply = 'The quick brown fox jumps over the lazy dog.';
      var copied = 0;
      await _pump(
        tester,
        _ReadingHost(
          text: reply,
          reveal: true,
          onCopyWhole: () => copied++,
          copyWholeLabel: 'Copy whole message',
        ),
      );
      final bodyText = find
          .descendant(of: find.byType(Bubble), matching: find.byType(Text))
          .first;
      await tester.longPressAt(
        tester.getTopLeft(bodyText) + const Offset(4, 6),
      );
      await tester.pumpAndSettle();
      expect(find.text('Copy whole message'), findsOneWidget);
      final paused = _visibleText(tester);
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Copy whole message'), findsOneWidget);
      expect(_visibleText(tester), paused);

      await tester.tap(find.text('Copy whole message'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(copied, 1);
      expect(_visibleText(tester), isNot(paused));
      await _finishReveal(tester);
      expect(_visibleText(tester), reply);
      expect(find.byKey(_revealCaret), findsNothing);
    },
  );

  testWidgets(
    'whole copy is offered for a folded body while selection is preview',
    (tester) async {
      var copied = 0;
      final text = _numberedLines(13);
      await _pump(
        tester,
        _ReadingHost(
          text: text,
          onCopyWhole: () => copied++,
          copyWholeLabel: 'Copy whole message',
        ),
      );
      expect(_visibleText(tester), _numberedLines(12));
      expect(find.textContaining('Line 13', skipOffstage: false), findsNothing);
      await tester.longPress(find.text(_numberedLines(12)));
      await tester.pumpAndSettle();
      expect(find.text('Copy whole message'), findsOneWidget);
      await tester.tap(find.text('Copy whole message'));
      await tester.pumpAndSettle();
      expect(copied, 1);
    },
  );

  testWidgets('fold button reports expanded and collapsed to assistive tech', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final changes = <bool>[];
    await _pump(
      tester,
      _ReadingHost(text: _numberedLines(13), onChanged: changes.add),
    );
    var data = tester
        .getSemantics(find.text('Show full message'))
        .getSemanticsData();
    expect(data.label, 'Show full message');
    expect(data.flagsCollection.isButton, isTrue);
    expect(data.flagsCollection.isExpanded, ui.Tristate.isFalse);
    expect(data.hasAction(ui.SemanticsAction.tap), isTrue);

    await tester.tap(find.text('Show full message'));
    await tester.pumpAndSettle();
    data = tester.getSemantics(find.text('Collapse')).getSemanticsData();
    expect(data.label, 'Collapse');
    expect(data.flagsCollection.isButton, isTrue);
    expect(data.flagsCollection.isExpanded, ui.Tristate.isTrue);
    expect(changes, [true]);
    handle.dispose();
  });

  testWidgets(
    'short folds use standard height motion and large ones only fade',
    (tester) async {
      await _pump(tester, _ReadingHost(text: _numberedLines(13)));
      final collapsed = tester.getSize(find.byType(Bubble)).height;
      await tester.tap(find.text('Show full message'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 125));
      final mid = tester.getSize(find.byType(Bubble)).height;
      expect(mid, greaterThan(collapsed));
      await tester.pumpAndSettle();
      final expanded = tester.getSize(find.byType(Bubble)).height;
      expect(mid, lessThan(expanded));

      await _pump(tester, _ReadingHost(text: _numberedLines(200)));
      final collapsedLarge = tester.getSize(find.byType(Bubble)).height;
      await tester.tap(find.text('Show full message'));
      await tester.pump();
      final immediate = tester.getSize(find.byType(Bubble)).height;
      expect(immediate, greaterThan(collapsedLarge));
      await tester.pumpAndSettle();
      final expandedLarge = tester.getSize(find.byType(Bubble)).height;
      expect(immediate, closeTo(expandedLarge, 1));
    },
  );

  testWidgets('reduced motion swaps the fold at full height with a fade', (
    tester,
  ) async {
    await _pump(
      tester,
      _ReadingHost(text: _numberedLines(13)),
      motion: PircMotionPreference.reduced,
    );
    final collapsed = tester.getSize(find.byType(Bubble)).height;
    await tester.tap(find.text('Show full message'));
    await tester.pump();
    final opened = tester.getSize(find.byType(Bubble)).height;
    expect(opened, greaterThan(collapsed));
    await tester.pump(const Duration(milliseconds: 75));
    expect(find.text('Collapse'), findsOneWidget);
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byType(Bubble)).height, closeTo(opened, 0.01));
  });
}
