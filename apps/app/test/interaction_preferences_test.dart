import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_ui/pirc_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/harness.dart';

Future<void> _scrollTo(WidgetTester tester, Finder finder) async {
  await tester.scrollUntilVisible(finder, 200);
  await tester.pumpAndSettle();
}

Future<void> _scrollToTop(WidgetTester tester) async {
  await tester.fling(find.byType(ListView).first, const Offset(0, 5000), 5000);
  await tester.pumpAndSettle();
}

Finder _switchIn(String rowKey) => find.descendant(
  of: find.byKey(ValueKey(rowKey)),
  matching: find.byType(PircSwitch),
);

Color _rowFocusColor(WidgetTester tester, String rowKey) {
  final decorationBox = tester.widget<DecoratedBox>(
    find
        .descendant(
          of: find.byKey(ValueKey(rowKey)),
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is DecoratedBox &&
                widget.position == DecorationPosition.foreground &&
                widget.decoration is BoxDecoration,
          ),
        )
        .first,
  );
  final decoration = decorationBox.decoration as BoxDecoration;
  return (decoration.border! as Border).top.color;
}

Future<void> _toggle(WidgetTester tester, String rowKey) async {
  await _scrollTo(tester, find.byKey(ValueKey(rowKey)));
  await tester.tapAt(tester.getCenter(_switchIn(rowKey)));
  await tester.pumpAndSettle();
}

