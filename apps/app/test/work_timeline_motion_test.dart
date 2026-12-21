import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_app/l10n/app_localizations.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/render_bridge.dart';
import 'package:pirc_app/src/work/timeline.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/work_fixtures.dart';

Message _message(
  int i, {
  String? content,
  int? createdAt,
  String role = 'assistant',
}) => Message(
  id: 'm$i',
  role: role,
  content: content ?? 'Row $i',
  createdAt: createdAt ?? i,
);

Widget _row(BuildContext context, Message message) =>
    SizedBox(height: 50, child: Text('row ${message.id}: ${message.content}'));

Widget _timeline(
  List<Message> messages, {
  String sessionId = 's1',
  bool questionWaiting = false,
}) => WorkTimeline(
  messages: messages,
  sessionId: sessionId,
  questionWaiting: questionWaiting,
  messageBuilder: _row,
);

Future<void> _pumpTimeline(
  WidgetTester tester, {
  required Widget timeline,
  required ValueNotifier<PircMotionPreference> preference,
  ValueNotifier<bool>? systemReduced,
  Size size = const Size(375, 700),
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  final reduced = systemReduced ?? ValueNotifier(false);
  if (systemReduced == null) addTearDown(reduced.dispose);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [clockProvider.overrideWithValue(() => fixedNow)],
      child: ListenableBuilder(
        listenable: Listenable.merge([preference, reduced]),
        builder: (context, _) => MaterialApp(
          theme: appTheme(Brightness.light),
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          builder: (context, child) {
            final media = MediaQuery.of(context);
            return MediaQuery(
              data: media.copyWith(
                disableAnimations: reduced.value || media.disableAnimations,
              ),
              child: PircMotionScope(
                preference: preference.value,
                child: child!,
              ),
            );
          },
          home: Scaffold(body: timeline),
        ),
      ),
    ),
  );
}

Finder _entry(String id) => find.byKey(ValueKey('work-entry-$id'));

double? _entryOpacity(WidgetTester tester, String id) {
  final matches = find.descendant(
    of: _entry(id),
    matching: find.byType(Opacity),
  );
  if (matches.evaluate().isEmpty) return null;
  return tester.widget<Opacity>(matches.first).opacity;
}

double? _entryRise(WidgetTester tester, String id) {
  final matches = find.descendant(
    of: _entry(id),
    matching: find.byType(Transform),
  );
  if (matches.evaluate().isEmpty) return null;
  return tester.widget<Transform>(matches.first).transform.getTranslation().y;
}

double _jumpOpacity(WidgetTester tester) => tester
    .widget<Opacity>(find.byKey(const ValueKey('work-jump-opacity')))
    .opacity;

double _jumpScale(WidgetTester tester) => tester
    .widget<Transform>(find.byKey(const ValueKey('work-jump-scale')))
    .transform
    .entry(0, 0);

