import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_ui/pirc_ui.dart';

Future<void> _pumpHost(
  WidgetTester tester, {
  required PircToastController controller,
  double width = 375,
  double height = 812,
  double paddingBottom = 0,
  double keyboard = 0,
  Brightness brightness = Brightness.light,
  PircMotionPreference preference = PircMotionPreference.full,
  bool systemReduced = false,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, height);
  tester.view.padding = FakeViewPadding(bottom: paddingBottom);
  tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
  addTearDown(tester.view.reset);
  if (systemReduced) {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
  }
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: PircTheme.of(brightness),
      builder: (context, child) => PircMotionScope(
        preference: preference,
        child: PircToastHost(controller: controller, child: child!),
      ),
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              key: const Key('show-toast'),
              onPressed: () => showPircToast(context, 'Saved'),
              child: const Text('Show'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

Future<void> _showSaved(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('show-toast')));
  await tester.pump();
}

double _opacity(WidgetTester tester) => tester
    .widget<Opacity>(
      find.ancestor(
        of: find.byKey(const Key('pirc-toast')),
        matching: find.byType(Opacity),
      ),
    )
    .opacity;

Offset _translation(WidgetTester tester) => MatrixUtils.transformPoint(
  tester
      .widget<Transform>(find.byKey(const Key('pirc-toast-motion')))
      .transform,
  Offset.zero,
);

