import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/hold_chooser_gallery.dart';

const _button = ValueKey('hold-chooser-button');
const _overlay = ValueKey('send-choice-overlay');
const _track = ValueKey('hold-chooser-track');
const _cancel = ValueKey('hold-chooser-cancel');

Widget _app(
  Widget child, {
  Brightness brightness = Brightness.light,
  double textScale = 1,
  PircMotionPreference motion = PircMotionPreference.off,
}) => PircMotionScope(
  preference: motion,
  child: MaterialApp(
    theme: PircTheme.of(brightness),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(
        context,
      ).copyWith(textScaler: TextScaler.linear(textScale)),
      child: child!,
    ),
    home: Scaffold(body: child),
  ),
);

Future<TestGesture> _hold(WidgetTester tester) async {
  final gesture = await tester.startGesture(
    tester.getCenter(find.byKey(_button)),
  );
  await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
  await tester.pump();
  return gesture;
}

void main() {
  testWidgets('dragging up picks by height: nearest, upper, or nothing', (
    tester,
  ) async {
    final chosen = <String>[];
    await tester.pumpWidget(
      _app(holdChooserGallerySample(onSelected: chosen.add)),
    );
    final button = tester.getCenter(find.byKey(_button));
    Future<void> drag(Offset by) async {
      final gesture = await _hold(tester);
      await gesture.moveTo(button + by);
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
      expect(find.byKey(_overlay), findsNothing);
    }

    await drag(const Offset(0, -56));
    // A slanted drag still picks by height.
    await drag(const Offset(-80, -112));
    expect(chosen, ['steer', 'queue']);
    // On the button, far above the stops, and far to the side.
    await drag(Offset.zero);
    await drag(const Offset(0, -260));
    await drag(const Offset(-200, -56));
    expect(chosen, ['steer', 'queue']);
  });

  testWidgets('the track stands above the button without any shadow', (
    tester,
  ) async {
    await tester.pumpWidget(_app(holdChooserGallerySample()));
    final gesture = await _hold(tester);
    final button = tester.getRect(find.byKey(_button));
    final track = tester.getRect(find.byKey(_track));
    expect(track.center.dx, moreOrLessEquals(button.center.dx, epsilon: 0.5));
    expect(track.bottom, lessThanOrEqualTo(button.top));
    for (final label in ['Steer', 'Queue']) {
      expect(tester.getRect(find.text(label)).right, lessThan(track.left + 1));
    }
    expect(
      tester.getCenter(find.text('Queue')).dy,
      lessThan(tester.getCenter(find.text('Steer')).dy),
    );
    for (final box in tester.widgetList<DecoratedBox>(
      find.descendant(
        of: find.byKey(_overlay),
        matching: find.byType(DecoratedBox),
      ),
    )) {
      expect((box.decoration as BoxDecoration).boxShadow, isNull);
    }
    for (final material in tester.widgetList<Material>(
      find.descendant(
        of: find.byKey(_overlay),
        matching: find.byType(Material),
      ),
    )) {
      expect(material.elevation, 0);
    }
    await gesture.up();
  });

  testWidgets('stays on screen at text scale 2 in a short window', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 220);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_app(holdChooserGallerySample(), textScale: 2));
    final gesture = await _hold(tester);
    expect(tester.takeException(), isNull);
    const screen = Rect.fromLTWH(0, 0, 320, 220);
    for (final finder in [
      find.byKey(_track),
      find.text('Steer'),
      find.text('Queue'),
    ]) {
      final rect = tester.getRect(finder);
      expect(screen.contains(rect.topLeft), isTrue, reason: '$rect');
      expect(screen.contains(rect.bottomRight), isTrue, reason: '$rect');
    }
    await gesture.up();
  });

  testWidgets('opened to stay: keys choose, Escape and outside cancel', (
    tester,
  ) async {
    final chosen = <String>[];
    final open = <bool>[];
    final chooser = GlobalKey<PircHoldChooserState<String>>();
    await tester.pumpWidget(
      _app(
        holdChooserGallerySample(
          chooser: chooser,
          onSelected: chosen.add,
          onOpenChanged: open.add,
        ),
      ),
    );
    Future<void> show() async {
      chooser.currentState!.openToStay();
      await tester.pumpAndSettle();
      expect(find.byKey(_overlay), findsOneWidget);
    }

    await show();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(chosen, ['queue']);
    await show();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(chosen, ['queue', 'steer']);
    await show();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await show();
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    await show();
    await tester.tap(find.byKey(_cancel));
    await tester.pumpAndSettle();
    expect(find.byKey(_overlay), findsNothing);
    expect(chosen, ['queue', 'steer']);
    expect(open, [
      for (var i = 0; i < 5; i++) ...[true, false],
    ]);
  });

  testWidgets('a secondary click opens it; disabling closes it', (
    tester,
  ) async {
    await tester.pumpWidget(_app(holdChooserGallerySample()));
    await tester.tap(find.byKey(_button), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    expect(find.byKey(_overlay), findsOneWidget);
    await tester.pumpWidget(_app(holdChooserGallerySample(enabled: false)));
    await tester.pumpAndSettle();
    expect(find.byKey(_overlay), findsNothing);
    await tester.tap(find.byKey(_button), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    expect(find.byKey(_overlay), findsNothing);
  });

  testWidgets('full motion grows the chooser, off shows it at once', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(holdChooserGallerySample(), motion: PircMotionPreference.full),
    );
    var gesture = await _hold(tester);
    expect(
      find.ancestor(
        of: find.byKey(_track),
        matching: find.byType(ScaleTransition),
      ),
      findsOneWidget,
    );
    await gesture.up();
    await tester.pumpAndSettle();
    await tester.pumpWidget(
      _app(holdChooserGallerySample(), motion: PircMotionPreference.reduced),
    );
    await tester.pumpAndSettle();
    gesture = await _hold(tester);
    expect(
      find.ancestor(
        of: find.byKey(_track),
        matching: find.byType(ScaleTransition),
      ),
      findsNothing,
    );
    await gesture.up();
  });
}
