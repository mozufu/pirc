import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pirc_app/l10n/app_localizations.dart';
import 'package:pirc_app/src/chat/pot_form.dart';
import 'package:pirc_ui/pirc_ui.dart';

Widget _app(
  Widget child, {
  PircMotionPreference preference = PircMotionPreference.system,
}) => MaterialApp(
  theme: PircTheme.of(Brightness.light),
  home: PircMotionScope(
    preference: preference,
    child: Scaffold(body: Center(child: child)),
  ),
);

Material _surface(WidgetTester tester, Key key) => tester.widget<Material>(
  find.descendant(of: find.byKey(key), matching: find.byType(Material)).first,
);

void main() {
  testWidgets('the swatch is 32 inside a 44 hit area with the selected ring', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        AvatarSwatch(
          key: const ValueKey('swatch'),
          color: const Color(0xFFA8C9B4),
          selected: true,
          label: 'Colour 2',
          onTap: () {},
          showCheck: true,
        ),
      ),
    );
    expect(
      tester.getSize(find.byKey(const ValueKey('swatch'))),
      const Size(44, 44),
    );
    final graphic = find.descendant(
      of: find.byKey(const ValueKey('swatch')),
      matching: find.byType(Container),
    );
    expect(tester.getSize(graphic.first), const Size(32, 32));
    final decoration =
        tester.widget<Container>(graphic.first).decoration! as BoxDecoration;
    expect(decoration.shape, BoxShape.circle);
    expect(decoration.boxShadow, hasLength(2));
    expect(decoration.boxShadow!.first.spreadRadius, 4);
  });

  testWidgets('tap selects once; hover, press, cancel and keyboard match the '
      'shared press layer', (tester) async {
    final colors = PircTheme.colors(Brightness.light);
    var taps = 0;
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    await tester.pumpWidget(
      _app(
        AvatarSwatch(
          key: const ValueKey('swatch'),
          color: const Color(0xFFA8C9B4),
          selected: false,
          label: 'Colour 2',
          onTap: () => taps++,
          showCheck: true,
        ),
      ),
    );
    await mouse.moveTo(tester.getCenter(find.byKey(const ValueKey('swatch'))));
    await tester.pump();
    expect(
      _surface(tester, const ValueKey('swatch')).color,
      colors['fill.hover'],
    );
    await mouse.moveTo(const Offset(2, 2));
    await tester.pump();
    expect(
      _surface(tester, const ValueKey('swatch')).color,
      Colors.transparent,
    );
    await tester.tap(find.byKey(const ValueKey('swatch')));
    expect(taps, 1);

    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(const ValueKey('swatch'))),
    );
    await tester.pump();
    expect(
      _surface(tester, const ValueKey('swatch')).color,
      colors['fill.hoverStrong'],
    );
    expect(
      tester
          .widget<AnimatedScale>(
            find.descendant(
              of: find.byKey(const ValueKey('swatch')),
              matching: find.byType(AnimatedScale),
            ),
          )
          .scale,
      PircMotion.pressScale,
    );
    await gesture.moveBy(const Offset(120, 0));
    await tester.pump();
    expect(
      _surface(tester, const ValueKey('swatch')).color,
      Colors.transparent,
    );
    await gesture.up();
    await tester.pumpAndSettle();
    expect(taps, 1);

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    final ring =
        (tester
                        .widget<DecoratedBox>(
                          find
                              .descendant(
                                of: find.byKey(const ValueKey('swatch')),
                                matching: find.byWidgetPredicate(
                                  (w) =>
                                      w is DecoratedBox &&
                                      w.position ==
                                          DecorationPosition.foreground,
                                ),
                              )
                              .first,
                        )
                        .decoration
                    as BoxDecoration)
                .border!
            as Border;
    expect(ring.top.color, colors['accent.default']);
    expect(ring.top.width, PircSize.strokeFocus);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(taps, 2);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    expect(taps, 3);
  });

  testWidgets('disabled swatch ignores taps and focus; selected is reported', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      _app(
        const AvatarSwatch(
          key: ValueKey('swatch'),
          color: Color(0xFFA8C9B4),
          selected: true,
          label: 'Colour 2',
          onTap: null,
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('swatch')));
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(
      FocusManager.instance.primaryFocus?.context
          ?.findAncestorWidgetOfExactType<PircPressable>(),
      isNull,
    );
    expect(
      tester.getSemantics(find.byKey(const ValueKey('swatch'))),
      matchesSemantics(
        label: 'Colour 2',
        isButton: true,
        hasSelectedState: true,
        isSelected: true,
        hasEnabledState: true,
        isEnabled: false,
        isInMutuallyExclusiveGroup: true,
      ),
    );
    semantics.dispose();
  });

  testWidgets('the regular avatar picker keeps at least 44 px targets at '
      '375 and 320 wide', (tester) async {
    for (final width in [375.0, 320.0]) {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 600);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: PircTheme.of(Brightness.light),
            locale: const Locale('en'),
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            home: Scaffold(
              body: SizedBox(
                width: width,
                child: AvatarPicker(
                  name: 'Ice',
                  color: (given: 2, own: null),
                  image: null,
                  bytes: null,
                  note: 'Note',
                  onColor: (_) {},
                  onPicture: (_, _) {},
                ),
              ),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      for (var color = 1; color <= 5; color++) {
        expect(
          tester.getSize(find.byKey(ValueKey('swatch-$color'))),
          const Size(44, 44),
        );
      }
      expect(
        tester.getSize(find.byKey(const ValueKey('swatch-upload'))),
        const Size(44, 44),
      );
    }
  });
}
