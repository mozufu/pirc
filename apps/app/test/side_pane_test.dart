import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/chat/group_conversation_screen.dart';
import 'package:pirc_app/src/chat/group_info_screen.dart';
import 'package:pirc_app/src/chat/pot_conversation_screen.dart';
import 'package:pirc_app/src/chat/pot_profile_screen.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_app/src/router.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/chat_fixtures.dart';
import 'support/harness.dart';
import 'support/work_fixtures.dart';

const _group = '/chat?open=t-mobile';
const _info = '/chat?open=t-mobile&side=group-info';
const _pot = '/chat?open=pot%3Ap-butler';
const _profileInput = '/chat?open=pot:p-butler&side=profile';
const _profile = '/chat?open=pot%3Ap-butler&side=profile';

Uri _location(ProviderContainer container) =>
    container.read(routerProvider).routeInformationProvider.value.uri;

List<Map<String, Object?>> _extraMessages(
  int count, {
  required String threadId,
  required String potId,
}) => [
  for (var i = 0; i < count; i++)
    messageJson(
      8 + i,
      'Older message $i with enough words to wrap at narrow widths.',
      authorKind: i.isEven ? 'pot' : 'user',
      authorId: i.isEven ? potId : null,
      createdAt: at(10, 34) + (i + 1) * 1000,
      threadId: threadId,
    ),
];

/// The color alpha of the side scrim's [tokenName] layer painted at [point],
/// including any ancestor opacity.
double _overlayAlphaAt(
  WidgetTester tester,
  Offset point,
  String tokenName,
  Brightness brightness,
) {
  final token = PircColorTokens(PircTheme.colors(brightness))[tokenName];
  var best = 0.0;
  void consider(Element element, Color? color) {
    if (color == null) return;
    if ((color.r - token.r).abs() > 0.001 ||
        (color.g - token.g).abs() > 0.001 ||
        (color.b - token.b).abs() > 0.001) {
      return;
    }
    final box = element.renderObject;
    if (box is! RenderBox || !box.attached || !box.hasSize) return;
    final rect = box.localToGlobal(Offset.zero) & box.size;
    if (!rect.contains(point)) return;
    var opacity = 1.0;
    element.visitAncestorElements((ancestor) {
      final widget = ancestor.widget;
      if (widget is Opacity) opacity *= widget.opacity;
      if (widget is FadeTransition) opacity *= widget.opacity.value;
      return true;
    });
    final alpha = color.a * opacity;
    if (alpha > best) best = alpha;
  }

  for (final element
      in find.byType(ColoredBox, skipOffstage: false).evaluate()) {
    consider(element, (element.widget as ColoredBox).color);
  }
  for (final element
      in find.byType(DecoratedBox, skipOffstage: false).evaluate()) {
    final decoration = (element.widget as DecoratedBox).decoration;
    if (decoration is BoxDecoration) consider(element, decoration.color);
  }
  return best;
}

double _scrimOverRail(
  WidgetTester tester,
  Brightness brightness, {
  double y = 450,
}) => _overlayAlphaAt(tester, Offset(10, y), 'scrim', brightness);

Color _scrimToken(Brightness brightness) =>
    PircColorTokens(PircTheme.colors(brightness))['scrim'];

double _opacityOf(WidgetTester tester, Finder finder) {
  final elements = finder.evaluate();
  expect(elements, isNotEmpty, reason: '$finder should be mounted');
  var opacity = 1.0;
  elements.first.visitAncestorElements((ancestor) {
    final widget = ancestor.widget;
    if (widget is Opacity) opacity *= widget.opacity;
    if (widget is FadeTransition) opacity *= widget.opacity.value;
    return true;
  });
  return opacity;
}

double _visibleDividerWidth(WidgetTester tester) {
  var total = 0.0;
  for (final element in find.byType(VerticalDivider).evaluate()) {
    final box = element.renderObject;
    if (box is! RenderBox || !box.attached || !box.hasSize) continue;
    var opacity = 1.0;
    element.visitAncestorElements((ancestor) {
      final widget = ancestor.widget;
      if (widget is Opacity) opacity *= widget.opacity;
      if (widget is FadeTransition) opacity *= widget.opacity.value;
      return true;
    });
    total += box.size.width * opacity;
  }
  return total;
}

ScrollableState _scrollableState(WidgetTester tester, Key key) {
  final scrollable = find.descendant(
    of: find.byKey(key, skipOffstage: false),
    matching: find.byType(Scrollable, skipOffstage: false),
    skipOffstage: false,
  );
  expect(scrollable, findsWidgets, reason: 'scrollable for $key');
  return tester.state<ScrollableState>(scrollable.first);
}

