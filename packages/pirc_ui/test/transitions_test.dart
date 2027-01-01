import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/dialog_gallery.dart';

/// The movement of each kind of the table, half way in and half way out.
void main() {
  final half = PircMotion.pageCurve.transform(0.5);

  Future<void> open(
    WidgetTester tester,
    Future<void> Function(BuildContext context) show, {
    Size size = const Size(800, 900),
    PircMotionPreference motion = PircMotionPreference.full,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      PircMotionScope(
        preference: motion,
        child: MaterialApp(
          theme: PircTheme.of(Brightness.light),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => show(context),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pump();
  }

  Finder over(Type type) => find.ancestor(
    of: find.byKey(const Key('it')),
    matching: find.byType(type),
  );
  double opacity(WidgetTester tester) => tester
      .widget<Opacity>(find.byKey(const Key('pirc-overlay-opacity')))
      .opacity;
  double size(WidgetTester tester) =>
      tester.getSize(find.byKey(const Key('it'))).width;
  double shownSize(WidgetTester tester) =>
      tester.getRect(find.byKey(const Key('it'))).width;

  test('in takes 250 ms, out 200 ms, and the curve is even', () {
    for (final kind in PircTransition.values) {
      expect(
        kind.duration(PircMotionLevel.full),
        const Duration(milliseconds: 250),
      );
      expect(
        kind.duration(PircMotionLevel.full, reverse: true),
        const Duration(milliseconds: 200),
      );
      expect(
        kind.duration(PircMotionLevel.reduced),
        const Duration(milliseconds: 150),
      );
      expect(kind.duration(PircMotionLevel.off), Duration.zero);
    }
    expect(half, closeTo(0.5, 0.06));
    for (final t in [0.1, 0.25, 0.4]) {
      expect(
        PircMotion.pageCurve.transform(t),
        closeTo(1 - PircMotion.pageCurve.transform(1 - t), 0.12),
      );
    }
  });

  testWidgets('a dialog fades with a slight scale, out as it came', (
    tester,
  ) async {
    await open(tester, showDialogSample);
    final scale = pircOverlayScale + (1 - pircOverlayScale) * half;
    await tester.pump(PircMotion.pageIn ~/ 2);
    expect(opacity(tester), closeTo(half, 0.02));
    expect(shownSize(tester) / size(tester), closeTo(scale, 0.002));
    await tester.pumpAndSettle();
    expect(opacity(tester), 1);
    expect(shownSize(tester), size(tester));

    await tester.tapAt(const Offset(5, 5));
    await tester.pump();
    await tester.pump(PircMotion.pageOut ~/ 2);
    expect(opacity(tester), closeTo(half, 0.02));
    expect(shownSize(tester) / size(tester), closeTo(scale, 0.002));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('it')), findsNothing);
  });

  testWidgets('a sheet slides up by its own height and down again, solid', (
    tester,
  ) async {
    for (final size in [const Size(375, 812), const Size(1300, 812)]) {
      await open(
        tester,
        (context) => showPircSheet<void>(context, builder: (_) => dialogSample),
        size: size,
      );
      final sheet = find.byType(PircSheet);
      expect(tester.getTopLeft(sheet).dy, closeTo(812, 1));
      await tester.pump(PircMotion.pageIn ~/ 2);
      final height = tester.getSize(sheet).height;
      expect(tester.getTopLeft(sheet).dy, closeTo(812 - height * half, 1));
      expect(opacity(tester), 1);
      await tester.pumpAndSettle();
      expect(tester.getRect(sheet).bottom, 812);
      await tester.tapAt(const Offset(5, 5));
      await tester.pump();
      await tester.pump(PircMotion.pageOut ~/ 2);
      expect(tester.getTopLeft(sheet).dy, closeTo(812 - height * half, 1));
      expect(opacity(tester), 1);
      await tester.pumpAndSettle();
      expect(sheet, findsNothing);
    }
  });

  testWidgets('with reduced motion a sheet fades in its place', (tester) async {
    await open(
      tester,
      (context) => showPircSheet<void>(context, builder: (_) => dialogSample),
      motion: PircMotionPreference.reduced,
    );
    await tester.pump(const Duration(milliseconds: 75));
    expect(opacity(tester), closeTo(0.5, 0.02));
    expect(tester.getRect(find.byType(PircSheet)).bottom, 900);
  });

  testWidgets('a form slides in where it fills the page, and is a dialog '
      'where it does not', (tester) async {
    Future<void> form(BuildContext context) => showPircDialog<void>(
      context: context,
      form: true,
      builder: (context) => PircFormDialog(
        title: 'New event',
        cancelLabel: 'Cancel',
        onCancel: () => Navigator.of(context).pop(),
        saveLabel: 'Save',
        onSave: () {},
        child: dialogSample,
      ),
    );
    await open(tester, form, size: const Size(375, 812));
    await tester.pump(PircMotion.pageIn ~/ 2);
    final page = find.byKey(const ValueKey('pirc-form-fullscreen'));
    expect(tester.getTopLeft(page).dx, closeTo(375 * (1 - half), 1));
    expect(find.byKey(const Key('pirc-overlay-opacity')), findsNothing);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(page).dx, 0);
    await tester.tap(find.text('Cancel'));
    await tester.pump();
    await tester.pump(PircMotion.pageOut ~/ 2);
    expect(tester.getTopLeft(page).dx, closeTo(375 * half, 1));
    await tester.pumpAndSettle();
    expect(page, findsNothing);

    await open(tester, form);
    await tester.pump(PircMotion.pageIn ~/ 2);
    expect(opacity(tester), closeTo(half, 0.02));
    expect(over(FractionalTranslation), findsNothing);
  });

  testWidgets('a picture on the whole screen only fades', (tester) async {
    await open(
      tester,
      (context) => pushPircViewer<void>(
        context,
        'viewer',
        const Center(child: dialogSample),
      ),
    );
    await tester.pump(PircMotion.pageIn ~/ 2);
    expect(opacity(tester), closeTo(half, 0.02));
    expect(shownSize(tester), size(tester));
  });

  testWidgets('reduced motion only fades, and off shows it at once', (
    tester,
  ) async {
    await open(tester, showDialogSample, motion: PircMotionPreference.reduced);
    await tester.pump(const Duration(milliseconds: 75));
    expect(opacity(tester), closeTo(0.5, 0.02));
    expect(shownSize(tester), size(tester));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();

    await open(tester, showDialogSample, motion: PircMotionPreference.off);
    await tester.pump();
    expect(opacity(tester), 1);
  });

  testWidgets('a dialog that goes out cannot be pressed any more', (
    tester,
  ) async {
    var pressed = 0;
    await open(
      tester,
      (context) => showPircDialog<void>(
        context: context,
        builder: (_) => Dialog(
          child: TextButton(
            onPressed: () => pressed++,
            child: const Text('Do'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(5, 5));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(find.text('Do'), warnIfMissed: false);
    expect(pressed, 0);
    await tester.pumpAndSettle();
  });
}
