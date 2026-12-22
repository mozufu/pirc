import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/chat/chat_list_screen.dart';
import 'package:pirc_app/src/chat/pot_conversation_screen.dart';
import 'package:pirc_app/src/chat/thread_data.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/chat_fixtures.dart';
import 'support/harness.dart';
import 'support/work_fixtures.dart';

ChatFixture _fiftyPots({bool idle = false}) {
  final fixture = ChatFixture()
    ..pots.clear()
    ..threads.clear();
  for (var i = 0; i < 50; i++) {
    final id = 'p-${i.toString().padLeft(2, '0')}';
    final at = fixedNow
        .subtract(Duration(minutes: i + 1))
        .millisecondsSinceEpoch;
    var state = 'active';
    var status = 'idle';
    var needsYou = 0;
    if (!idle) {
      if (i < 20) {
        status = 'working';
      } else if (i < 30) {
        status = 'idle';
      } else if (i < 40) {
        status = 'working';
        needsYou = 1;
      } else if (i < 45) {
        state = 'paused';
      } else {
        state = 'paused';
        status = 'unavailable';
      }
    }
    fixture.pots.add(
      potJson(
        id,
        'Pot $i',
        color: 1 + (i % 5),
        intro: 'Role $i',
        state: state,
        status: status,
        needsYou: needsYou,
      ),
    );
    fixture.threads.add(
      threadJson(
        't-$i',
        pots: [id],
        updatedAt: at,
        last: lastJson('Message $i', at, authorId: id),
      ),
    );
  }
  return fixture;
}

/// 1,000 messages in all, with the newest 50 on the first page and the
/// rest in 50-message pages. One long message sits near the newest end so
/// the list is exercised with real vertical height as well as many rows.
ConversationFixture _longConversation() {
  final fixture = ConversationFixture()..unread = 0;
  fixture.messages = [
    for (var seq = 951; seq <= 1000; seq++)
      messageJson(
        seq,
        seq == 990
            ? 'Long message: ${'The quick brown fox jumps over the lazy dog. ' * 40}'
            : 'Message $seq ${'about the conversation history and layout. ' * (seq % 3)}',
        authorId: seq.isEven ? 'p-butler' : null,
        authorKind: seq.isEven ? 'pot' : 'user',
        createdAt: fixedNow.millisecondsSinceEpoch - (1001 - seq) * 1000,
      ),
  ];
  for (var page = 0; page < 19; page++) {
    final before = 951 - page * 50;
    fixture.older[before] = [
      for (var seq = before - 50; seq < before; seq++)
        messageJson(
          seq,
          'Message $seq ${'about the conversation history and layout. ' * (seq % 3)}',
          authorId: seq.isEven ? 'p-butler' : null,
          authorKind: seq.isEven ? 'pot' : 'user',
          createdAt: fixedNow.millisecondsSinceEpoch - (1001 - seq) * 1000,
        ),
    ];
  }
  return fixture;
}

class _Counters {
  final builds = <String, int>{};
  final paints = <String, int>{};

  void attach() {
    debugOnRebuildDirtyWidget = (element, builtOnce) {
      final name = element.widget.runtimeType.toString();
      builds[name] = (builds[name] ?? 0) + 1;
    };
    debugOnProfilePaint = (renderObject) {
      final name = renderObject.runtimeType.toString();
      paints[name] = (paints[name] ?? 0) + 1;
    };
  }

  void detach() {
    debugOnRebuildDirtyWidget = null;
    debugOnProfilePaint = null;
  }

  void clear() {
    builds.clear();
    paints.clear();
  }

  int buildCount(String name) => builds[name] ?? 0;
  int paintCount(String name) => paints[name] ?? 0;
}