bool _hasExcludingAncestor<T extends Widget>(
  WidgetTester tester,
  Finder field,
  bool Function(T widget) test,
) => tester
    .widgetList<T>(
      find.ancestor(of: field, matching: find.byType(T, skipOffstage: false)),
    )
    .any(test);

void _expectInputInert(WidgetTester tester, Key key) {
  final field = find.byKey(key, skipOffstage: false);
  expect(field, findsOneWidget, reason: '$key should stay mounted');
  expect(
    _hasExcludingAncestor<ExcludeSemantics>(
      tester,
      field,
      (widget) => widget.excluding,
    ),
    isTrue,
    reason: '$key is hidden from semantics',
  );
  expect(
    _hasExcludingAncestor<ExcludeFocus>(
      tester,
      field,
      (widget) => widget.excluding,
    ),
    isTrue,
    reason: '$key cannot take focus',
  );
  expect(
    _hasExcludingAncestor<IgnorePointer>(
      tester,
      field,
      (widget) => widget.ignoring,
    ),
    isTrue,
    reason: '$key cannot take a tap',
  );
}

bool _inputFocused(WidgetTester tester, Key key) {
  final field = find.byKey(key, skipOffstage: false);
  final editable = find.descendant(
    of: field,
    matching: find.byType(EditableText, skipOffstage: false),
    skipOffstage: false,
  );
  if (editable.evaluate().isEmpty) return false;
  return tester.widget<EditableText>(editable.first).focusNode.hasFocus;
}

Future<void> _resize(
  WidgetTester tester,
  double width, {
  double height = 900,
  bool settle = true,
}) async {
  tester.view.physicalSize = Size(width, height);
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
  }
}

Future<(FakeGateway, ProviderContainer)> _pumpGroup(
  WidgetTester tester, {
  required String location,
  double width = 700,
  double height = 900,
  bool reduceMotion = true,
  int extraMessages = 0,
  Map<String, Object>? prefs,
}) async {
  final fixture = GroupFixture();
  if (extraMessages > 0) {
    fixture.messages.addAll(
      _extraMessages(extraMessages, threadId: 't-mobile', potId: 'p-butler'),
    );
  }
  final gateway = fixture.install();
  final container = await pumpApp(
    tester,
    gateway: gateway,
    width: width,
    height: height,
    location: location,
    reduceMotion: reduceMotion,
    saved: prefs == null
        ? null
        : Saved(
            prefs: {PrefKeys.gatewayUrl: 'https://gateway.test/', ...prefs},
          ),
    overrides: [clockProvider.overrideWithValue(() => fixedNow)],
  );
  return (gateway, container);
}

Future<(FakeGateway, ProviderContainer)> _pumpProfile(
  WidgetTester tester, {
  required String location,
  double width = 700,
  double height = 900,
  bool reduceMotion = true,
  int extraMessages = 0,
  Map<String, Object>? prefs,
}) async {
  final fixture = PotProfileFixture();
  // No idle pulsing row while full motion is under test.
  fixture.pots[1]['status'] = 'idle';
  if (extraMessages > 0) {
    fixture.messages.addAll(
      _extraMessages(extraMessages, threadId: 't-butler', potId: 'p-butler'),
    );
  }
  final gateway = fixture.install();
  final container = await pumpApp(
    tester,
    gateway: gateway,
    width: width,
    height: height,
    location: location,
    reduceMotion: reduceMotion,
    saved: prefs == null
        ? null
        : Saved(
            prefs: {PrefKeys.gatewayUrl: 'https://gateway.test/', ...prefs},
          ),
    overrides: [clockProvider.overrideWithValue(() => fixedNow)],
  );
  return (gateway, container);
}

Future<void> _tapRailWork(WidgetTester tester) async {
  final work = find.text('Work');
  expect(work, findsWidgets);
  final center = tester.getCenter(work.first);
  expect(center.dx, lessThan(76), reason: 'the tap is on the rail');
  await tester.tapAt(center);
}

