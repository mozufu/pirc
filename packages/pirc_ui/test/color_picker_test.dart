import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_ui/pirc_ui.dart';

final _labels = PircColorPickerLabels(
  title: 'Custom color',
  area: 'Saturation and brightness',
  areaValue: (s, b) => 'Saturation $s%, brightness $b%',
  hue: 'Hue',
  code: 'Color code',
  codeError: 'Not a code',
  cancel: 'Cancel',
  done: 'Done',
);

/// What the picker returned, once it did.
class _Result {
  bool closed = false;
  Color? color;
}

Future<_Result> _open(
  WidgetTester tester, {
  Color initial = const Color(0xFF5D7FDB),
  double width = 375,
  double height = 812,
}) async {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = Size(width, height);
  addTearDown(tester.view.reset);
  final result = _Result();
  await tester.pumpWidget(
    MaterialApp(
      theme: PircTheme.of(Brightness.light),
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              result
                ..color = await showPircColorPicker(
                  context,
                  initial: initial,
                  labels: _labels,
                  preview: (_, color) => ColoredBox(
                    key: const ValueKey('preview'),
                    color: color,
                    child: const SizedBox.square(dimension: 40),
                  ),
                )
                ..closed = true;
            },
            child: const Text('open'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  return result;
}

Finder _key(String key) => find.byKey(ValueKey(key));

String _code(WidgetTester tester) =>
    tester.widget<TextField>(_key('color-code')).controller!.text;

Color _preview(WidgetTester tester) =>
    tester.widget<ColoredBox>(_key('preview')).color;

Future<void> _done(WidgetTester tester) async {
  await tester.ensureVisible(_key('color-done'));
  await tester.tap(_key('color-done'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('Done without a change returns the very same colour', (
    tester,
  ) async {
    final result = await _open(tester);
    expect(_code(tester), '#5D7FDB');
    await _done(tester);
    expect(result.color, const Color(0xFF5D7FDB));
  });

  testWidgets('the field sets saturation and brightness under the finger', (
    tester,
  ) async {
    final result = await _open(tester, initial: const Color(0xFF0000FF));
    final area = tester.getRect(_key('color-area'));
    // Top left is white, bottom is black, top right the full hue.
    await tester.tapAt(area.topLeft + const Offset(0.5, 0.5));
    await tester.pumpAndSettle();
    expect(_preview(tester).computeLuminance(), greaterThan(0.97));
    final drag = await tester.startGesture(area.center);
    await drag.moveTo(area.bottomRight + const Offset(40, 40));
    await tester.pump();
    expect(_code(tester), '#000000');
    await drag.moveTo(area.topRight + const Offset(40, -40));
    await drag.up();
    await tester.pumpAndSettle();
    expect(_code(tester), '#0000FF', reason: 'black has not lost the hue');
    expect(find.text('Custom color'), findsOneWidget, reason: 'not dragged');
    await _done(tester);
    expect(result.color, const Color(0xFF0000FF));
  });

  testWidgets('the bar sets the hue', (tester) async {
    await _open(tester, initial: const Color(0xFFFF0000));
    tester.widget<Slider>(_key('color-hue')).onChanged!(120);
    await tester.pumpAndSettle();
    expect(_code(tester), '#00FF00');
  });

  testWidgets('a code is typed or pasted; a wrong one cannot be taken', (
    tester,
  ) async {
    final result = await _open(tester);
    await tester.enterText(_key('color-code'), '#12AB');
    await tester.pumpAndSettle();
    expect(find.text('Not a code'), findsOneWidget);
    expect(tester.widget<FilledButton>(_key('color-done')).onPressed, isNull);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(result.closed, isFalse);

    await tester.enterText(_key('color-code'), ' 12ab9f ');
    await tester.pumpAndSettle();
    expect(find.text('Not a code'), findsNothing);
    expect(_preview(tester), const Color(0xFF12AB9F));
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(result.color, const Color(0xFF12AB9F), reason: 'exactly as typed');
  });

  testWidgets('every code comes back exactly', (tester) async {
    for (final code in ['#010203', '#7F8081', '#FEFDFC', '#808080']) {
      final result = await _open(tester);
      await tester.enterText(_key('color-code'), code);
      await _done(tester);
      expect(pircColorCode(result.color!), code);
    }
  });

  testWidgets('Cancel and Back return nothing', (tester) async {
    var result = await _open(tester);
    await tester.ensureVisible(_key('color-cancel'));
    await tester.tap(_key('color-cancel'));
    await tester.pumpAndSettle();
    expect((result.closed, result.color), (true, null));
    result = await _open(tester);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect((result.closed, result.color), (true, null));
  });

  testWidgets('the arrow keys move the mark in the field', (tester) async {
    await _open(tester, initial: const Color(0xFF800000));
    final node = Focus.of(
      tester.element(
        find.descendant(
          of: _key('color-area'),
          matching: find.byType(CustomPaint),
        ),
      ),
    )..requestFocus();
    await tester.pump();
    expect(node.hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(_preview(tester).r * 255, closeTo(133, 1));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(_preview(tester).g, greaterThan(0));
  });

  testWidgets('a screen reader hears and moves the field', (tester) async {
    final semantics = tester.ensureSemantics();
    await _open(tester, initial: const Color(0xFF800000));
    final area = tester.getSemantics(
      find.bySemanticsLabel('Saturation and brightness'),
    );
    expect(area.value, 'Saturation 100%, brightness 50%');
    expect(find.bySemanticsLabel('Hue'), findsOneWidget);
    tester.semantics.increase(
      find.semantics.byLabel('Saturation and brightness'),
    );
    await tester.pump();
    expect(_code(tester), '#9A0000');
    semantics.dispose();
  });

  testWidgets('it fits a small phone with large text', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await _open(tester, width: 320, height: 480);
    expect(tester.takeException(), isNull);
    await _done(tester);
    expect(_key('color-area'), findsNothing);
  });
}