Future<ProviderContainer> _pump(
  WidgetTester tester, {
  required FakeGateway gateway,
  required String location,
  List<Object> overrides = const [],
}) async {
  final container = await pumpApp(
    tester,
    gateway: gateway,
    width: 375,
    height: 812,
    location: location,
    overrides: [clockProvider.overrideWithValue(() => fixedNow), ...overrides],
    settle: false,
  );
  // Data arrives through microtasks; keep every frame duration fixed so no
  // test depends on wall-clock time or pumpAndSettle.
  for (var i = 0; i < 40; i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
  return container;
}

Finder _chatList() => find.descendant(
  of: find.byType(ChatListScreen),
  matching: find.byWidgetPredicate(
    (w) => w is ListView && w.scrollDirection == Axis.vertical,
  ),
);

ScrollableState _chatScroll(WidgetTester tester) =>
    tester.state<ScrollableState>(
      find.descendant(
        of: find.byType(ChatListScreen),
        matching: find.byWidgetPredicate(
          (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
        ),
      ),
    );

/// Counts mounted list avatars that intersect [viewport], by surface and mood.
({Map<String, int> counts, int mounted}) _avatarsIn(
  WidgetTester tester,
  Rect viewport, {
  PotSurface? surface,
}) {
  final elements = find.byType(PircPotAvatar, skipOffstage: false).evaluate();
  final counts = <String, int>{};
  var mounted = 0;
  for (final element in elements) {
    final widget = element.widget as PircPotAvatar;
    if (surface != null && widget.surface != surface) continue;
    mounted++;
    final render = element.renderObject;
    if (render is! RenderBox || !render.hasSize) continue;
    final rect = render.localToGlobal(Offset.zero) & render.size;
    final clipped = rect.intersect(viewport);
    if (clipped.width <= 0 || clipped.height <= 0) continue;
    final key = '${widget.surface.name}:${widget.presentation.mood.name}';
    counts[key] = (counts[key] ?? 0) + 1;
  }
  return (counts: counts, mounted: mounted);
}

Future<void> _pumpFrames(
  WidgetTester tester,
  int frames, {
  Duration step = const Duration(milliseconds: 16),
}) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(step);
  }
}

void _background(WidgetTester tester) {
  for (final state in const [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
  ]) {
    tester.binding.handleAppLifecycleStateChanged(state);
  }
}

void _foreground(WidgetTester tester) {
  for (final state in const [
    AppLifecycleState.hidden,
    AppLifecycleState.inactive,
    AppLifecycleState.resumed,
  ]) {
    tester.binding.handleAppLifecycleStateChanged(state);
  }
}

