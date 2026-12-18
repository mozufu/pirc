import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_ui/pirc_ui.dart';

Future<Color> _pixel(
  WidgetTester tester,
  GlobalKey boundaryKey,
  int x,
  int y,
) async {
  final boundary =
      boundaryKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final image = await tester.runAsync(() => boundary.toImage(pixelRatio: 1));
  expect(image, isNotNull);
  final data = await tester.runAsync(
    () => image!.toByteData(format: ui.ImageByteFormat.rawRgba),
  );
  expect(data, isNotNull);
  final at = (y * image!.width + x) * 4;
  final color = Color.fromARGB(
    data!.getUint8(at + 3),
    data.getUint8(at),
    data.getUint8(at + 1),
    data.getUint8(at + 2),
  );
  image.dispose();
  return color;
}

void main() {
  testWidgets('PircBrandMark draws the light and dark app icon mark', (
    tester,
  ) async {
    for (final brightness in Brightness.values) {
      final key = GlobalKey();
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          home: Center(
            child: RepaintBoundary(
              key: key,
              child: PircBrandMark(size: 160, brightness: brightness),
            ),
          ),
        ),
      );
      await tester.pump();
      final dark = brightness == Brightness.dark;
      final background = dark
          ? PircBrandMarkPainter.darkBackground
          : PircBrandMarkPainter.lightBackground;
      final stroke = dark
          ? PircBrandMarkPainter.darkStroke
          : PircBrandMarkPainter.lightStroke;
      final dot = dark
          ? PircBrandMarkPainter.darkDot
          : PircBrandMarkPainter.lightDot;
      expect(await _pixel(tester, key, 5, 80), background);
      expect(await _pixel(tester, key, 50, 44), stroke);
      expect(await _pixel(tester, key, 35, 119), dot);
      expect(tester.binding.transientCallbackCount, 0);
    }
  });

  testWidgets('PircBrandMark follows theme brightness and hides decoration '
      'from semantics unless labelled', (tester) async {
    final handle = tester.ensureSemantics();
    try {
      await tester.pumpWidget(
        MaterialApp(
          theme: PircTheme.of(Brightness.dark),
          home: const Center(child: PircBrandMark(key: Key('mark'))),
        ),
      );
      expect(tester.getSize(find.byKey(const Key('mark'))), const Size(88, 88));
      final custom = tester.widget<CustomPaint>(
        find.descendant(
          of: find.byKey(const Key('mark')),
          matching: find.byType(CustomPaint),
        ),
      );
      expect(
        (custom.painter! as PircBrandMarkPainter).brightness,
        Brightness.dark,
      );
      expect(find.bySemanticsLabel(RegExp('pirc')), findsNothing);

      await tester.pumpWidget(
        MaterialApp(
          home: const Center(
            child: PircBrandMark(semanticLabel: 'pirc app mark'),
          ),
        ),
      );
      expect(find.bySemanticsLabel('pirc app mark'), findsOneWidget);
    } finally {
      handle.dispose();
    }
  });

  test('PircBrandMarkPainter repaints only when brightness changes', () {
    const light = PircBrandMarkPainter(Brightness.light);
    const dark = PircBrandMarkPainter(Brightness.dark);
    expect(
      light.shouldRepaint(const PircBrandMarkPainter(Brightness.light)),
      false,
    );
    expect(light.shouldRepaint(dark), true);
    expect(
      light.shouldRepaint(const PircBrandMarkPainter(Brightness.dark)),
      true,
    );
  });
}