void main() {
  testWidgets('the notice is an ink pill with an announced, non-blocking '
      'style and fades up with fast', (tester) async {
    final controller = PircToastController();
    addTearDown(controller.dispose);
    expect(
      PircToast.visibleFor,
      greaterThanOrEqualTo(const Duration(seconds: 2)),
    );
    expect(PircToast.visibleFor, lessThanOrEqualTo(const Duration(seconds: 3)));

    await _pumpHost(tester, controller: controller);
    await _showSaved(tester);
    expect(find.byType(PircToast), findsOneWidget);
    expect(find.text('Saved'), findsOneWidget);
    final material = tester.widget<Material>(
      find.byKey(const Key('pirc-toast')),
    );
    expect(material.color, PircTheme.colors(Brightness.light)['text.primary']);
    expect(material.shape, isA<StadiumBorder>());
    expect(
      tester
          .widget<Text>(find.byKey(const Key('pirc-toast-text')))
          .style
          ?.color,
      PircTheme.colors(Brightness.light)['surface.page'],
    );
    expect(
      find.ancestor(
        of: find.byKey(const Key('pirc-toast')),
        matching: find.byType(IgnorePointer),
      ),
      findsWidgets,
    );
    expect(
      find.descendant(
        of: find.byType(PircToast),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Semantics && widget.properties.liveRegion == true,
        ),
      ),
      findsOneWidget,
    );
    expect(_opacity(tester), 0);
    expect(_translation(tester).dy, 8);
    await tester.pump(PircMotion.fast ~/ 2);
    expect(_opacity(tester), greaterThan(0));
    expect(_opacity(tester), lessThan(1));
    expect(_translation(tester).dy, greaterThan(0));
    expect(_translation(tester).dy, lessThan(8));
    await tester.pump(PircMotion.fast);
    expect(_opacity(tester), 1);
    expect(_translation(tester).dy, 0);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('avoids compact tab bar, safe area and keyboard; wide layouts '
      'reserve no tabs', (tester) async {
    final controller = PircToastController();
    addTearDown(controller.dispose);
    await _pumpHost(
      tester,
      controller: controller,
      width: 375,
      height: 812,
      paddingBottom: 34,
    );
    await _showSaved(tester);
    await tester.pump(PircMotion.fast);
    final compact = tester.getRect(find.byKey(const Key('pirc-toast')));
    expect(
      compact.bottom,
      closeTo(812 - (34 + PircSize.tabBarHeight + PircSpacing.stackLg), 0.01),
    );

    tester.view.viewInsets = const FakeViewPadding(bottom: 280);
    await tester.pump();
    final withKeyboard = tester.getRect(find.byKey(const Key('pirc-toast')));
    expect(
      withKeyboard.bottom,
      closeTo(
        812 - (34 + PircSize.tabBarHeight + 280 + PircSpacing.stackLg),
        0.01,
      ),
    );
    expect(
      withKeyboard.bottom,
      lessThanOrEqualTo(812 - 280 - PircSpacing.stackLg),
    );
    await tester.pumpWidget(const SizedBox());

    final wideController = PircToastController();
    addTearDown(wideController.dispose);
    tester.view.resetPadding();
    await _pumpHost(
      tester,
      controller: wideController,
      width: 1300,
      height: 812,
      paddingBottom: 24,
    );
    await _showSaved(tester);
    await tester.pump(PircMotion.fast);
    final wide = tester.getRect(find.byKey(const Key('pirc-toast')));
    expect(wide.bottom, closeTo(812 - 24 - PircSpacing.stackLg, 0.01));
    expect(wide.width, lessThanOrEqualTo(PircSize.snackbarWidth));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('repeated triggers replace the notice and reset the timer', (
    tester,
  ) async {
    final controller = PircToastController();
    addTearDown(controller.dispose);
    await _pumpHost(tester, controller: controller);
    controller.show(const PircToastData(message: 'First saved'));
    await tester.pump();
    await tester.pump(PircMotion.fast);
    expect(find.text('First saved'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 2000));

    controller.show(const PircToastData(message: 'Second saved'));
    await tester.pump();
    expect(find.text('First saved'), findsNothing);
    expect(find.text('Second saved'), findsOneWidget);
    // Past the first timer's deadline: the old timer was cleared.
    await tester.pump(const Duration(milliseconds: 1000));
    expect(find.text('Second saved'), findsOneWidget);
    // The second notice stays for its own full interval, then exits.
    await tester.pump(const Duration(milliseconds: 1550));
    expect(find.text('Second saved'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(PircMotion.fast);
    expect(find.text('Second saved'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('removes itself after the timeout independently of motion', (
    tester,
  ) async {
    final controller = PircToastController();
    addTearDown(controller.dispose);
    await _pumpHost(tester, controller: controller);
    await _showSaved(tester);
    await tester.pump(PircMotion.fast);
    await tester.pump(
      PircToast.visibleFor - PircMotion.fast - const Duration(milliseconds: 25),
    );
    expect(find.byKey(const Key('pirc-toast')), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 25));
    await tester.pump(PircMotion.fast ~/ 2);
    expect(_opacity(tester), greaterThan(0));
    expect(_opacity(tester), lessThan(1));
    await tester.pump(PircMotion.fast);
    expect(find.byKey(const Key('pirc-toast')), findsNothing);
    expect(find.text('Saved'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('reduced motion fades linearly with no movement', (tester) async {
    final controller = PircToastController();
    addTearDown(controller.dispose);
    await _pumpHost(
      tester,
      controller: controller,
      preference: PircMotionPreference.full,
      systemReduced: true,
    );
    await _showSaved(tester);
    expect(find.byKey(const Key('pirc-toast')), findsOneWidget);
    expect(_translation(tester).dy, 0);
    final start = _opacity(tester);
    await tester.pump(const Duration(milliseconds: 75));
    final mid = _opacity(tester);
    expect(mid, greaterThan(start));
    expect(mid, lessThan(1));
    expect(mid, closeTo(0.5, 0.02));
    expect(_translation(tester).dy, 0);
    await tester.pump(const Duration(milliseconds: 75));
    expect(_opacity(tester), closeTo(1, 0.001));
    expect(_translation(tester).dy, 0);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('motion off switches immediately, including removal', (
    tester,
  ) async {
    final controller = PircToastController();
    addTearDown(controller.dispose);
    await _pumpHost(
      tester,
      controller: controller,
      preference: PircMotionPreference.off,
    );
    await _showSaved(tester);
    expect(find.byKey(const Key('pirc-toast')), findsOneWidget);
    expect(_opacity(tester), 1);
    expect(_translation(tester).dy, 0);
    await tester.pump(PircToast.visibleFor);
    await tester.pump();
    expect(find.byKey(const Key('pirc-toast')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}
