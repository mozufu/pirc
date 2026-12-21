@Tags(['golden'])
library;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/fonts.dart';

void main() {
  setUpAll(loadGoldenFonts);

  for (final brightness in Brightness.values) {
    testWidgets('pressable states ${brightness.name}', (tester) async {
      tester.view.devicePixelRatio = 2;
      tester.view.physicalSize = const Size(375 * 2, 240 * 2);
      addTearDown(tester.view.reset);
      final colors = PircTheme.colors(brightness);
      final focus = FocusNode(debugLabel: 'golden focus');
      addTearDown(focus.dispose);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: Offset.zero);
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: PircTheme.of(brightness),
          home: Scaffold(
            backgroundColor: colors['surface.grouped'],
            body: Center(
              child: SizedBox(
                width: 320,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 12,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      spacing: 8,
                      children: [
                        for (var i = 0; i < 5; i++)
                          PircPressable(
                            key: ValueKey('swatch-$i'),
                            focusNode: i == 2 ? focus : null,
                            onTap: () {},
                            shape: PircPressableShape.circle,
                            selected: i == 1,
                            selectedBackground: colors['surface.subtle'],
                            inMutuallyExclusiveGroup: true,
                            semanticLabel: 'Colour ${i + 1}',
                            excludeSemantics: true,
                            constraints: const BoxConstraints.tightFor(
                              width: 44,
                              height: 44,
                            ),
                            child: Center(
                              child: Container(
                                width: 32,
                                height: 32,
                                decoration: BoxDecoration(
                                  color: PircPot.paletteDefault[i % 5],
                                  shape: BoxShape.circle,
                                  boxShadow: i == 1
                                      ? [
                                          BoxShadow(
                                            color: colors['text.primary']!,
                                            spreadRadius: 4,
                                          ),
                                          BoxShadow(
                                            color: colors['surface.grouped']!,
                                            spreadRadius: 2,
                                          ),
                                        ]
                                      : null,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      spacing: 12,
                      children: [
                        PircPressable(
                          key: const ValueKey('row'),
                          onTap: () {},
                          shrinkOnPress: false,
                          semanticLabel: 'Row',
                          excludeSemantics: true,
                          child: Container(
                            width: 140,
                            height: 44,
                            alignment: Alignment.center,
                            child: Text(
                              'Press and hold',
                              style: TextStyle(color: colors['text.primary']!),
                            ),
                          ),
                        ),
                        PircPressable(
                          key: const ValueKey('pill'),
                          onTap: () {},
                          shape: PircPressableShape.pill,
                          baseColor: colors['fill.hover'],
                          semanticLabel: 'Direct',
                          excludeSemantics: true,
                          child: Container(
                            height: 32,
                            alignment: Alignment.center,
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            child: Text(
                              'Direct',
                              style: TextStyle(
                                color: colors['text.primary']!,
                                fontSize: 13,
                              ),
                            ),
                          ),
                        ),
                        PircPressable(
                          onTap: null,
                          semanticLabel: 'Disabled',
                          excludeSemantics: true,
                          shape: PircPressableShape.pill,
                          child: Container(
                            height: 32,
                            alignment: Alignment.center,
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            child: Text(
                              'Disabled',
                              style: TextStyle(
                                color: colors['text.faint'],
                                fontSize: 13,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      // Hover the first swatch, focus the second and hold the row pressed.
      await mouse.moveTo(
        tester.getCenter(find.byKey(const ValueKey('swatch-0'))),
      );
      await tester.pump();
      focus.requestFocus();
      await tester.pump();
      final rowCenter = tester.getCenter(find.byKey(const ValueKey('row')));
      final gesture = await tester.startGesture(rowCenter);
      await tester.pump();
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/pirc_pressable_${brightness.name}.png'),
      );
      await gesture.cancel();
      await tester.pumpAndSettle();
    }, tags: const ['golden']);
  }
}
