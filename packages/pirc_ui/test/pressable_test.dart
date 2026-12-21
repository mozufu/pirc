import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_ui/pirc_ui.dart';

Widget _app({
  required Widget child,
  PircMotionPreference preference = PircMotionPreference.system,
  bool systemReduced = false,
}) => MaterialApp(
  theme: PircTheme.of(Brightness.light),
  home: Builder(
    builder: (context) => MediaQuery(
      data: MediaQuery.of(context).copyWith(disableAnimations: systemReduced),
      child: PircMotionScope(
        preference: preference,
        child: Scaffold(body: Center(child: child)),
      ),
    ),
  ),
);

Material _surface(WidgetTester tester, Key key) => tester.widget<Material>(
  find.descendant(of: find.byKey(key), matching: find.byType(Material)).first,
);

BoxDecoration _ring(WidgetTester tester, Key key) =>
    tester
            .widget<DecoratedBox>(
              find
                  .descendant(
                    of: find.byKey(key),
                    matching: find.byWidgetPredicate(
                      (w) =>
                          w is DecoratedBox &&
                          w.position == DecorationPosition.foreground,
                    ),
                  )
                  .first,
            )
            .decoration
        as BoxDecoration;

void main() {
  testWidgets('hover uses fill.hover and leaving returns the base fill', (
    tester,
  ) async {
    final colors = PircTheme.colors(Brightness.light);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    await tester.pumpWidget(
      _app(
        child: PircPressable(
          key: const ValueKey('p'),
          onTap: () {},
          baseColor: Colors.red,
          child: const SizedBox(width: 48, height: 48),
        ),
      ),
    );
    expect(_surface(tester, const ValueKey('p')).color, Colors.red);
    await mouse.moveTo(tester.getCenter(find.byKey(const ValueKey('p'))));
    await tester.pump();
    expect(_surface(tester, const ValueKey('p')).color, colors['fill.hover']);
    await mouse.moveTo(const Offset(2, 2));
    await tester.pump();
    expect(_surface(tester, const ValueKey('p')).color, Colors.red);
    await mouse.removePointer();
  });

  testWidgets('press-and-hold fills hoverStrong and a cancelled press '
      'restores it', (tester) async {
    final colors = PircTheme.colors(Brightness.light);
    var taps = 0;
    await tester.pumpWidget(
      _app(
        child: PircPressable(
          key: const ValueKey('p'),
          onTap: () => taps++,
          shrinkOnPress: false,
          child: const SizedBox(width: 120, height: 44),
        ),
      ),
    );
    final center = tester.getCenter(find.byKey(const ValueKey('p')));
    final gesture = await tester.startGesture(center);
    await tester.pump();
    expect(
      _surface(tester, const ValueKey('p')).color,
      colors['fill.hoverStrong'],
    );
    expect(tester.widget<AnimatedScale>(find.byType(AnimatedScale)).scale, 1.0);
    await gesture.moveBy(const Offset(200, 0));
    await tester.pump();
    expect(_surface(tester, const ValueKey('p')).color, Colors.transparent);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(taps, 0);
  });

  testWidgets('small buttons shrink to 94 % on press over 150 ms; reduced '
      'motion keeps the scale', (tester) async {
    var taps = 0;
    await tester.pumpWidget(
      _app(
        child: PircPressable(
          key: const ValueKey('small'),
          onTap: () => taps++,
          child: const SizedBox(width: 44, height: 44),
        ),
      ),
    );
    final center = tester.getCenter(find.byKey(const ValueKey('small')));
    final gesture = await tester.startGesture(center);
    await tester.pump();
    var scale = tester.widget<AnimatedScale>(find.byType(AnimatedScale)).scale;
    expect(scale, PircMotion.pressScale);
    expect(scale, inInclusiveRange(0.94, 0.96));
    await tester.pump(PircMotion.pressDuration ~/ 2);
    final halfScale = tester
        .widget<ScaleTransition>(
          find.descendant(
            of: find.byType(AnimatedScale),
            matching: find.byType(ScaleTransition),
          ),
        )
        .scale
        .value;
    expect(halfScale, inExclusiveRange(PircMotion.pressScale, 1.0));
    await tester.pump(PircMotion.pressDuration ~/ 2);
    expect(
      tester
          .widget<ScaleTransition>(
            find.descendant(
              of: find.byType(AnimatedScale),
              matching: find.byType(ScaleTransition),
            ),
          )
          .scale
          .value,
      closeTo(PircMotion.pressScale, 0.01),
    );
    await gesture.up();
    await tester.pumpAndSettle();
    expect(taps, 1);

    // Reduced motion still shows the fill but never scales the control.
    await tester.pumpWidget(
      _app(
        preference: PircMotionPreference.reduced,
        child: PircPressable(
          key: const ValueKey('small'),
          onTap: () {},
          child: const SizedBox(width: 44, height: 44),
        ),
      ),
    );
    final center2 = tester.getCenter(find.byKey(const ValueKey('small')));
    final gesture2 = await tester.startGesture(center2);
    await tester.pump();
    expect(tester.widget<AnimatedScale>(find.byType(AnimatedScale)).scale, 1);
    expect(
      _surface(tester, const ValueKey('small')).color,
      PircTheme.colors(Brightness.light)['fill.hoverStrong'],
    );
    await gesture2.up();
  });

  testWidgets('keyboard focus shows an inner accent ring and Enter/Space '
      'activate once', (tester) async {
    final colors = PircTheme.colors(Brightness.light);
    var taps = 0;
    await tester.pumpWidget(
      _app(
        child: PircPressable(
          key: const ValueKey('k'),
          onTap: () => taps++,
          child: const SizedBox(width: 44, height: 44),
        ),
      ),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    final ring = _ring(tester, const ValueKey('k')).border! as Border;
    expect(ring.top.color, colors['accent.default']);
    expect(ring.top.width, PircSize.strokeFocus);
    expect(_surface(tester, const ValueKey('k')).color, colors['fill.hover']);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(taps, 1);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    expect(taps, 2);
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    expect(_ring(tester, const ValueKey('k')).border, isNull);
    expect(_surface(tester, const ValueKey('k')).color, Colors.transparent);
  });

  testWidgets('disabled skips focus, hover, press and semantics tap', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      _app(
        child: PircPressable(
          key: const ValueKey('d'),
          semanticLabel: 'Disabled action',
          onTap: null,
          child: const SizedBox(width: 44, height: 44),
        ),
      ),
    );
    expect(_surface(tester, const ValueKey('d')).color, Colors.transparent);
    await tester.tap(find.byKey(const ValueKey('d')));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(
      FocusManager.instance.primaryFocus?.context
          ?.findAncestorWidgetOfExactType<PircPressable>(),
      isNull,
    );
    expect(
      tester.getSemantics(find.bySemanticsLabel('Disabled action')),
      matchesSemantics(
        label: 'Disabled action',
        isButton: true,
        hasEnabledState: true,
        isEnabled: false,
      ),
    );
    semantics.dispose();
  });

  testWidgets('reports its name, selected and checked states', (tester) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      _app(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            PircPressable(
              key: const ValueKey('sel'),
              onTap: () {},
              selected: true,
              inMutuallyExclusiveGroup: true,
              semanticLabel: 'Colour 2',
              excludeSemantics: true,
              shape: PircPressableShape.circle,
              child: const SizedBox(width: 44, height: 44),
            ),
            PircPressable(
              key: const ValueKey('chk'),
              onTap: () {},
              button: false,
              checked: true,
              semanticLabel: 'Hand over this item',
              excludeSemantics: true,
              shape: PircPressableShape.circle,
              child: const SizedBox(width: 26, height: 26),
            ),
          ],
        ),
      ),
    );
    expect(
      tester.getSemantics(find.byKey(const ValueKey('sel'))),
      matchesSemantics(
        label: 'Colour 2',
        isButton: true,
        hasSelectedState: true,
        isSelected: true,
        hasEnabledState: true,
        isEnabled: true,
        hasTapAction: true,
        isInMutuallyExclusiveGroup: true,
      ),
    );
    expect(
      tester.getSemantics(find.byKey(const ValueKey('chk'))),
      matchesSemantics(
        label: 'Hand over this item',
        hasCheckedState: true,
        isChecked: true,
        hasEnabledState: true,
        isEnabled: true,
        hasTapAction: true,
      ),
    );
    semantics.dispose();
  });

  testWidgets('handover controls share the press layer and trigger once', (
    tester,
  ) async {
    final colors = PircTheme.colors(Brightness.light);
    var targetTaps = 0;
    var checked = false;
    var accessTaps = 0;
    await tester.pumpWidget(
      _app(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            HandoverTarget(label: 'Tester', onTap: () => targetTaps++),
            RoundCheck(
              key: const ValueKey('round'),
              value: checked,
              semanticLabel: 'Hand over this item',
              onChanged: (v) => checked = v,
            ),
            ModelAccess(label: 'Direct', onTap: () => accessTaps++),
          ],
        ),
      ),
    );
    expect(
      tester.getSize(find.byKey(const ValueKey('round'))),
      const Size(44, 44),
    );
    await tester.tap(find.text('Tester'));
    await tester.tap(find.byKey(const ValueKey('round')));
    await tester.tap(find.text('Direct'));
    await tester.pump();
    expect((targetTaps, checked, accessTaps), (1, true, 1));
    // The pill fills stay the shared hover fill.
    expect(_surface(tester, const ValueKey('round')).color, Colors.transparent);
    expect(colors['fill.hover'], isNot(colors['fill.hoverStrong']));
  });

  testWidgets('ModelAccess shrinks on press and keeps its label semantics', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        child: ModelAccess(
          key: const ValueKey('access'),
          label: 'Ask you',
          onTap: () {},
        ),
      ),
    );
    final center = tester.getCenter(find.text('Ask you'));
    final gesture = await tester.startGesture(center);
    await tester.pump();
    expect(
      tester
          .widget<AnimatedScale>(
            find.descendant(
              of: find.byKey(const ValueKey('access')),
              matching: find.byType(AnimatedScale),
            ),
          )
          .scale,
      PircMotion.pressScale,
    );
    await gesture.up();
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Ask you'), findsOneWidget);
    expect(find.byIcon(LucideIcons.chevronDown), findsWidgets);
  });
}