void main() {
  group('700 portrait scrim over the rail', () {
    for (final brightness in Brightness.values) {
      appTest('profile ${brightness.name}: scrim covers rail and one tap '
          'over the rail closes it once', (tester) async {
        final (_, container) = await _pumpProfile(
          tester,
          location: _profileInput,
        );
        expect(find.byType(PotProfileScreen), findsOneWidget);
        final side = tester.getRect(find.byType(PotProfileScreen));
        expect(side.width, closeTo(440, 0.5));
        expect(side.right, closeTo(700, 0.5));
        expect(
          _scrimOverRail(tester, brightness),
          closeTo(_scrimToken(brightness).a, 0.01),
        );

        await _tapRailWork(tester);
        await tester.pumpAndSettle();
        expect(_location(container).toString(), _pot);
        expect(find.byType(PotProfileScreen), findsNothing);
        expect(find.byType(PotConversationScreen), findsOneWidget);
        expect(
          tester
              .widget<AdaptiveScaffold>(find.byType(AdaptiveScaffold))
              .selectedIndex,
          AppTab.chat.index,
          reason: 'the tap dismissed the pane and did not switch tabs',
        );
        expect(_scrimOverRail(tester, brightness), 0);
      });

      appTest('group ${brightness.name}: scrim covers rail and one tap '
          'over the rail closes it once', (tester) async {
        final (_, container) = await _pumpGroup(tester, location: _info);
        expect(find.byType(GroupInfoScreen), findsOneWidget);
        final side = tester.getRect(find.byType(GroupInfoScreen));
        expect(side.width, closeTo(440, 0.5));
        expect(side.right, closeTo(700, 0.5));
        expect(
          _scrimOverRail(tester, brightness),
          closeTo(_scrimToken(brightness).a, 0.01),
        );

        await _tapRailWork(tester);
        await tester.pumpAndSettle();
        expect(_location(container).toString(), _group);
        expect(find.byType(GroupInfoScreen), findsNothing);
        expect(find.byType(GroupConversationScreen), findsOneWidget);
        expect(
          tester
              .widget<AdaptiveScaffold>(find.byType(AdaptiveScaffold))
              .selectedIndex,
          AppTab.chat.index,
          reason: 'the tap dismissed the pane and did not switch tabs',
        );
        expect(_scrimOverRail(tester, brightness), 0);
      });
    }

    appTest('tapping the scrim over the conversation and swiping the pane '
        'rightward each close once', (tester) async {
      final (_, container) = await _pumpGroup(
        tester,
        location: _info,
        reduceMotion: false,
      );
      final side = tester.getRect(find.byType(GroupInfoScreen));
      expect(side.left, closeTo(260, 0.5));

      // The body part of the scrim, left of the 440 pane.
      await tester.tapAt(Offset(side.left / 2, 450));
      await tester.pumpAndSettle();
      expect(_location(container).toString(), _group);
      expect(find.byType(GroupInfoScreen), findsNothing);

      // Reopen, then drag the pane rightward past its commit distance.
      container.read(routerProvider).go(_info);
      await tester.pumpAndSettle();
      final reopened = tester.getRect(find.byType(GroupInfoScreen));
      expect(reopened.left, closeTo(260, 0.5));

      final gesture = await tester.startGesture(reopened.center);
      await gesture.moveBy(const Offset(60, 0));
      await tester.pump();
      await gesture.moveBy(const Offset(210, 0));
      await tester.pump();
      final dragged = tester.getRect(find.byType(GroupInfoScreen));
      expect(
        dragged.left,
        greaterThan(reopened.left + 120),
        reason: 'the pane follows the rightward drag',
      );
      await gesture.up();
      await tester.pumpAndSettle();
      expect(_location(container).toString(), _group);
      expect(find.byType(GroupInfoScreen), findsNothing);
      expect(find.byType(GroupConversationScreen), findsOneWidget);
      expect(
        tester
            .widget<AdaptiveScaffold>(find.byType(AdaptiveScaffold))
            .selectedIndex,
        AppTab.chat.index,
      );
    });
  });

  group('portrait side motion', () {
    appTest('700: enter and exit use enter/exit with the scrim over the rail '
        'and block pass-through while closing', (tester) async {
      final (_, container) = await _pumpGroup(
        tester,
        location: _group,
        reduceMotion: false,
      );
      final conversation = tester.getRect(find.byType(GroupConversationScreen));
      final composer = find.byKey(const ValueKey('thread-composer-field'));
      final composerPoint = Offset(
        tester.getRect(composer).left + 20,
        tester.getRect(composer).center.dy,
      );
      final token = _scrimToken(Brightness.light);

      container.read(routerProvider).go(_info);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      final entering = PircMotion.enterCurve.transform(0.5);
      final enteringSide = tester.getRect(find.byType(GroupInfoScreen));
      expect(enteringSide.width, closeTo(440, 0.5));
      expect(
        enteringSide.left,
        closeTo(700 - 440 * entering, 0.5),
        reason: 'enter uses enterCurve over 300 ms',
      );
      expect(
        tester.getRect(find.byType(GroupConversationScreen)),
        conversation,
        reason: 'the content stays put under the entering pane',
      );
      expect(
        _scrimOverRail(tester, Brightness.light),
        closeTo(token.a * entering, 0.01),
      );
      expect(
        _scrimOverRail(tester, Brightness.light, y: 150),
        closeTo(token.a * entering, 0.01),
      );
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pumpAndSettle();
      expect(
        tester.getRect(find.byType(GroupInfoScreen)).left,
        closeTo(260, 0.5),
      );
      expect(_scrimOverRail(tester, Brightness.light), closeTo(token.a, 0.01));

      // Dismissing over the rail starts the 200 ms exit.
      await tester.tapAt(const Offset(10, 450));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      final exiting = PircMotion.exitCurve.transform(0.5);
      final exitingSide = tester.getRect(find.byType(GroupInfoScreen));
      expect(exitingSide.width, closeTo(440, 0.5));
      expect(
        exitingSide.left,
        closeTo(260 + 440 * exiting, 0.5),
        reason: 'exit uses exitCurve over 200 ms',
      );
      expect(
        _scrimOverRail(tester, Brightness.light),
        closeTo(token.a * (1 - exiting), 0.01),
      );
      expect(find.byType(GroupInfoScreen), findsOneWidget);

      // While closing, the barrier still swallows taps over the rail and the
      // exposed conversation; nothing behind it activates or focuses.
      await _tapRailWork(tester);
      await tester.tapAt(composerPoint);
      await tester.pump();
      expect(_location(container).toString(), _group);
      expect(
        tester
            .widget<AdaptiveScaffold>(find.byType(AdaptiveScaffold))
            .selectedIndex,
        AppTab.chat.index,
      );
      expect(
        _inputFocused(tester, const ValueKey('thread-composer-field')),
        isFalse,
      );

      await tester.pump(const Duration(milliseconds: 100));
      await tester.pumpAndSettle();
      expect(find.byType(GroupInfoScreen), findsNothing);
      expect(_scrimOverRail(tester, Brightness.light), 0);
      await tester.tapAt(composerPoint);
      await tester.pump();
      expect(
        _inputFocused(tester, const ValueKey('thread-composer-field')),
        isTrue,
        reason: 'the conversation is usable again after the exit',
      );
    });

    appTest('700: reduced motion fades in place at 150 ms linear', (
      tester,
    ) async {
      final (_, container) = await _pumpGroup(
        tester,
        location: _group,
        reduceMotion: true,
      );
      final token = _scrimToken(Brightness.light);
      container.read(routerProvider).go(_info);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 75));
      final enteringSide = tester.getRect(find.byType(GroupInfoScreen));
      expect(enteringSide.left, closeTo(260, 0.5));
      expect(enteringSide.width, closeTo(440, 0.5));
      expect(
        _scrimOverRail(tester, Brightness.light),
        closeTo(token.a * 0.5, 0.02),
      );
      expect(
        _opacityOf(tester, find.byType(GroupInfoScreen)),
        closeTo(0.5, 0.08),
      );
      await tester.pump(const Duration(milliseconds: 75));
      await tester.pumpAndSettle();
      expect(_scrimOverRail(tester, Brightness.light), closeTo(token.a, 0.01));
      expect(
        _opacityOf(tester, find.byType(GroupInfoScreen)),
        closeTo(1, 0.02),
      );

      await tester.tapAt(const Offset(10, 450));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 75));
      expect(find.byType(GroupInfoScreen), findsOneWidget);
      expect(
        tester.getRect(find.byType(GroupInfoScreen)).left,
        closeTo(260, 0.5),
      );
      expect(
        _scrimOverRail(tester, Brightness.light),
        closeTo(token.a * 0.5, 0.02),
      );
      expect(
        _opacityOf(tester, find.byType(GroupInfoScreen)),
        closeTo(0.5, 0.08),
      );
      await tester.pump(const Duration(milliseconds: 75));
      await tester.pumpAndSettle();
      expect(find.byType(GroupInfoScreen), findsNothing);
      expect(_scrimOverRail(tester, Brightness.light), 0);
      expect(_location(container).toString(), _group);
    });

    appTest('700: off jumps to the end state and a live switch off finishes '
        'an entering pane', (tester) async {
      final (_, container) = await _pumpGroup(
        tester,
        location: _group,
        reduceMotion: false,
        prefs: {PrefKeys.motion: 'off'},
      );
      final token = _scrimToken(Brightness.light);
      container.read(routerProvider).go(_info);
      await tester.pump();
      await tester.pump();
      expect(find.byType(GroupInfoScreen), findsOneWidget);
      expect(
        tester.getRect(find.byType(GroupInfoScreen)).left,
        closeTo(260, 0.5),
      );
      expect(_scrimOverRail(tester, Brightness.light), closeTo(token.a, 0.01));
      expect(
        _opacityOf(tester, find.byType(GroupInfoScreen)),
        closeTo(1, 0.02),
      );

      await tester.tapAt(const Offset(10, 450));
      await tester.pump();
      await tester.pump();
      expect(find.byType(GroupInfoScreen), findsNothing);
      expect(_scrimOverRail(tester, Brightness.light), 0);
      expect(_location(container).toString(), _group);

      // Switch full -> off midway through an enter.
      container
          .read(motionPreferenceProvider.notifier)
          .select(PircMotionPreference.full);
      await tester.pump();
      container.read(routerProvider).go(_info);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      final midway = tester.getRect(find.byType(GroupInfoScreen)).left;
      expect(midway, greaterThan(260), reason: 'the full enter is in flight');
      container
          .read(motionPreferenceProvider.notifier)
          .select(PircMotionPreference.off);
      await tester.pump();
      expect(
        tester.getRect(find.byType(GroupInfoScreen)).left,
        closeTo(260, 0.5),
      );
      expect(_scrimOverRail(tester, Brightness.light), closeTo(token.a, 0.01));
      expect(
        _opacityOf(tester, find.byType(GroupInfoScreen)),
        closeTo(1, 0.02),
      );
      await tester.pumpAndSettle();
      expect(find.byType(GroupInfoScreen), findsOneWidget);
    });
  });

  group('700 → 1000 → 1300 → 700 state', () {
    appTest('group info: draft, selection, conversation scroll and side '
        'scroll survive', (tester) async {
      final (_, container) = await _pumpGroup(
        tester,
        location: _group,
        height: 500,
        extraMessages: 30,
      );
      const composerKey = ValueKey('thread-composer-field');
      final composer = find.byKey(composerKey);
      await tester.enterText(composer, 'Keep this group draft');
      await tester.pump();
      tester.widget<TextField>(composer).controller!.selection =
          const TextSelection(baseOffset: 2, extentOffset: 6);
      await tester.pump();

      final threadList = find.byKey(const ValueKey('thread-list'));
      await tester.drag(threadList, const Offset(0, 300));
      await tester.pumpAndSettle();
      final threadState = _scrollableState(
        tester,
        const ValueKey('thread-list'),
      );
      final threadPixels = threadState.position.pixels;
      expect(threadPixels, greaterThan(0));

      await tester.tap(find.byTooltip('Group info'));
      await tester.pumpAndSettle();
      expect(_location(container).toString(), _info);
      expect(find.byType(GroupInfoScreen), findsOneWidget);

      final infoScroll = find.byKey(const ValueKey('group-info-scroll'));
      await tester.drag(infoScroll, const Offset(0, -160));
      await tester.pumpAndSettle();
      final infoState = _scrollableState(
        tester,
        const ValueKey('group-info-scroll'),
      );
      final infoPixels = infoState.position.pixels;
      expect(infoPixels, greaterThan(0));

      for (final width in [1000.0, 1300.0, 700.0]) {
        await _resize(tester, width, height: 500);
        expect(_location(container).toString(), _info, reason: '$width uri');
        expect(tester.takeException(), isNull, reason: '$width');
        final field = tester.widget<TextField>(
          find.byKey(composerKey, skipOffstage: false),
        );
        expect(
          field.controller!.text,
          'Keep this group draft',
          reason: '$width draft',
        );
        expect(
          field.controller!.selection,
          const TextSelection(baseOffset: 2, extentOffset: 6),
          reason: '$width selection',
        );
        expect(
          _scrollableState(
            tester,
            const ValueKey('thread-list'),
          ).position.pixels,
          closeTo(threadPixels, 0.5),
          reason: '$width conversation scroll',
        );
        expect(find.byType(GroupInfoScreen), findsOneWidget, reason: '$width');
        expect(
          _scrollableState(
            tester,
            const ValueKey('group-info-scroll'),
          ).position.pixels,
          closeTo(infoPixels, 0.5),
          reason: '$width side scroll',
        );
      }

      // Back at 700 it is again the 440 pane with the scrim over the rail.
      final side = tester.getRect(find.byType(GroupInfoScreen));
      expect(side.width, closeTo(440, 0.5));
      expect(side.right, closeTo(700, 0.5));
      expect(
        _scrimOverRail(tester, Brightness.light),
        closeTo(_scrimToken(Brightness.light).a, 0.01),
      );
    });

    appTest('profile: draft, selection, conversation scroll and side scroll '
        'survive', (tester) async {
      final (_, container) = await _pumpProfile(
        tester,
        location: _pot,
        height: 500,
        extraMessages: 30,
      );
      const composerKey = ValueKey('thread-composer-field');
      final composer = find.byKey(composerKey);
      await tester.enterText(composer, 'Keep this profile draft');
      await tester.pump();
      tester.widget<TextField>(composer).controller!.selection =
          const TextSelection(baseOffset: 3, extentOffset: 8);
      await tester.pump();

      final threadList = find.byKey(const ValueKey('thread-list'));
      await tester.drag(threadList, const Offset(0, 300));
      await tester.pumpAndSettle();
      final threadPixels = _scrollableState(
        tester,
        const ValueKey('thread-list'),
      ).position.pixels;
      expect(threadPixels, greaterThan(0));

      await tester.tap(find.byKey(const ValueKey('thread-header')));
      await tester.pumpAndSettle();
      expect(_location(container).toString(), _profile);
      expect(find.byType(PotProfileScreen), findsOneWidget);

      final profileScroll = find.byKey(const ValueKey('profile-scroll'));
      await tester.drag(profileScroll, const Offset(0, -160));
      await tester.pumpAndSettle();
      final profilePixels = _scrollableState(
        tester,
        const ValueKey('profile-scroll'),
      ).position.pixels;
      expect(profilePixels, greaterThan(0));

      for (final width in [1000.0, 1300.0, 700.0]) {
        await _resize(tester, width, height: 500);
        expect(_location(container).toString(), _profile, reason: '$width uri');
        expect(tester.takeException(), isNull, reason: '$width');
        final field = tester.widget<TextField>(
          find.byKey(composerKey, skipOffstage: false),
        );
        expect(
          field.controller!.text,
          'Keep this profile draft',
          reason: '$width draft',
        );
        expect(
          field.controller!.selection,
          const TextSelection(baseOffset: 3, extentOffset: 8),
          reason: '$width selection',
        );
        expect(
          _scrollableState(
            tester,
            const ValueKey('thread-list'),
          ).position.pixels,
          closeTo(threadPixels, 0.5),
          reason: '$width conversation scroll',
        );
        expect(find.byType(PotProfileScreen), findsOneWidget, reason: '$width');
        expect(
          _scrollableState(
            tester,
            const ValueKey('profile-scroll'),
          ).position.pixels,
          closeTo(profilePixels, 0.5),
          reason: '$width side scroll',
        );
      }

      final side = tester.getRect(find.byType(PotProfileScreen));
      expect(side.width, closeTo(440, 0.5));
      expect(side.right, closeTo(700, 0.5));
      expect(
        _scrimOverRail(tester, Brightness.light),
        closeTo(_scrimToken(Brightness.light).a, 0.01),
      );
    });
  });

  group('1000 landscape side pane', () {
    appTest('side cross-fades with fast, content keeps its position and the '
        'hidden input is inert', (tester) async {
      final (_, container) = await _pumpGroup(
        tester,
        location: _group,
        width: 1000,
        reduceMotion: false,
      );
      const composerKey = ValueKey('thread-composer-field');
      final composer = find.byKey(composerKey);
      await tester.tap(composer);
      await tester.enterText(composer, 'Keep in landscape');
      await tester.pump();
      tester.widget<TextField>(composer).controller!.selection =
          const TextSelection(baseOffset: 0, extentOffset: 4);
      await tester.pump();
      expect(_inputFocused(tester, composerKey), isTrue);

      final conversation = tester.getRect(find.byType(GroupConversationScreen));
      expect(conversation.left, closeTo(398, 0.5));

      container.read(routerProvider).go(_info);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 75));
      final fade = PircMotion.ease.transform(0.5);
      final sideFinder = find.byType(GroupInfoScreen, skipOffstage: false);
      final contentFinder = find.byType(
        GroupConversationScreen,
        skipOffstage: false,
      );
      expect(
        tester.getRect(contentFinder),
        conversation,
        reason: 'landscape cross-fade does not move the content',
      );
      expect(_opacityOf(tester, contentFinder), closeTo(1 - fade, 0.03));
      expect(_opacityOf(tester, sideFinder), closeTo(fade, 0.03));
      final enteringSide = tester.getRect(sideFinder);
      expect(enteringSide.left, closeTo(398, 0.5));
      expect(enteringSide.width, closeTo(602, 0.5));
      expect(_inputFocused(tester, composerKey), isFalse);
      _expectInputInert(tester, composerKey);

      await tester.pump(const Duration(milliseconds: 75));
      await tester.pumpAndSettle();
      expect(
        tester.getRect(find.byType(GroupInfoScreen)),
        enteringSide,
        reason: 'the side replaces the content in the same area',
      );
      expect(find.byType(GroupConversationScreen), findsNothing);
      expect(
        find.byType(GroupConversationScreen, skipOffstage: false),
        findsOneWidget,
      );
      _expectInputInert(tester, composerKey);
      final field = tester.widget<TextField>(
        find.byKey(composerKey, skipOffstage: false),
      );
      expect(field.controller!.text, 'Keep in landscape');
      expect(
        field.controller!.selection,
        const TextSelection(baseOffset: 0, extentOffset: 4),
      );

      // Closing cross-fades back over the same 150 ms; the exiting side is
      // inert and cannot be tapped.
      container.read(routerProvider).go(_group);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 75));
      expect(
        tester.getRect(
          find.byType(GroupConversationScreen, skipOffstage: false),
        ),
        conversation,
      );
      expect(
        _opacityOf(tester, contentFinder),
        closeTo(fade, 0.03),
        reason: 'the returning content fades in',
      );
      expect(
        _opacityOf(tester, sideFinder),
        closeTo(1 - fade, 0.03),
        reason: 'the exiting side fades out',
      );
      expect(
        _hasExcludingAncestor<IgnorePointer>(
          tester,
          sideFinder,
          (widget) => widget.ignoring,
        ),
        isTrue,
      );
      expect(
        _hasExcludingAncestor<ExcludeFocus>(
          tester,
          sideFinder,
          (widget) => widget.excluding,
        ),
        isTrue,
      );
      expect(
        _hasExcludingAncestor<ExcludeSemantics>(
          tester,
          sideFinder,
          (widget) => widget.excluding,
        ),
        isTrue,
      );

      await tester.pump(const Duration(milliseconds: 75));
      await tester.pumpAndSettle();
      expect(find.byType(GroupInfoScreen), findsNothing);
      expect(find.byType(GroupConversationScreen), findsOneWidget);
      expect(_opacityOf(tester, contentFinder), closeTo(1, 0.02));
      final after = tester.widget<TextField>(
        find.byKey(composerKey, skipOffstage: false),
      );
      expect(after.controller!.text, 'Keep in landscape');
      expect(
        after.controller!.selection,
        const TextSelection(baseOffset: 0, extentOffset: 4),
      );
    });

    appTest('reduced motion and off still settle to the same layout', (
      tester,
    ) async {
      // Reduced: a 150 ms linear fade, no position change.
      var (_, container) = await _pumpGroup(
        tester,
        location: _group,
        width: 1000,
        reduceMotion: true,
      );
      container.read(routerProvider).go(_info);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 75));
      expect(
        _opacityOf(tester, find.byType(GroupInfoScreen, skipOffstage: false)),
        closeTo(0.5, 0.05),
      );
      expect(
        _opacityOf(
          tester,
          find.byType(GroupConversationScreen, skipOffstage: false),
        ),
        closeTo(0.5, 0.05),
      );
      await tester.pump(const Duration(milliseconds: 75));
      await tester.pumpAndSettle();
      expect(
        _opacityOf(tester, find.byType(GroupInfoScreen)),
        closeTo(1, 0.02),
      );
      await disposeApp(tester);

      // Off: no transition at all.
      (_, container) = await _pumpGroup(
        tester,
        location: _group,
        width: 1000,
        reduceMotion: false,
        prefs: {PrefKeys.motion: 'off'},
      );
      container.read(routerProvider).go(_info);
      await tester.pump();
      await tester.pump();
      expect(find.byType(GroupInfoScreen), findsOneWidget);
      expect(
        _opacityOf(tester, find.byType(GroupInfoScreen)),
        closeTo(1, 0.02),
      );
      expect(find.byType(GroupConversationScreen), findsNothing);
    });
  });

  group('1300 desktop side pane', () {
    appTest('standard animates the visible width to 400, the pane stays laid '
        'out at 400, the divider collapses and the middle column resizes', (
      tester,
    ) async {
      final (_, container) = await _pumpGroup(
        tester,
        location: _group,
        width: 1300,
        reduceMotion: false,
      );
      const composerKey = ValueKey('thread-composer-field');
      final composer = find.byKey(composerKey);
      await tester.enterText(composer, 'Keep in desktop');
      await tester.pump();
      tester.widget<TextField>(composer).controller!.selection =
          const TextSelection(baseOffset: 1, extentOffset: 5);
      await tester.pump();

      final before = tester.getRect(find.byType(GroupConversationScreen));
      expect(before.width, closeTo(760, 0.5));
      expect(find.byType(VerticalDivider), findsNWidgets(2));
      expect(_visibleDividerWidth(tester), closeTo(2, 0.01));

      container.read(routerProvider).go(_info);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 125));
      final progress = PircMotion.standardCurve.transform(0.5);
      final sideFinder = find.byType(GroupInfoScreen, skipOffstage: false);
      expect(
        tester.getSize(sideFinder).width,
        closeTo(400, 0.5),
        reason: 'the right pane keeps a fixed 400 layout width',
      );
      final middle = tester.getRect(
        find.byType(GroupConversationScreen, skipOffstage: false),
      );
      expect(
        middle.width,
        closeTo((886 - 400 * progress).clamp(0, 760), 2.0),
        reason: 'the middle column only changes its available width',
      );
      final dividerWidth = _visibleDividerWidth(tester);
      expect(dividerWidth, greaterThan(2.01));
      expect(dividerWidth, lessThan(2.999));

      await tester.pump(const Duration(milliseconds: 125));
      await tester.pumpAndSettle();
      final fullSide = tester.getRect(find.byType(GroupInfoScreen));
      expect(fullSide.width, closeTo(400, 0.5));
      expect(fullSide.right, closeTo(1300, 0.5));
      expect(
        tester.getRect(find.byType(GroupConversationScreen)).width,
        closeTo(485, 1.5),
      );
      expect(find.byType(VerticalDivider), findsNWidgets(3));
      expect(_visibleDividerWidth(tester), closeTo(3, 0.01));
      final field = tester.widget<TextField>(find.byKey(composerKey));
      expect(field.controller!.text, 'Keep in desktop');
      expect(
        field.controller!.selection,
        const TextSelection(baseOffset: 1, extentOffset: 5),
      );

      // Closing reverses the width animation; the pane keeps its 400 layout
      // width until it is gone, and the middle column returns to 760.
      container.read(routerProvider).go(_group);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 125));
      expect(
        tester.getSize(find.byType(GroupInfoScreen, skipOffstage: false)).width,
        closeTo(400, 0.5),
      );
      expect(
        tester
            .getRect(find.byType(GroupConversationScreen, skipOffstage: false))
            .width,
        greaterThan(700),
      );
      await tester.pump(const Duration(milliseconds: 125));
      await tester.pumpAndSettle();
      expect(find.byType(GroupInfoScreen), findsNothing);
      expect(
        tester.getRect(find.byType(GroupConversationScreen)).width,
        closeTo(760, 0.5),
      );
      expect(find.byType(VerticalDivider), findsNWidgets(2));
      final after = tester.widget<TextField>(find.byKey(composerKey));
      expect(after.controller!.text, 'Keep in desktop');
      expect(
        after.controller!.selection,
        const TextSelection(baseOffset: 1, extentOffset: 5),
      );
    });

    appTest('reduced motion and off change the width without sliding', (
      tester,
    ) async {
      var (_, container) = await _pumpGroup(
        tester,
        location: _group,
        width: 1300,
        reduceMotion: true,
      );
      container.read(routerProvider).go(_info);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 75));
      final sideFinder = find.byType(GroupInfoScreen, skipOffstage: false);
      expect(tester.getSize(sideFinder).width, closeTo(400, 0.5));
      expect(_opacityOf(tester, sideFinder), closeTo(0.5, 0.08));
      final middle = tester.getRect(
        find.byType(GroupConversationScreen, skipOffstage: false),
      );
      expect(
        middle.width,
        closeTo(485, 2.0),
        reason: 'reduced motion does not animate the width',
      );
      await tester.pump(const Duration(milliseconds: 75));
      await tester.pumpAndSettle();
      expect(_opacityOf(tester, sideFinder), closeTo(1, 0.02));
      await disposeApp(tester);

      (_, container) = await _pumpGroup(
        tester,
        location: _group,
        width: 1300,
        reduceMotion: false,
        prefs: {PrefKeys.motion: 'off'},
      );
      container.read(routerProvider).go(_info);
      await tester.pump();
      await tester.pump();
      expect(find.byType(GroupInfoScreen), findsOneWidget);
      expect(tester.getSize(sideFinder).width, closeTo(400, 0.5));
      expect(_opacityOf(tester, sideFinder), closeTo(1, 0.02));
    });
  });
}