void main() {
  group('work timeline entry motion', () {
    testWidgets('history stays static and a new item fades up once', (
      tester,
    ) async {
      final preference = ValueNotifier(PircMotionPreference.full);
      addTearDown(preference.dispose);
      var messages = [_message(0), _message(1)];
      await _pumpTimeline(
        tester,
        timeline: _timeline(messages),
        preference: preference,
      );
      await tester.pump();
      expect(_entryOpacity(tester, 'm1'), isNull);
      expect(_entryRise(tester, 'm1'), isNull);
      expect(find.text('row m1: Row 1'), findsOneWidget);

      messages = [...messages, _message(2)];
      await _pumpTimeline(
        tester,
        timeline: _timeline(messages),
        preference: preference,
      );
      expect(_entryOpacity(tester, 'm2'), closeTo(0, 0.001));
      expect(
        _entryRise(tester, 'm2'),
        closeTo(PircSize.messageRiseSmall, 0.001),
      );

      final mid = PircMotion.ease.transform(0.5);
      await tester.pump(const Duration(milliseconds: 75));
      expect(_entryOpacity(tester, 'm2'), closeTo(mid, 0.02));
      expect(
        _entryRise(tester, 'm2'),
        closeTo(PircSize.messageRiseSmall * (1 - mid), 0.05),
      );

      await tester.pump(const Duration(milliseconds: 75));
      expect(_entryOpacity(tester, 'm2'), 1);
      expect(_entryRise(tester, 'm2'), closeTo(0, 0.001));
      await tester.pumpAndSettle();
      expect(tester.binding.hasScheduledFrame, isFalse);

      // Streaming tokens replace content on the same id without replaying.
      messages = [
        messages[0],
        messages[1],
        _message(2, content: 'Row 2 streamed'),
      ];
      await _pumpTimeline(
        tester,
        timeline: _timeline(messages),
        preference: preference,
      );
      await tester.pump();
      expect(find.text('row m2: Row 2 streamed'), findsOneWidget);
      expect(_entryOpacity(tester, 'm2'), 1);
      expect(_entryRise(tester, 'm2'), closeTo(0, 0.001));
      await tester.pump(const Duration(milliseconds: 75));
      expect(_entryOpacity(tester, 'm2'), 1);
      expect(_entryRise(tester, 'm2'), closeTo(0, 0.001));
    });

    testWidgets('an empty initial timeline loads its history batch static', (
      tester,
    ) async {
      final preference = ValueNotifier(PircMotionPreference.full);
      addTearDown(preference.dispose);
      await _pumpTimeline(
        tester,
        timeline: _timeline(const []),
        preference: preference,
      );
      await tester.pump();

      final history = [for (var i = 0; i < 20; i++) _message(i)];
      await _pumpTimeline(
        tester,
        timeline: _timeline(history),
        preference: preference,
      );
      await tester.pump();
      expect(find.text('row m19: Row 19'), findsOneWidget);
      expect(_entryOpacity(tester, 'm19'), isNull);
      expect(_entryRise(tester, 'm19'), isNull);
      await tester.pump(const Duration(milliseconds: 75));
      expect(_entryOpacity(tester, 'm19'), isNull);
      expect(_entryRise(tester, 'm19'), isNull);

      // A real message after the loaded history still enters once.
      await _pumpTimeline(
        tester,
        timeline: _timeline([...history, _message(20)]),
        preference: preference,
      );
      expect(_entryOpacity(tester, 'm20'), closeTo(0, 0.001));
      expect(
        _entryRise(tester, 'm20'),
        closeTo(PircSize.messageRiseSmall, 0.001),
      );
      final mid = PircMotion.ease.transform(0.5);
      await tester.pump(const Duration(milliseconds: 75));
      expect(_entryOpacity(tester, 'm20'), closeTo(mid, 0.02));
      await tester.pump(const Duration(milliseconds: 75));
      expect(_entryOpacity(tester, 'm20'), 1);
      await tester.pumpAndSettle();
    });

    testWidgets('same-length replacements and middle id changes still take '
        'the replacement path', (tester) async {
      final preference = ValueNotifier(PircMotionPreference.full);
      addTearDown(preference.dispose);
      var messages = [_message(0), _message(1), _message(2)];
      await _pumpTimeline(
        tester,
        timeline: _timeline(messages),
        preference: preference,
      );
      await tester.pump();

      // A same-length replacement with no shared ids is history and resets
      // the known ids (an old id reused afterwards is new again).
      messages = [_message(10), _message(11), _message(12)];
      await _pumpTimeline(
        tester,
        timeline: _timeline(messages),
        preference: preference,
      );
      await tester.pump();
      expect(_entryOpacity(tester, 'm10'), isNull);
      expect(_entryOpacity(tester, 'm12'), isNull);

      messages = [
        ...messages,
        Message(
          id: 'm0',
          role: 'assistant',
          content: 'Reused old id',
          createdAt: 50,
        ),
      ];
      await _pumpTimeline(
        tester,
        timeline: _timeline(messages),
        preference: preference,
      );
      expect(_entryOpacity(tester, 'm0'), closeTo(0, 0.001));
      expect(
        _entryRise(tester, 'm0'),
        closeTo(PircSize.messageRiseSmall, 0.001),
      );
      await tester.pump(const Duration(milliseconds: 150));
      expect(_entryOpacity(tester, 'm0'), 1);
      await tester.pumpAndSettle();

      // Replacing only the middle message instance with a different id,
      // while the first and last instances stay identical, is still real.
      messages = [_message(20), _message(21), _message(22)];
      await _pumpTimeline(
        tester,
        timeline: _timeline(messages),
        preference: preference,
      );
      await tester.pump();
      messages = [
        messages[0],
        Message(
          id: 'mx',
          role: 'assistant',
          content: 'Changed middle',
          createdAt: 100,
        ),
        messages[2],
      ];
      await _pumpTimeline(
        tester,
        timeline: _timeline(messages),
        preference: preference,
      );
      expect(_entryOpacity(tester, 'mx'), closeTo(0, 0.001));
      expect(
        _entryRise(tester, 'mx'),
        closeTo(PircSize.messageRiseSmall, 0.001),
      );
      await tester.pump(const Duration(milliseconds: 150));
      expect(_entryOpacity(tester, 'mx'), 1);
      await tester.pumpAndSettle();
    });

    testWidgets('a newer notice inserted above a streaming partial is still a '
        'new entrance', (tester) async {
      final preference = ValueNotifier(PircMotionPreference.full);
      addTearDown(preference.dispose);
      final partial = _message(0, createdAt: 10);
      var messages = [partial];
      await _pumpTimeline(
        tester,
        timeline: _timeline(messages),
        preference: preference,
      );
      await tester.pump();
      messages = [
        Message(
          id: 'notice',
          role: 'system',
          content: 'Notice while streaming',
          createdAt: 20,
        ),
        partial,
      ];
      await _pumpTimeline(
        tester,
        timeline: _timeline(messages),
        preference: preference,
      );
      expect(_entryOpacity(tester, 'notice'), closeTo(0, 0.001));
      expect(
        _entryRise(tester, 'notice'),
        closeTo(PircSize.messageRiseSmall, 0.001),
      );
      expect(_entryOpacity(tester, 'm0'), isNull);
      await tester.pump(const Duration(milliseconds: 75));
      expect(
        _entryOpacity(tester, 'notice'),
        closeTo(PircMotion.ease.transform(0.5), 0.02),
      );
      await tester.pump(const Duration(milliseconds: 75));
      expect(_entryOpacity(tester, 'notice'), 1);
      await tester.pumpAndSettle();
    });

    testWidgets('backfilled older pages, replacements and a new session do not '
        'animate', (tester) async {
      final preference = ValueNotifier(PircMotionPreference.full);
      addTearDown(preference.dispose);
      var messages = [_message(10), _message(11)];
      await _pumpTimeline(
        tester,
        timeline: _timeline(messages),
        preference: preference,
      );
      await tester.pump();

      // Older history prepended before the known page.
      messages = [_message(1, createdAt: 1), ...messages];
      await _pumpTimeline(
        tester,
        timeline: _timeline(messages),
        preference: preference,
      );
      await tester.pump();
      expect(find.text('row m1: Row 1'), findsOneWidget);
      expect(_entryOpacity(tester, 'm1'), isNull);
      expect(_entryRise(tester, 'm1'), isNull);

      // A reload that replaces the whole list is history, not entrances.
      messages = [_message(30), _message(31)];
      await _pumpTimeline(
        tester,
        timeline: _timeline(messages),
        preference: preference,
      );
      await tester.pump();
      expect(find.text('row m31: Row 31'), findsOneWidget);
      expect(_entryOpacity(tester, 'm31'), isNull);
      expect(_entryRise(tester, 'm31'), isNull);

      // Another session starts with its first batch static.
      await _pumpTimeline(
        tester,
        timeline: _timeline(messages, sessionId: 's2'),
        preference: preference,
      );
      await tester.pump();
      expect(_entryOpacity(tester, 'm31'), isNull);
      expect(_entryRise(tester, 'm31'), isNull);
    });

    testWidgets('a new item enters once and does not replay after scrolled '
        'out of view', (tester) async {
      final preference = ValueNotifier(PircMotionPreference.full);
      addTearDown(preference.dispose);
      var messages = [for (var i = 0; i < 40; i++) _message(i)];
      await _pumpTimeline(
        tester,
        timeline: _timeline(messages),
        preference: preference,
      );
      await tester.pump();

      messages = [...messages, _message(40)];
      await _pumpTimeline(
        tester,
        timeline: _timeline(messages),
        preference: preference,
      );
      final mid = PircMotion.ease.transform(0.5);
      await tester.pump(const Duration(milliseconds: 75));
      expect(_entryOpacity(tester, 'm40'), closeTo(mid, 0.02));
      await tester.pump(const Duration(milliseconds: 75));
      expect(_entryOpacity(tester, 'm40'), 1);

      final position = tester
          .state<ScrollableState>(find.byType(Scrollable))
          .position;
      position.jumpTo(position.maxScrollExtent);
      await tester.pump();
      expect(find.text('row m40: Row 40'), findsNothing);

      position.jumpTo(0);
      await tester.pump();
      expect(find.text('row m40: Row 40'), findsOneWidget);
      expect(_entryOpacity(tester, 'm40'), isNull);
      expect(_entryRise(tester, 'm40'), isNull);
    });

    testWidgets('reduced motion keeps only the linear 150ms fade', (
      tester,
    ) async {
      final preference = ValueNotifier(PircMotionPreference.reduced);
      addTearDown(preference.dispose);
      var messages = [_message(0)];
      await _pumpTimeline(
        tester,
        timeline: _timeline(messages),
        preference: preference,
      );
      messages = [...messages, _message(1)];
      await _pumpTimeline(
        tester,
        timeline: _timeline(messages),
        preference: preference,
      );
      await tester.pump(const Duration(milliseconds: 75));
      expect(_entryOpacity(tester, 'm1'), closeTo(0.5, 0.03));
      expect(_entryRise(tester, 'm1'), 0);
      await tester.pump(const Duration(milliseconds: 75));
      expect(_entryOpacity(tester, 'm1'), 1);
      expect(_entryRise(tester, 'm1'), 0);
    });

    testWidgets('system reduced motion wins and off shows the end state', (
      tester,
    ) async {
      final preference = ValueNotifier(PircMotionPreference.full);
      final reduced = ValueNotifier(true);
      addTearDown(preference.dispose);
      addTearDown(reduced.dispose);
      var messages = [_message(0)];
      await _pumpTimeline(
        tester,
        timeline: _timeline(messages),
        preference: preference,
        systemReduced: reduced,
      );
      messages = [...messages, _message(1)];
      await _pumpTimeline(
        tester,
        timeline: _timeline(messages),
        preference: preference,
        systemReduced: reduced,
      );
      await tester.pump(const Duration(milliseconds: 75));
      expect(_entryOpacity(tester, 'm1'), closeTo(0.5, 0.03));
      expect(_entryRise(tester, 'm1'), 0);
      await tester.pump(const Duration(milliseconds: 75));
      expect(_entryOpacity(tester, 'm1'), 1);

      final off = ValueNotifier(PircMotionPreference.off);
      addTearDown(off.dispose);
      final offMessages = [_message(0)];
      await _pumpTimeline(
        tester,
        timeline: _timeline(offMessages),
        preference: off,
      );
      await _pumpTimeline(
        tester,
        timeline: _timeline([...offMessages, _message(1)]),
        preference: off,
      );
      await tester.pump();
      expect(find.text('row m1: Row 1'), findsOneWidget);
      expect(_entryOpacity(tester, 'm1'), isNull);
      expect(_entryRise(tester, 'm1'), isNull);
      await tester.pumpAndSettle();
      expect(tester.binding.hasScheduledFrame, isFalse);
    });

    testWidgets('switching motion off or reduced midway finishes the entry', (
      tester,
    ) async {
      final preference = ValueNotifier(PircMotionPreference.full);
      addTearDown(preference.dispose);
      var messages = [_message(0)];
      await _pumpTimeline(
        tester,
        timeline: _timeline(messages),
        preference: preference,
      );
      messages = [...messages, _message(1)];
      await _pumpTimeline(
        tester,
        timeline: _timeline(messages),
        preference: preference,
      );
      await tester.pump(const Duration(milliseconds: 75));
      final before = _entryOpacity(tester, 'm1')!;
      expect(before, inExclusiveRange(0, 1));

      preference.value = PircMotionPreference.off;
      await tester.pump();
      expect(_entryOpacity(tester, 'm1'), isNull);
      expect(_entryRise(tester, 'm1'), isNull);
      await tester.pumpAndSettle();
      expect(tester.binding.hasScheduledFrame, isFalse);

      // A fresh entry under reduced motion finishes after switching back.
      final second = ValueNotifier(PircMotionPreference.full);
      addTearDown(second.dispose);
      final rows = [_message(2)];
      await _pumpTimeline(
        tester,
        timeline: _timeline(rows),
        preference: second,
      );
      await _pumpTimeline(
        tester,
        timeline: _timeline([...rows, _message(3)]),
        preference: second,
      );
      await tester.pump(const Duration(milliseconds: 75));
      final secondBefore = _entryOpacity(tester, 'm3')!;
      expect(secondBefore, inExclusiveRange(0, 1));
      second.value = PircMotionPreference.reduced;
      await tester.pump();
      expect(_entryOpacity(tester, 'm3'), closeTo(secondBefore, 0.02));
      expect(_entryRise(tester, 'm3'), 0);
      await tester.pump(const Duration(milliseconds: 150));
      expect(_entryOpacity(tester, 'm3'), 1);
      expect(_entryRise(tester, 'm3'), 0);
      await tester.pumpAndSettle();
    });

    testWidgets('the reading anchor holds while a new item enters below', (
      tester,
    ) async {
      final preference = ValueNotifier(PircMotionPreference.full);
      addTearDown(preference.dispose);
      var messages = [for (var i = 0; i < 40; i++) _message(i)];
      await _pumpTimeline(
        tester,
        timeline: _timeline(messages),
        preference: preference,
      );
      await tester.pump();
      final position = tester
          .state<ScrollableState>(find.byType(Scrollable))
          .position;
      position.jumpTo(500);
      await tester.pump();
      final viewport = tester.getRect(find.byType(Scrollable));
      String? anchor;
      double? anchorTop;
      for (var i = 0; i < 40; i++) {
        final finder = find.text('row m$i: Row $i');
        if (finder.evaluate().isEmpty) continue;
        final rect = tester.getRect(finder);
        if (rect.top > viewport.top + 8 && rect.bottom < viewport.bottom - 8) {
          anchor = 'row m$i: Row $i';
          anchorTop = rect.top;
          break;
        }
      }
      expect(anchor, isNotNull);
      expect(anchorTop, isNotNull);

      messages = [...messages, _message(40)];
      await _pumpTimeline(
        tester,
        timeline: _timeline(messages),
        preference: preference,
      );
      await tester.pump();
      expect(tester.getTopLeft(find.text(anchor!)).dy, closeTo(anchorTop!, 1));
      await tester.pump(const Duration(milliseconds: 75));
      expect(tester.getTopLeft(find.text(anchor)).dy, closeTo(anchorTop, 1));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(find.text(anchor)).dy, closeTo(anchorTop, 1));
    });
  });

  group('work timeline jump pill', () {
    testWidgets('floats in with fast fade and scale, is styled and hides on '
        'the jump', (tester) async {
      final preference = ValueNotifier(PircMotionPreference.full);
      addTearDown(preference.dispose);
      var messages = [for (var i = 0; i < 20; i++) _message(i)];
      await _pumpTimeline(
        tester,
        timeline: _timeline(messages),
        preference: preference,
      );
      await tester.pump();

      final position = tester
          .state<ScrollableState>(find.byType(Scrollable))
          .position;
      position.jumpTo(500);
      await tester.pump();
      expect(find.byKey(const ValueKey('work-jump-pill')), findsNothing);
      expect(find.text('New messages'), findsNothing);

      messages = [...messages, _message(20)];
      await _pumpTimeline(
        tester,
        timeline: _timeline(messages),
        preference: preference,
      );
      await tester.pump();
      final pill = find.byKey(const ValueKey('work-jump-pill'));
      expect(pill, findsOneWidget);
      expect(find.text('New messages'), findsOneWidget);
      expect(_jumpOpacity(tester), closeTo(0, 0.001));
      expect(_jumpScale(tester), closeTo(PircMotion.pressScale, 0.001));

      final mid = PircMotion.ease.transform(0.5);
      await tester.pump(const Duration(milliseconds: 75));
      expect(_jumpOpacity(tester), closeTo(mid, 0.02));
      expect(
        _jumpScale(tester),
        closeTo(
          PircMotion.pressScale + (1 - PircMotion.pressScale) * mid,
          0.01,
        ),
      );
      await tester.pump(const Duration(milliseconds: 75));
      expect(_jumpOpacity(tester), 1);
      expect(_jumpScale(tester), closeTo(1, 0.001));

      final colors = PircColorTokens.of(tester.element(pill));
      final elevation = Theme.of(
        tester.element(pill),
      ).extension<PircElevationTokens>()!;
      final visual = find
          .descendant(of: pill, matching: find.byType(DecoratedBox))
          .first;
      final decoration =
          tester.widget<DecoratedBox>(visual).decoration as BoxDecoration;
      expect(decoration.color, colors['surface.layer']);
      expect(decoration.borderRadius, BorderRadius.circular(PircRadius.pill));
      expect(decoration.boxShadow, elevation.pop);
      expect(tester.getSize(visual).height, 36);
      expect(tester.getSize(pill).height, PircSize.touchTargetMin);
      final label = tester.widget<Text>(find.text('New messages'));
      expect(label.style?.color, colors['text.warning']);
      expect(label.style?.fontWeight, FontWeight.w500);
      final icon = tester.widget<Icon>(
        find.descendant(of: pill, matching: find.byType(Icon)),
      );
      expect(icon.icon, LucideIcons.arrowDown);
      expect(icon.size, 16);

      final semantics = tester.ensureSemantics();
      final node = tester.getSemantics(find.bySemanticsLabel('New messages'));
      final data = node.getSemanticsData();
      expect(data.flagsCollection.isButton, isTrue);
      expect(data.hasAction(SemanticsAction.tap), isTrue);
      semantics.dispose();

      // Tapping scrolls to the bottom over the standard sheet duration; the
      // pill is not interactive and gone once settled.
      final away = position.pixels;
      expect(away, greaterThan(500));
      await tester.tap(pill);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 125));
      expect(position.pixels, inExclusiveRange(0, away));
      await tester.pump(const Duration(milliseconds: 125));
      expect(position.pixels, 0);
      expect(
        find.byKey(const ValueKey('work-jump-pill')).hitTestable(),
        findsNothing,
      );
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.byKey(const ValueKey('work-jump-pill')), findsNothing);
      expect(find.text('New messages'), findsNothing);

      // No replay: scrolling up again without new facts shows no pill.
      position.jumpTo(500);
      await tester.pump();
      expect(find.text('New messages'), findsNothing);
    });

    testWidgets('keeps questionWaiting and unseen rules, and reduced or off '
        'motion changes only the fade', (tester) async {
      final preference = ValueNotifier(PircMotionPreference.reduced);
      addTearDown(preference.dispose);
      var messages = [for (var i = 0; i < 20; i++) _message(i)];
      await _pumpTimeline(
        tester,
        timeline: _timeline(messages),
        preference: preference,
      );
      await tester.pump();
      final position = tester
          .state<ScrollableState>(find.byType(Scrollable))
          .position;
      position.jumpTo(500);
      await tester.pump();

      await _pumpTimeline(
        tester,
        timeline: _timeline(messages, questionWaiting: true),
        preference: preference,
      );
      await tester.pump(const Duration(milliseconds: 75));
      expect(find.text('A question waits for you'), findsOneWidget);
      expect(_jumpOpacity(tester), closeTo(0.5, 0.03));
      expect(_jumpScale(tester), 1);
      await tester.pump(const Duration(milliseconds: 75));
      expect(_jumpOpacity(tester), 1);
      expect(_jumpScale(tester), 1);

      // Turning the question off while away hides the pill; it is not
      // tappable during the fade.
      await _pumpTimeline(
        tester,
        timeline: _timeline(messages, questionWaiting: false),
        preference: preference,
      );
      await tester.pump();
      expect(
        find.byKey(const ValueKey('work-jump-pill')).hitTestable(),
        findsNothing,
      );
      await tester.pump(const Duration(milliseconds: 75));
      expect(_jumpOpacity(tester), closeTo(0.5, 0.03));
      await tester.pump(const Duration(milliseconds: 75));
      expect(find.text('A question waits for you'), findsNothing);

      // Reduced motion jumps straight to the bottom.
      messages = [...messages, _message(20)];
      await _pumpTimeline(
        tester,
        timeline: _timeline(messages),
        preference: preference,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.text('New messages'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('work-jump-pill')));
      await tester.pump();
      expect(position.pixels, 0);
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.text('New messages'), findsNothing);

      // Off shows and removes the pill at its end state immediately.
      final off = ValueNotifier(PircMotionPreference.off);
      addTearDown(off.dispose);
      final offMessages = [for (var i = 0; i < 20; i++) _message(i)];
      await _pumpTimeline(
        tester,
        timeline: _timeline(offMessages),
        preference: off,
      );
      final offPosition = tester
          .state<ScrollableState>(find.byType(Scrollable))
          .position;
      offPosition.jumpTo(500);
      await tester.pump();
      await _pumpTimeline(
        tester,
        timeline: _timeline([...offMessages, _message(20)]),
        preference: off,
      );
      await tester.pump();
      expect(find.text('New messages'), findsOneWidget);
      expect(_jumpOpacity(tester), 1);
      expect(_jumpScale(tester), 1);
      await tester.tap(find.byKey(const ValueKey('work-jump-pill')));
      await tester.pump();
      expect(offPosition.pixels, 0);
      expect(find.text('New messages'), findsNothing);
    });

    testWidgets('a midway preference change finishes the pill', (tester) async {
      final preference = ValueNotifier(PircMotionPreference.full);
      addTearDown(preference.dispose);
      var messages = [for (var i = 0; i < 20; i++) _message(i)];
      await _pumpTimeline(
        tester,
        timeline: _timeline(messages),
        preference: preference,
      );
      final position = tester
          .state<ScrollableState>(find.byType(Scrollable))
          .position;
      position.jumpTo(500);
      await tester.pump();
      await _pumpTimeline(
        tester,
        timeline: _timeline([...messages, _message(20)]),
        preference: preference,
      );
      await tester.pump(const Duration(milliseconds: 75));
      expect(_jumpScale(tester), greaterThan(PircMotion.pressScale));
      final before = _jumpOpacity(tester);
      preference.value = PircMotionPreference.off;
      await tester.pump();
      expect(_jumpOpacity(tester), 1);
      expect(_jumpOpacity(tester), greaterThanOrEqualTo(before));
      expect(_jumpScale(tester), 1);

      await _pumpTimeline(
        tester,
        timeline: _timeline([...messages, _message(20), _message(21)]),
        preference: preference,
      );
      await tester.pump();
      expect(find.text('New messages'), findsOneWidget);
      expect(_jumpOpacity(tester), 1);
      expect(_jumpScale(tester), 1);

      preference.value = PircMotionPreference.reduced;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      expect(_jumpOpacity(tester), 1);
      expect(_jumpScale(tester), 1);
    });
  });
}