void main() {
  appTest('interaction preferences have the P72 defaults', (tester) async {
    final container = await pumpApp(
      tester,
      gateway: FakeGateway(),
      location: '/settings/general',
    );
    expect(
      container.read(motionPreferenceProvider),
      PircMotionPreference.system,
    );
    expect(container.read(avatarMovementProvider), isFalse);
    expect(container.read(characterRevealProvider), isFalse);
    expect(container.read(proactiveExpressionsProvider), isFalse);
    expect(container.read(idleMotionProvider), isTrue);
    expect(container.read(hapticsProvider), isTrue);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(PrefKeys.motion), isNull);
  });

  appTest('invalid stored values fall back to the safe defaults', (
    tester,
  ) async {
    final container = await pumpApp(
      tester,
      gateway: FakeGateway(),
      saved: Saved(
        prefs: {
          PrefKeys.gatewayUrl: 'https://gateway.test/',
          PrefKeys.motion: 'not-a-motion-level',
        },
      ),
      location: '/settings/general',
    );
    expect(
      container.read(motionPreferenceProvider),
      PircMotionPreference.system,
    );
    expect(container.read(avatarMovementProvider), isFalse);
    expect(container.read(characterRevealProvider), isFalse);
    expect(container.read(proactiveExpressionsProvider), isFalse);
    expect(container.read(idleMotionProvider), isTrue);
    expect(container.read(hapticsProvider), isTrue);
  });

  appTest('wrong-type stored values fall back safely without throwing', (
    tester,
  ) async {
    final container = await pumpApp(
      tester,
      gateway: FakeGateway(),
      saved: Saved(
        prefs: {
          PrefKeys.gatewayUrl: 'https://gateway.test/',
          // A wrong type would throw in SharedPreferences.getString/getBool;
          // every interaction preference must fall back instead.
          PrefKeys.motion: 7,
          PrefKeys.avatarMovement: 'true',
          PrefKeys.characterReveal: 1,
          PrefKeys.proactiveExpressions: 'on',
          PrefKeys.idleMotion: 0,
          PrefKeys.haptics: 'off',
          PrefKeys.language: 12,
          PrefKeys.appearance: true,
          PrefKeys.textScale: 'large',
          PrefKeys.startTab: 3,
          PrefKeys.timeZone: false,
        },
      ),
      location: '/settings/general',
    );
    expect(
      container.read(motionPreferenceProvider),
      PircMotionPreference.system,
    );
    expect(container.read(avatarMovementProvider), isFalse);
    expect(container.read(characterRevealProvider), isFalse);
    expect(container.read(proactiveExpressionsProvider), isFalse);
    expect(container.read(idleMotionProvider), isTrue);
    expect(container.read(hapticsProvider), isTrue);
    expect(container.read(languageProvider), isNull);
    expect(container.read(themeModeProvider), ThemeMode.system);
    expect(container.read(textScaleProvider), 1.0);
    expect(container.read(startTabProvider), '/chat');
    expect(container.read(timeZoneProvider), isNull);
  });

  appTest('stored interaction preferences are read back', (tester) async {
    final container = await pumpApp(
      tester,
      gateway: FakeGateway(),
      saved: Saved(
        prefs: {
          PrefKeys.gatewayUrl: 'https://gateway.test/',
          PrefKeys.motion: 'reduced',
          PrefKeys.avatarMovement: false,
          PrefKeys.characterReveal: true,
          PrefKeys.proactiveExpressions: true,
          PrefKeys.idleMotion: false,
          PrefKeys.haptics: false,
        },
      ),
      location: '/settings/general',
    );
    expect(
      container.read(motionPreferenceProvider),
      PircMotionPreference.reduced,
    );
    expect(container.read(avatarMovementProvider), isFalse);
    expect(container.read(characterRevealProvider), isTrue);
    expect(container.read(proactiveExpressionsProvider), isTrue);
    expect(container.read(idleMotionProvider), isFalse);
    expect(container.read(hapticsProvider), isFalse);
  });

  appTest('an explicitly saved avatar movement on is read back', (
    tester,
  ) async {
    final container = await pumpApp(
      tester,
      gateway: FakeGateway(),
      saved: Saved(
        prefs: {
          PrefKeys.gatewayUrl: 'https://gateway.test/',
          PrefKeys.avatarMovement: true,
        },
      ),
      location: '/settings/general',
    );
    expect(container.read(avatarMovementProvider), isTrue);
  });

  appTest('the app exposes the effective motion policy and updates it', (
    tester,
  ) async {
    final container = await pumpApp(
      tester,
      gateway: FakeGateway(),
      location: '/settings/general',
    );
    PircMotionLevel level() =>
        PircMotionPolicy.of(tester.element(find.byType(Scaffold).first)).level;

    expect(level(), PircMotionLevel.full);
    container
        .read(motionPreferenceProvider.notifier)
        .select(PircMotionPreference.reduced);
    await tester.pump();
    expect(level(), PircMotionLevel.reduced);
    container
        .read(motionPreferenceProvider.notifier)
        .select(PircMotionPreference.off);
    await tester.pump();
    expect(level(), PircMotionLevel.off);
    container
        .read(motionPreferenceProvider.notifier)
        .select(PircMotionPreference.full);
    await tester.pump();
    expect(level(), PircMotionLevel.full);
  });

  appTest('system reduced motion takes priority over the app full setting', (
    tester,
  ) async {
    final container = await pumpApp(
      tester,
      gateway: FakeGateway(),
      reduceMotion: true,
      saved: Saved(
        prefs: {
          PrefKeys.gatewayUrl: 'https://gateway.test/',
          PrefKeys.motion: 'full',
        },
      ),
      location: '/settings/general',
    );
    expect(container.read(motionPreferenceProvider), PircMotionPreference.full);
    final policy = PircMotionPolicy.of(
      tester.element(find.byType(Scaffold).first),
    );
    expect(policy.level, PircMotionLevel.reduced);
  });

  appTest('general settings select motion effects with grouped check rows', (
    tester,
  ) async {
    final container = await pumpApp(
      tester,
      gateway: FakeGateway(),
      location: '/settings/general',
    );
    for (final value in PircMotionPreference.values) {
      final finder = find.byKey(ValueKey('motion-${value.name}'));
      await _scrollTo(tester, finder);
      final row = tester.widget<GroupedRow>(finder);
      expect(row.selected, value == PircMotionPreference.system);
    }
    await _scrollTo(tester, find.byKey(const ValueKey('motion-off')));
    await tester.tap(find.byKey(const ValueKey('motion-off')));
    await tester.pumpAndSettle();
    expect(container.read(motionPreferenceProvider), PircMotionPreference.off);
    expect(
      tester
          .widget<GroupedRow>(find.byKey(const ValueKey('motion-off')))
          .selected,
      isTrue,
    );
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(PrefKeys.motion), 'off');

    await _scrollToTop(tester);
    await _scrollTo(tester, find.byKey(const ValueKey('motion-system')));
    expect(
      tester
          .widget<GroupedRow>(find.byKey(const ValueKey('motion-system')))
          .selected,
      isFalse,
    );
    await _scrollTo(tester, find.byKey(const ValueKey('motion-reduced')));
    await tester.tap(find.byKey(const ValueKey('motion-reduced')));
    await tester.pumpAndSettle();
    expect(
      container.read(motionPreferenceProvider),
      PircMotionPreference.reduced,
    );
    expect(prefs.getString(PrefKeys.motion), 'reduced');
  });

  appTest(
    'general settings toggle each visible interaction preference and persist it',
    (tester) async {
      final container = await pumpApp(
        tester,
        gateway: FakeGateway(),
        location: '/settings/general',
      );
      final prefs = await SharedPreferences.getInstance();

      await _scrollTo(tester, find.byKey(const ValueKey('avatar-movement')));
      // Idle motion and haptics are on; avatar movement and
      // character-by-character replies are off.
      expect(
        tester.widget<PircSwitch>(_switchIn('avatar-movement')).value,
        isFalse,
      );
      await _toggle(tester, 'avatar-movement');
      expect(container.read(avatarMovementProvider), isTrue);
      expect(prefs.getBool(PrefKeys.avatarMovement), isTrue);
      await _toggle(tester, 'avatar-movement');
      expect(container.read(avatarMovementProvider), isFalse);
      expect(prefs.getBool(PrefKeys.avatarMovement), isFalse);

      await _toggle(tester, 'idle-motion');
      expect(container.read(idleMotionProvider), isFalse);
      expect(prefs.getBool(PrefKeys.idleMotion), isFalse);

      await _toggle(tester, 'character-reveal');
      expect(container.read(characterRevealProvider), isTrue);
      expect(prefs.getBool(PrefKeys.characterReveal), isTrue);

      await _toggle(tester, 'haptics');
      expect(container.read(hapticsProvider), isFalse);
      expect(prefs.getBool(PrefKeys.haptics), isFalse);
    },
  );

  appTest('General hides proactive expressions and keeps the saved choice', (
    tester,
  ) async {
    final container = await pumpApp(
      tester,
      gateway: FakeGateway(),
      location: '/settings/general',
      saved: Saved(
        prefs: {
          PrefKeys.gatewayUrl: 'https://gateway.test/',
          PrefKeys.proactiveExpressions: true,
        },
      ),
    );
    await _toggle(tester, 'haptics');
    await tester.fling(
      find.byType(ListView).first,
      const Offset(0, -1500),
      3000,
    );
    await tester.pumpAndSettle();
    expect(_switchIn('haptics'), findsOneWidget);
    expect(find.byKey(const Key('proactive-expressions')), findsNothing);
    expect(find.text('Pot expressions'), findsNothing);
    expect(find.text('Allow pots to express proactively'), findsNothing);
    expect(container.read(proactiveExpressionsProvider), isTrue);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool(PrefKeys.proactiveExpressions), isTrue);
  });

  appTest('visual motion and haptics are independent preferences', (
    tester,
  ) async {
    final container = await pumpApp(
      tester,
      gateway: FakeGateway(),
      location: '/settings/general',
    );
    await _scrollTo(tester, find.byKey(const ValueKey('motion-off')));
    await tester.tap(find.byKey(const ValueKey('motion-off')));
    await tester.pumpAndSettle();
    expect(container.read(motionPreferenceProvider), PircMotionPreference.off);
    expect(container.read(hapticsProvider), isTrue);
    expect(container.read(avatarMovementProvider), isFalse);
    expect(container.read(idleMotionProvider), isTrue);

    await _toggle(tester, 'haptics');
    expect(container.read(hapticsProvider), isFalse);
    expect(container.read(motionPreferenceProvider), PircMotionPreference.off);
  });

  appTest('general settings interaction copy is localized in Chinese', (
    tester,
  ) async {
    await pumpApp(
      tester,
      gateway: FakeGateway(),
      saved: Saved(
        prefs: {
          PrefKeys.gatewayUrl: 'https://gateway.test/',
          PrefKeys.language: 'zh-TW',
        },
      ),
      location: '/settings/general',
    );
    await _scrollTo(tester, find.text('動態效果'));
    expect(find.text('動態效果'), findsOneWidget);
    await _scrollTo(tester, find.byKey(const ValueKey('motion-reduced')));
    expect(find.text('減少'), findsOneWidget);
    expect(find.text('關閉'), findsOneWidget);
    for (final label in ['互動', '頭像移動', '自然待命動作', '逐字顯示回覆', '觸覺回饋']) {
      await _scrollTo(tester, find.text(label));
      expect(find.text(label), findsOneWidget, reason: label);
    }
  });

  appTest('new preference rows are one whole tap target and toggle once', (
    tester,
  ) async {
    final container = await pumpApp(
      tester,
      gateway: FakeGateway(),
      location: '/settings/general',
    );
    final row = find.byKey(const ValueKey('avatar-movement'));
    await _scrollTo(tester, row);
    final rect = tester.getRect(row);
    expect(rect.height, greaterThanOrEqualTo(44));
    expect(rect.width, greaterThan(300));
    expect(_switchIn('avatar-movement'), findsOneWidget);

    await tester.tap(find.text('Avatar movement'));
    await tester.pumpAndSettle();
    expect(container.read(avatarMovementProvider), isTrue);

    // The padding to the left of the text is part of the row target too.
    await tester.tapAt(Offset(rect.left + 4, rect.center.dy));
    await tester.pumpAndSettle();
    expect(container.read(avatarMovementProvider), isFalse);

    // Tapping the visual switch toggles through the row, exactly once.
    await tester.tapAt(tester.getCenter(_switchIn('avatar-movement')));
    await tester.pumpAndSettle();
    expect(container.read(avatarMovementProvider), isTrue);
    expect(
      tester.widget<PircSwitch>(_switchIn('avatar-movement')).value,
      isTrue,
    );
  });

  appTest('preference rows focus visibly and activate with Enter and Space', (
    tester,
  ) async {
    final container = await pumpApp(
      tester,
      gateway: FakeGateway(),
      location: '/settings/general',
    );
    await _scrollTo(tester, find.byKey(const ValueKey('avatar-movement')));
    final focus = Focus.of(tester.element(find.text('Avatar movement')));
    expect(focus.canRequestFocus, isTrue);
    final accent = PircTheme.colors(Brightness.light)['accent.default'];
    expect(_rowFocusColor(tester, 'avatar-movement'), Colors.transparent);

    focus.requestFocus();
    await tester.pumpAndSettle();
    expect(focus.hasFocus, isTrue);
    expect(_rowFocusColor(tester, 'avatar-movement'), accent);

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(container.read(avatarMovementProvider), isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(container.read(avatarMovementProvider), isFalse);

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    final nextFocus = Focus.of(
      tester.element(find.text('Natural idle motion')),
    );
    expect(nextFocus.hasFocus, isTrue);
    expect(_rowFocusColor(tester, 'idle-motion'), accent);
    expect(_rowFocusColor(tester, 'avatar-movement'), Colors.transparent);

    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(container.read(idleMotionProvider), isFalse);
  });

  appTest('a preference row is one labelled toggle semantics node', (
    tester,
  ) async {
    final container = await pumpApp(
      tester,
      gateway: FakeGateway(),
      location: '/settings/general',
    );
    final semantics = tester.ensureSemantics();
    try {
      await _scrollTo(tester, find.byKey(const ValueKey('avatar-movement')));
      final row = find.byKey(const ValueKey('avatar-movement'));
      Finder rowSemantics() =>
          find.descendant(of: row, matching: find.byType(Semantics)).first;
      final node = tester.getSemantics(rowSemantics());
      expect(node.label, 'Avatar movement');
      expect(node.hint, 'Fly the avatar when opening a conversation.');
      expect(
        node.getSemanticsData().flagsCollection.isToggled,
        ui.Tristate.isFalse,
      );
      expect(node.getSemanticsData().hasAction(ui.SemanticsAction.tap), isTrue);
      expect(find.bySemanticsLabel('Avatar movement'), findsOneWidget);

      final onTap = tester.widget<Semantics>(rowSemantics()).properties.onTap;
      expect(onTap, isNotNull);
      onTap!();
      await tester.pumpAndSettle();
      expect(container.read(avatarMovementProvider), isTrue);
      expect(
        tester
            .getSemantics(rowSemantics())
            .getSemanticsData()
            .flagsCollection
            .isToggled,
        ui.Tristate.isTrue,
      );
    } finally {
      semantics.dispose();
    }
  });

  appTest('a preference row switches once per switch tap', (tester) async {
    final container = await pumpApp(
      tester,
      gateway: FakeGateway(),
      location: '/settings/general',
    );
    await _scrollTo(tester, find.byKey(const ValueKey('character-reveal')));
    final switchFinder = _switchIn('character-reveal');
    expect(tester.widget<PircSwitch>(switchFinder).value, isFalse);

    await tester.tapAt(tester.getCenter(switchFinder));
    await tester.pumpAndSettle();
    expect(container.read(characterRevealProvider), isTrue);
    expect(tester.widget<PircSwitch>(switchFinder).value, isTrue);

    await tester.tapAt(tester.getCenter(switchFinder));
    await tester.pumpAndSettle();
    expect(container.read(characterRevealProvider), isFalse);
    expect(tester.widget<PircSwitch>(switchFinder).value, isFalse);
  });

  appTest('settings switches drop knob motion when motion is reduced or off', (
    tester,
  ) async {
    final container = await pumpApp(
      tester,
      gateway: FakeGateway(),
      saved: Saved(
        prefs: {
          PrefKeys.gatewayUrl: 'https://gateway.test/',
          PrefKeys.motion: 'full',
        },
      ),
      location: '/settings/general',
    );
    await _scrollTo(tester, find.byKey(const ValueKey('avatar-movement')));
    Finder knobAnimation() => find.descendant(
      of: _switchIn('avatar-movement'),
      matching: find.byType(AnimatedPositioned),
    );
    Duration knobDuration() =>
        tester.widget<AnimatedPositioned>(knobAnimation()).duration;

    expect(knobDuration(), PircMotion.enter);
    for (final preference in [
      PircMotionPreference.reduced,
      PircMotionPreference.off,
    ]) {
      container.read(motionPreferenceProvider.notifier).select(preference);
      await tester.pump();
      expect(knobDuration(), Duration.zero, reason: preference.name);
    }
    container
        .read(motionPreferenceProvider.notifier)
        .select(PircMotionPreference.full);
    await tester.pump();
    expect(knobDuration(), PircMotion.enter);

    double knobLeft() {
      final switchRect = tester.getRect(_switchIn('avatar-movement'));
      final knob = find.descendant(
        of: _switchIn('avatar-movement'),
        matching: find.byKey(const ValueKey('pirc-switch-knob')),
      );
      return tester.getTopLeft(knob).dx - switchRect.left;
    }

    expect(knobLeft(), 4);
    await tester.tapAt(tester.getCenter(_switchIn('avatar-movement')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 75));
    expect(knobLeft(), greaterThan(4));
    expect(knobLeft(), lessThan(24));
    container
        .read(motionPreferenceProvider.notifier)
        .select(PircMotionPreference.off);
    await tester.pump();
    expect(knobLeft(), 24);
  });

  for (final (language, title, detail) in [
    (
      'en',
      'Show replies character by character',
      'Shows received text a few characters at a time.',
    ),
    ('zh-TW', '逐字顯示回覆', '已收到的文字會逐字出現。'),
  ]) {
    appTest('preference row text wraps at 375 and 200% ($language)', (
      tester,
    ) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final container = await pumpApp(
        tester,
        gateway: FakeGateway(),
        width: 375,
        saved: Saved(
          prefs: {
            PrefKeys.gatewayUrl: 'https://gateway.test/',
            PrefKeys.language: language,
          },
        ),
        location: '/settings/general',
      );
      final row = find.byKey(const ValueKey('character-reveal'));
      await _scrollTo(tester, row);
      expect(tester.takeException(), isNull);

      final titleFinder = find.descendant(of: row, matching: find.text(title));
      final detailFinder = find.descendant(
        of: row,
        matching: find.text(detail),
      );
      expect(tester.widget<Text>(titleFinder).maxLines, isNull);
      expect(tester.widget<Text>(detailFinder).maxLines, isNull);

      final rowRect = tester.getRect(row);
      final switchRect = tester.getRect(_switchIn('character-reveal'));
      final detailRect = tester.getRect(detailFinder);
      expect(rowRect.height, greaterThan(56));
      expect(detailRect.height, greaterThan(45));
      expect(detailRect.left, greaterThanOrEqualTo(rowRect.left + 16 - 0.1));
      expect(detailRect.right, lessThanOrEqualTo(switchRect.left - 12 + 0.1));
      expect(detailRect.bottom, lessThanOrEqualTo(rowRect.bottom - 8 + 0.1));

      await tester.tap(find.text(title));
      await tester.pumpAndSettle();
      expect(container.read(characterRevealProvider), isTrue);
      expect(tester.takeException(), isNull);
    });
  }
}