void main() {
  appTest('50 pots: only visible working avatars tick and repaint; scrolling, '
      'hidden tabs, background and motion changes stop them', (tester) async {
    final counters = _Counters();
    addTearDown(tester.view.resetViewInsets);
    addTearDown(() {
      if (tester.binding.lifecycleState == AppLifecycleState.paused) {
        _foreground(tester);
      } else if (tester.binding.lifecycleState == AppLifecycleState.hidden) {
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
      } else if (tester.binding.lifecycleState == AppLifecycleState.inactive) {
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
      }
    });
    try {
      final gateway = _fiftyPots().install();
      final container = await _pump(
        tester,
        gateway: gateway,
        location: '/chat',
      );
      final list = _chatList();
      final viewport = tester.getRect(list);
      final initial = _avatarsIn(tester, viewport, surface: PotSurface.list);
      final visibleWorking = initial.counts['list:working'] ?? 0;
      expect(visibleWorking, greaterThan(0));
      expect(visibleWorking, lessThan(20));
      final mountedInitially = initial.mounted;
      expect(mountedInitially, greaterThan(visibleWorking));
      expect(tester.binding.transientCallbackCount, visibleWorking);

      counters.attach();
      await tester.pump(const Duration(milliseconds: 16));
      counters.clear();
      await _pumpFrames(tester, 30);
      expect(counters.builds, isEmpty);
      expect(
        counters.paintCount('RenderCustomPaint'),
        visibleWorking * 30,
        reason: 'only visible working avatar painters repaint per frame',
      );
      expect(tester.binding.transientCallbackCount, visibleWorking);
      expect(tester.binding.hasScheduledFrame, isTrue);

      // Drag monotonically across all 50 rows with one fixed 16 ms frame
      // per step, sampling active tickers and visible avatars every step.
      int? maxTickers;
      var maxVisibleAnimated = 0;
      var avatarBuildsDuringDrag = 0;
      counters.clear();
      final gesture = await tester.startGesture(tester.getCenter(list));
      try {
        for (var step = 0; step < 100; step++) {
          await gesture.moveBy(const Offset(0, -35));
          counters.clear();
          await tester.pump(const Duration(milliseconds: 16));
          final tickers = tester.binding.transientCallbackCount;
          maxTickers = maxTickers == null
              ? tickers
              : (tickers > maxTickers ? tickers : maxTickers);
          final visible = _avatarsIn(
            tester,
            viewport,
            surface: PotSurface.list,
          );
          final animatedVisible =
              (visible.counts['list:working'] ?? 0) +
              (visible.counts['list:idle'] ?? 0);
          if (animatedVisible > maxVisibleAnimated) {
            maxVisibleAnimated = animatedVisible;
          }
          expect(
            tickers,
            lessThanOrEqualTo(animatedVisible),
            reason: 'step $step: off-screen avatars must not tick',
          );
          avatarBuildsDuringDrag += counters.buildCount('PircPotAvatar');
        }
      } finally {
        await gesture.up();
      }
      expect(maxTickers, lessThanOrEqualTo(maxVisibleAnimated));
      expect(
        avatarBuildsDuringDrag,
        lessThanOrEqualTo(50 - mountedInitially),
        reason: 'each row entering the cache builds its avatar once',
      );
      await _pumpFrames(tester, 100);
      final scroll = _chatScroll(tester);
      expect(scroll.position.pixels, scroll.position.maxScrollExtent);
      expect(tester.binding.transientCallbackCount, 0);
      expect(tester.binding.hasScheduledFrame, isFalse);

      // Back to the top: the visible working avatars resume.
      scroll.position.jumpTo(0);
      await _pumpFrames(tester, 5);
      expect(tester.binding.transientCallbackCount, visibleWorking);

      // Backgrounded app stops all tickers and resumes from the latest
      // frame without catch-up work.
      _background(tester);
      await tester.pump();
      expect(tester.binding.transientCallbackCount, 0);
      await tester.pump(const Duration(seconds: 5));
      expect(tester.binding.transientCallbackCount, 0);
      expect(tester.binding.hasScheduledFrame, isFalse);
      _foreground(tester);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      expect(tester.binding.transientCallbackCount, visibleWorking);

      // A hidden tab keeps the chat branch mounted but stops its tickers.
      await tester.tap(find.text('Work'));
      await _pumpFrames(tester, 30);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byType(PircProgress), findsNothing);
      expect(
        find.byType(PircPotAvatar, skipOffstage: false).evaluate().length,
        greaterThan(0),
      );
      expect(tester.binding.transientCallbackCount, 0);
      expect(tester.binding.hasScheduledFrame, isFalse);
      await tester.tap(find.text('Chat').last);
      // Let the 250 ms tab content transition finish before checking that
      // only the visible Chat avatars tick again.
      await _pumpFrames(tester, 30);
      expect(tester.binding.transientCallbackCount, visibleWorking);

      // Reduced motion and fully off stop loops; full restores them.
      container
          .read(motionPreferenceProvider.notifier)
          .select(PircMotionPreference.off);
      await _pumpFrames(tester, 2);
      expect(tester.binding.transientCallbackCount, 0);
      expect(tester.binding.hasScheduledFrame, isFalse);
      await tester.pump(const Duration(seconds: 10));
      expect(tester.binding.transientCallbackCount, 0);
      expect(tester.binding.hasScheduledFrame, isFalse);

      container
          .read(motionPreferenceProvider.notifier)
          .select(PircMotionPreference.reduced);
      await _pumpFrames(tester, 2);
      expect(tester.binding.transientCallbackCount, 0);
      expect(tester.binding.hasScheduledFrame, isFalse);

      container
          .read(motionPreferenceProvider.notifier)
          .select(PircMotionPreference.full);
      await _pumpFrames(tester, 2);
      expect(tester.binding.transientCallbackCount, visibleWorking);

      await disposeApp(tester);
      expect(tester.binding.transientCallbackCount, 0);
      expect(tester.binding.hasScheduledFrame, isFalse);
      expect(tester.takeException(), isNull);
    } finally {
      counters.detach();
    }
  });

  appTest('idle 50 pots: staggered visible blinks only; idle motion off and '
      'disposal leave no ticker or wake-up work', (tester) async {
    final counters = _Counters();
    try {
      final gateway = _fiftyPots(idle: true).install();
      final container = await _pump(
        tester,
        gateway: gateway,
        location: '/chat',
      );
      final viewport = tester.getRect(_chatList());
      final visible = _avatarsIn(tester, viewport, surface: PotSurface.list);
      final visibleIdle = visible.counts['list:idle'] ?? 0;
      expect(visibleIdle, greaterThan(0));
      expect(visible.mounted, greaterThan(visibleIdle));
      expect(tester.binding.transientCallbackCount, 0);

      counters.attach();
      await tester.pump(const Duration(milliseconds: 16));
      counters.clear();
      var maxTickers = 0;
      var framesWithTicker = 0;
      var framesWithoutTicker = 0;
      for (var i = 0; i < 1000; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        final tickers = tester.binding.transientCallbackCount;
        if (tickers > maxTickers) maxTickers = tickers;
        if (tickers > 0) {
          framesWithTicker++;
        } else {
          framesWithoutTicker++;
        }
      }
      expect(maxTickers, greaterThan(0));
      expect(maxTickers, lessThanOrEqualTo(visibleIdle));
      expect(framesWithTicker, greaterThan(0));
      expect(framesWithoutTicker, greaterThan(framesWithTicker));
      expect(counters.builds, isEmpty);

      container.read(idleMotionProvider.notifier).select(false);
      await _pumpFrames(tester, 2);
      expect(tester.binding.transientCallbackCount, 0);
      await _pumpFrames(tester, 300, step: const Duration(milliseconds: 50));
      expect(tester.binding.transientCallbackCount, 0);
      expect(tester.binding.hasScheduledFrame, isFalse);

      // Arm idle wake timers again, then dispose without waiting for the
      // next blink. No timer may fire or leak after the tree is gone.
      container.read(idleMotionProvider.notifier).select(true);
      await _pumpFrames(tester, 2);
      await disposeApp(tester);
      expect(tester.binding.transientCallbackCount, 0);
      await tester.pump(const Duration(seconds: 15));
      expect(tester.binding.transientCallbackCount, 0);
      expect(tester.binding.hasScheduledFrame, isFalse);
      expect(tester.takeException(), isNull);
    } finally {
      counters.detach();
    }
  });

  appTest('long conversation: bounded history work through paging, updates, '
      'keyboard insets, motion-off and hidden tabs', (tester) async {
    final counters = _Counters();
    addTearDown(tester.view.resetViewInsets);
    try {
      final fixture = _longConversation();
      final gateway = fixture.install();
      final container = await _pump(
        tester,
        gateway: gateway,
        location: '/chat?open=pot:p-butler',
      );
      final initialLoaded = container
          .read(threadControllerProvider('pot:p-butler'))
          .messages
          .length;
      expect(initialLoaded, 50);
      final initialBubbles = find
          .byType(Bubble, skipOffstage: false)
          .evaluate()
          .length;
      expect(initialBubbles, greaterThan(0));
      expect(initialBubbles, lessThan(15));
      expect(tester.binding.transientCallbackCount, 0);

      counters.attach();
      await tester.pump(const Duration(milliseconds: 16));
      counters.clear();
      await _pumpFrames(tester, 30);
      expect(counters.builds, isEmpty);
      expect(counters.paints, isEmpty);
      expect(tester.binding.hasScheduledFrame, isFalse);

      final list = find.byKey(const ValueKey('thread-list'));
      final scroll = tester.state<ScrollableState>(
        find.descendant(of: list, matching: find.byType(Scrollable)),
      );
      counters.clear();
      final requestsBefore = gateway
          .sent('GET', '/api/threads/t-butler/messages')
          .length;
      for (var page = 0; page < 8; page++) {
        final before = container
            .read(threadControllerProvider('pot:p-butler'))
            .messages
            .length;
        scroll.position.jumpTo(scroll.position.maxScrollExtent);
        var after = before;
        for (var i = 0; i < 10 && after == before; i++) {
          await tester.pump(const Duration(milliseconds: 16));
          after = container
              .read(threadControllerProvider('pot:p-butler'))
              .messages
              .length;
        }
        expect(after, before + 50);
        await tester.pump(const Duration(milliseconds: 16));
        expect(
          container
              .read(threadControllerProvider('pot:p-butler'))
              .messages
              .length,
          after,
        );
      }
      final loaded = container
          .read(threadControllerProvider('pot:p-butler'))
          .messages;
      expect(loaded, hasLength(50 + 8 * 50));
      expect(loaded.first.seq, 551);
      expect(loaded.last.seq, 1000);
      expect(
        gateway.sent('GET', '/api/threads/t-butler/messages').length,
        requestsBefore + 8,
      );
      final mountedBubbles = find
          .byType(Bubble, skipOffstage: false)
          .evaluate()
          .length;
      expect(mountedBubbles, lessThan(20));
      expect(
        counters.buildCount('Bubble'),
        lessThan(8 * 100),
        reason: 'each older page builds the viewport, not all history',
      );
      expect(tester.binding.transientCallbackCount, 0);

      // A new message arrives while reading older history. The loaded
      // range keeps the older pages, the offset holds, and only visible
      // bubbles rebuild.
      fixture.messages.removeAt(0);
      fixture.messages.add(
        messageJson(
          1001,
          'Brand new reply',
          authorId: 'p-butler',
          createdAt: fixedNow.millisecondsSinceEpoch + 1000,
        ),
      );
      counters.clear();
      final offsetBefore = scroll.position.pixels;
      gateway.socket('/api/hints')!.push({'type': 'threads_changed'});
      var refreshed = false;
      for (var i = 0; i < 10 && !refreshed; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        refreshed =
            container
                .read(threadControllerProvider('pot:p-butler'))
                .messages
                .last
                .seq ==
            1001;
      }
      expect(refreshed, isTrue);
      final afterUpdate = container
          .read(threadControllerProvider('pot:p-butler'))
          .messages;
      expect(afterUpdate, hasLength(50 + 8 * 50 + 1));
      expect(afterUpdate.first.seq, 551);
      expect(scroll.position.pixels, offsetBefore);
      expect(counters.buildCount('Bubble'), lessThan(3 * mountedBubbles));
      expect(
        find.byType(Bubble, skipOffstage: false).evaluate().length,
        lessThan(20),
      );
      expect(tester.binding.transientCallbackCount, 0);

      // Follow the newest end and open/close the keyboard over a series of
      // intermediate inset frames.
      scroll.position.jumpTo(0);
      await _pumpFrames(tester, 10);
      final field = find.byKey(const ValueKey('thread-composer-field'));
      await tester.tap(field);
      await tester.pump();
      await tester.enterText(field, 'Draft stays here');
      await tester.pump();
      // Let the composer's expansion animation settle before recording its
      // resting position; the keyboard round trip must return to it.
      await tester.pumpAndSettle();
      final restingField = tester.getRect(field);
      expect(FocusManager.instance.primaryFocus?.context, isNotNull);
      expect(find.text('Brand new reply'), findsOneWidget);

      counters.clear();
      for (var i = 1; i <= 18; i++) {
        final inset = 300 * Curves.easeOutCubic.transform(i / 18);
        tester.view.viewInsets = FakeViewPadding(bottom: inset);
        await tester.pump(const Duration(milliseconds: 16));
      }
      final riseBubbles = counters.buildCount('Bubble');
      final riseParagraphPaints = counters.paintCount('RenderParagraph');
      final openField = tester.getRect(field);
      expect(tester.takeException(), isNull);
      expect(openField.bottom, lessThanOrEqualTo(812 - 300 + 0.5));
      expect(openField.bottom, lessThan(restingField.bottom - 100));
      expect(
        tester.widget<TextField>(field).controller!.text,
        'Draft stays here',
      );
      expect(FocusManager.instance.primaryFocus?.context, isNotNull);
      expect(find.text('Brand new reply'), findsOneWidget);
      final viewportBubbles = find
          .byType(Bubble, skipOffstage: false)
          .evaluate()
          .length;
      expect(viewportBubbles, lessThan(20));
      expect(riseBubbles, lessThan(20 * 18));
      expect(riseParagraphPaints, lessThan(40 * 18));
      expect(riseParagraphPaints, greaterThan(0));
      expect(tester.binding.transientCallbackCount, 0);

      counters.clear();
      for (var i = 17; i >= 0; i--) {
        final inset = 300 * Curves.easeOutCubic.transform(i / 18);
        tester.view.viewInsets = FakeViewPadding(bottom: inset);
        await tester.pump(const Duration(milliseconds: 16));
      }
      tester.view.viewInsets = FakeViewPadding.zero;
      await _pumpFrames(tester, 3);
      expect(tester.getRect(field).bottom, closeTo(restingField.bottom, 1.0));
      expect(
        tester.widget<TextField>(field).controller!.text,
        'Draft stays here',
      );
      expect(FocusManager.instance.primaryFocus?.context, isNotNull);
      expect(
        counters.buildCount('Bubble'),
        lessThan(20 * 18),
        reason: 'keyboard frames keep work to the visible viewport',
      );
      expect(tester.binding.transientCallbackCount, 0);

      container
          .read(motionPreferenceProvider.notifier)
          .select(PircMotionPreference.off);
      await _pumpFrames(tester, 2);
      expect(tester.binding.transientCallbackCount, 0);
      expect(tester.binding.hasScheduledFrame, isFalse);
      await tester.pump(const Duration(seconds: 10));
      expect(tester.binding.transientCallbackCount, 0);
      expect(tester.binding.hasScheduledFrame, isFalse);

      await tester.tap(find.text('Work'));
      await _pumpFrames(tester, 30);
      expect(
        find.byType(PotConversationScreen, skipOffstage: false),
        findsOneWidget,
      );
      expect(
        tester
            .widget<TextField>(
              find.byKey(
                const ValueKey('thread-composer-field'),
                skipOffstage: false,
              ),
            )
            .controller!
            .text,
        'Draft stays here',
      );
      expect(tester.binding.transientCallbackCount, 0);
      expect(tester.binding.hasScheduledFrame, isFalse);

      await disposeApp(tester);
      expect(tester.binding.transientCallbackCount, 0);
      expect(tester.takeException(), isNull);
    } finally {
      counters.detach();
    }
  });
}
