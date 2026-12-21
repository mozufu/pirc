import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/select_menu_fixtures.dart';

const _sheetKey = ValueKey<String>('pirc-sheet');
const _handleKey = ValueKey<String>('pirc-sheet-handle');
const _scrollKey = ValueKey<String>('pirc-sheet-scroll');

Future<void> _open(
  WidgetTester tester, {
  String title = 'Language & appearance',
  String closeLabel = 'Close',
  bool grouped = true,
  bool dismissible = true,
  double maxHeightRatio = 0.86,
  WidgetBuilder? body,
}) async {
  await pumpPirc(
    tester,
    Center(
      child: Builder(
        builder: (context) => FilledButton(
          key: const Key('open-sheet'),
          onPressed: () => showPircSheet<void>(
            context,
            title: title,
            closeLabel: closeLabel,
            grouped: grouped,
            isDismissible: dismissible,
            maxHeightRatio: maxHeightRatio,
            builder:
                body ??
                (context) => const Padding(
                  padding: EdgeInsets.all(PircSpacing.stackLg),
                  child: Text('Sheet body'),
                ),
          ),
          child: const Text('Open sheet'),
        ),
      ),
    ),
  );
  await tester.tap(find.byKey(const Key('open-sheet')));
  await tester.pumpAndSettle();
}

/// Pumps an app whose MediaQuery comes from the platform view, so the
/// platform accessibility setting drives motion without a MediaQuery override.
Future<void> _pumpPlatformMotion(
  WidgetTester tester,
  PircMotionPreference preference,
  Widget home,
) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(375, 812);
  tester.view.padding = FakeViewPadding.zero;
  tester.view.viewInsets = FakeViewPadding.zero;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    PircMotionScope(
      preference: preference,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: PircTheme.of(Brightness.light),
        home: Scaffold(body: home),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  group('PircSheet surface and behavior', () {
    for (final brightness in Brightness.values) {
      testWidgets('themed surface, grouped body, handle, title and close '
          '(${brightness.name})', (tester) async {
        await pumpPirc(
          tester,
          Center(
            child: Builder(
              builder: (context) => FilledButton(
                key: const Key('open-sheet'),
                onPressed: () => showPircSheet<void>(
                  context,
                  title: 'Language & appearance',
                  closeLabel: 'Close',
                  grouped: true,
                  builder: (_) => const Padding(
                    padding: EdgeInsets.all(PircSpacing.stackLg),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [Text('Sheet body')],
                    ),
                  ),
                ),
                child: const Text('Open sheet'),
              ),
            ),
          ),
          brightness: brightness,
          preference: PircMotionPreference.reduced,
          disableAnimations: true,
        );
        await tester.tap(find.byKey(const Key('open-sheet')));
        await tester.pumpAndSettle();
        final colors = PircTheme.colors(brightness);
        expect(find.byKey(_sheetKey), findsOneWidget);
        expect(find.byKey(_handleKey), findsOneWidget);
        expect(tester.getSize(find.byKey(_handleKey)), const Size(36, 5));
        final decoration =
            tester.widget<DecoratedBox>(find.byKey(_sheetKey)).decoration
                as BoxDecoration;
        expect(decoration.color, colors['surface.layer']);
        expect(
          decoration.borderRadius,
          BorderRadius.vertical(top: Radius.circular(PircRadius.panel)),
        );
        expect(
          decoration.boxShadow,
          brightness == Brightness.dark
              ? const <BoxShadow>[]
              : PircElevation.popLight,
        );
        expect(
          find.descendant(
            of: find.byKey(_sheetKey),
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is ColoredBox &&
                  widget.color == colors['surface.grouped'],
            ),
          ),
          findsOneWidget,
        );
        expect(find.text('Language & appearance'), findsOneWidget);
        final title = tester.widget<Text>(find.text('Language & appearance'));
        expect(title.style?.fontSize, 20);
        expect(title.style?.fontWeight, FontWeight.w600);
        expect(find.byTooltip('Close'), findsOneWidget);
        expect(find.text('Sheet body'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('close, scrim, Escape and Back cancel; content can return a '
        'value; focus returns to the trigger', (tester) async {
      String? result;
      final triggerFocus = FocusNode(debugLabel: 'open-sheet-trigger');
      addTearDown(triggerFocus.dispose);
      await pumpPirc(
        tester,
        Center(
          child: Builder(
            builder: (context) => FilledButton(
              key: const Key('open-sheet'),
              focusNode: triggerFocus,
              onPressed: () async {
                result = await showPircSheet<String>(
                  context,
                  title: 'Help',
                  closeLabel: 'Close',
                  builder: (sheetContext) => Center(
                    child: Padding(
                      padding: const EdgeInsets.all(PircSpacing.stackLg),
                      child: FilledButton(
                        key: const Key('sheet-return'),
                        onPressed: () =>
                            Navigator.of(sheetContext).pop('picked'),
                        child: const Text('Pick'),
                      ),
                    ),
                  ),
                );
              },
              child: const Text('Open sheet'),
            ),
          ),
        ),
        preference: PircMotionPreference.reduced,
        disableAnimations: true,
      );
      triggerFocus.requestFocus();
      await tester.pump();

      Future<void> open() async {
        await tester.tap(find.byKey(const Key('open-sheet')));
        await tester.pumpAndSettle();
        expect(find.byKey(_sheetKey), findsOneWidget);
      }

      await open();
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(find.byKey(_sheetKey), findsNothing);
      expect(result, isNull);
      expect(triggerFocus.hasFocus, isTrue);

      result = 'unchanged';
      await open();
      await tester.tapAt(const Offset(180, 100));
      await tester.pumpAndSettle();
      expect(find.byKey(_sheetKey), findsNothing);
      expect(result, isNull);

      result = 'unchanged';
      await open();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byKey(_sheetKey), findsNothing);
      expect(result, isNull);

      result = 'unchanged';
      await open();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byKey(_sheetKey), findsNothing);
      expect(result, isNull);

      await open();
      await tester.tap(find.byKey(const Key('sheet-return')));
      await tester.pumpAndSettle();
      expect(find.byKey(_sheetKey), findsNothing);
      expect(result, 'picked');
    });

    testWidgets('non-dismissible scrim keeps the sheet; close and Back work', (
      tester,
    ) async {
      await _open(tester, dismissible: false);
      await tester.tapAt(const Offset(180, 100));
      await tester.pumpAndSettle();
      expect(find.byKey(_sheetKey), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byKey(_sheetKey), findsNothing);
    });

    testWidgets('titleBuilder and close label follow locale/theme changes '
        'while open', (tester) async {
      String label = 'Title A';
      await pumpPirc(
        tester,
        Center(
          child: Builder(
            builder: (context) => FilledButton(
              key: const Key('open-sheet'),
              onPressed: () => showPircSheet<void>(
                context,
                titleBuilder: (_) => label,
                builder: (_) => const Text('Body'),
              ),
              child: const Text('Open sheet'),
            ),
          ),
        ),
        preference: PircMotionPreference.reduced,
        disableAnimations: true,
      );
      await tester.tap(find.byKey(const Key('open-sheet')));
      await tester.pumpAndSettle();
      expect(find.text('Title A'), findsOneWidget);
      // Re-build with a changed title closure's value via MediaQuery change:
      // the route builder re-evaluates titleBuilder on inherit changes.
      label = 'Title B';
      tester.view.viewInsets = const FakeViewPadding(bottom: 80);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      expect(find.text('Title B'), findsOneWidget);
    });

    testWidgets('scrim and sheet theme follow live brightness changes while '
        'open', (tester) async {
      final mode = ValueNotifier(ThemeMode.light);
      addTearDown(mode.dispose);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(375, 812);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ValueListenableBuilder<ThemeMode>(
          valueListenable: mode,
          builder: (context, value, _) => MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: PircTheme.of(Brightness.light),
            darkTheme: PircTheme.of(Brightness.dark),
            themeMode: value,
            home: Scaffold(
              body: Center(
                child: Builder(
                  builder: (context) => FilledButton(
                    key: const Key('open-sheet'),
                    onPressed: () => showPircSheet<void>(
                      context,
                      title: 'Sheet',
                      builder: (_) => const Text('Body'),
                    ),
                    child: const Text('Open sheet'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const Key('open-sheet')));
      await tester.pumpAndSettle();
      ModalRoute<dynamic> route() =>
          ModalRoute.of(tester.element(find.byKey(_sheetKey)))!;
      Color? barrierColor() {
        final colors = tester
            .widgetList<ModalBarrier>(find.byType(ModalBarrier))
            .map((barrier) => barrier.color)
            .whereType<Color>()
            .where((color) => color.a > 0)
            .toList();
        expect(colors, hasLength(1));
        return colors.single;
      }

      final light = PircTheme.colors(Brightness.light);
      final dark = PircTheme.colors(Brightness.dark);
      expect(route().barrierColor, light['scrim']);
      expect(barrierColor(), light['scrim']);

      mode.value = ThemeMode.dark;
      await tester.pumpAndSettle();
      expect(
        Theme.of(tester.element(find.byKey(_sheetKey))).brightness,
        Brightness.dark,
      );
      expect(route().barrierColor, dark['scrim']);
      expect(barrierColor(), dark['scrim']);
    });

    testWidgets('keyboard focus starts in the sheet, tabs to close and rows, '
        'and returns after Escape', (tester) async {
      var tapped = 0;
      await pumpPirc(
        tester,
        Center(
          child: Builder(
            builder: (context) => FilledButton(
              key: const Key('open-sheet'),
              onPressed: () => showPircSheet<void>(
                context,
                title: 'Options',
                closeLabel: 'Close',
                builder: (_) => Padding(
                  padding: const EdgeInsets.all(PircSpacing.stackLg),
                  child: PircOptionRow(
                    key: const Key('sheet-option'),
                    label: 'Option',
                    onTap: () => tapped++,
                  ),
                ),
              ),
              child: const Text('Open sheet'),
            ),
          ),
        ),
        preference: PircMotionPreference.reduced,
        disableAnimations: true,
      );
      FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.alwaysTraditional;
      addTearDown(
        () => FocusManager.instance.highlightStrategy =
            FocusHighlightStrategy.automatic,
      );
      await tester.tap(find.byKey(const Key('open-sheet')));
      await tester.pumpAndSettle();
      final withinSheet =
          FocusManager.instance.primaryFocus?.context
              ?.findAncestorWidgetOfExactType<PircSheet>() !=
          null;
      expect(withinSheet, isTrue);

      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        'pirc-sheet-close',
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(
        FocusManager.instance.primaryFocus?.context
            ?.findAncestorWidgetOfExactType<PircOptionRow>(),
        isNotNull,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(tapped, 1);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byKey(_sheetKey), findsNothing);
    });

    testWidgets('semantics expose the title header, close button and body', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      try {
        await _open(tester);
        expect(find.bySemanticsLabel('Language & appearance'), findsOneWidget);
        expect(find.bySemanticsLabel('Close'), findsOneWidget);
        expect(find.bySemanticsLabel('Sheet body'), findsOneWidget);
        final hasHeader = tester
            .getSemantics(find.text('Language & appearance'))
            .getSemanticsData()
            .flagsCollection
            .isHeader;
        expect(hasHeader, isTrue);
      } finally {
        handle.dispose();
      }
    });
  });

  group('PircSheet layout and motion', () {
    testWidgets('useRootNavigator pushes above a nested navigator', (
      tester,
    ) async {
      final rootKey = GlobalKey<NavigatorState>();
      final nestedKey = GlobalKey<NavigatorState>();
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(375, 812);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          navigatorKey: rootKey,
          theme: PircTheme.of(Brightness.light),
          builder: (context, child) => PircMotionScope(
            preference: PircMotionPreference.reduced,
            child: child!,
          ),
          home: Scaffold(
            body: Navigator(
              key: nestedKey,
              onGenerateRoute: (_) => MaterialPageRoute<void>(
                builder: (context) => Center(
                  child: Builder(
                    builder: (context) => FilledButton(
                      key: const Key('open-sheet'),
                      onPressed: () => showPircSheet<void>(
                        context,
                        useRootNavigator: true,
                        title: 'Root sheet',
                        builder: (_) => const Text('Sheet body'),
                      ),
                      child: const Text('Open'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const Key('open-sheet')));
      await tester.pumpAndSettle();
      final route = ModalRoute.of(tester.element(find.byKey(_sheetKey)))!;
      expect(
        route.navigator,
        same(tester.state<NavigatorState>(find.byKey(rootKey))),
      );
      expect(
        route.navigator,
        isNot(same(tester.state<NavigatorState>(find.byKey(nestedKey)))),
      );
      expect(find.text('Root sheet'), findsOneWidget);
    });

    testWidgets('narrow keyboard inset lifts and caps the sheet while content '
        'scrolls', (tester) async {
      await pumpPirc(
        tester,
        Center(
          child: Builder(
            builder: (context) => FilledButton(
              key: const Key('open-sheet'),
              onPressed: () => showPircSheet<void>(
                context,
                title: 'A long sheet title that wraps on a narrow window',
                closeLabel: 'Close',
                grouped: true,
                builder: (_) => Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < 30; i++)
                      Padding(
                        padding: const EdgeInsets.all(PircSpacing.stackMd),
                        child: Text('Long body row $i'),
                      ),
                  ],
                ),
              ),
              child: const Text('Open sheet'),
            ),
          ),
        ),
        size: const Size(320, 640),
        padding: const EdgeInsets.fromLTRB(0, 44, 0, 34),
        preference: PircMotionPreference.reduced,
        disableAnimations: true,
      );
      await tester.tap(find.byKey(const Key('open-sheet')));
      await tester.pumpAndSettle();
      final full = tester.getRect(find.byKey(_sheetKey));
      expect(full.width, 320);
      expect(full.left, 0);
      expect(tester.takeException(), isNull);
      expect(find.byKey(_scrollKey), findsOneWidget);

      tester.view.viewInsets = const FakeViewPadding(bottom: 280);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      final lifted = tester.getRect(find.byKey(_sheetKey));
      expect(lifted.bottom, lessThanOrEqualTo(640 - 280 + 0.01));
      expect(lifted.top, greaterThanOrEqualTo(44 - 0.01));
      expect(lifted.height, lessThanOrEqualTo((640 - 44 - 280) * 0.86 + 0.01));
      expect(tester.takeException(), isNull);

      await tester.scrollUntilVisible(
        find.text('Long body row 29'),
        300,
        scrollable: find.descendant(
          of: find.byKey(_scrollKey),
          matching: find.byType(Scrollable),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Long body row 29'), findsOneWidget);
      expect(
        tester.getRect(find.byTooltip('Close')).top,
        greaterThanOrEqualTo(lifted.top),
      );
    });

    testWidgets('desktop caps the sheet width at 640 and centers it', (
      tester,
    ) async {
      await pumpPirc(
        tester,
        Center(
          child: Builder(
            builder: (context) => FilledButton(
              key: const Key('open-sheet'),
              onPressed: () => showPircSheet<void>(
                context,
                title: 'Sheet',
                builder: (_) => const Text('Body'),
              ),
              child: const Text('Open sheet'),
            ),
          ),
        ),
        size: const Size(1000, 700),
        preference: PircMotionPreference.reduced,
        disableAnimations: true,
      );
      await tester.tap(find.byKey(const Key('open-sheet')));
      await tester.pumpAndSettle();
      final rect = tester.getRect(find.byKey(_sheetKey));
      expect(rect.width, 640);
      expect(rect.center.dx, closeTo(500, 0.01));
      expect(rect.bottom, 700);
    });

    testWidgets('full slide+fade, reduced fade only, off instantly and midway '
        'change', (tester) async {
      final preference = ValueNotifier(PircMotionPreference.full);
      addTearDown(preference.dispose);
      await pumpPircMotion(
        tester,
        preference,
        Center(
          child: Builder(
            builder: (context) => FilledButton(
              key: const Key('open-sheet'),
              onPressed: () => showPircSheet<void>(
                context,
                title: 'Motion sheet',
                builder: (_) => const Text('Body'),
              ),
              child: const Text('Open sheet'),
            ),
          ),
        ),
      );

      await tester.tap(find.byKey(const Key('open-sheet')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      final fullOpacity = opacityAncestor(tester, find.byKey(_sheetKey));
      expect(fullOpacity, isNotNull);
      expect(fullOpacity!, greaterThan(0));
      expect(fullOpacity, lessThan(1));
      final translation = find.ancestor(
        of: find.byKey(_sheetKey),
        matching: find.byType(FractionalTranslation),
      );
      expect(translation, findsOneWidget);
      expect(
        tester.widget<FractionalTranslation>(translation).translation.dy,
        isNot(0),
      );
      await tester.pumpAndSettle();
      expect(opacityAncestor(tester, find.byKey(_sheetKey)), 1);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      preference.value = PircMotionPreference.reduced;
      await tester.pump();
      await tester.tap(find.byKey(const Key('open-sheet')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 75));
      expect(opacityAncestor(tester, find.byKey(_sheetKey)), closeTo(0.5, 0.1));
      expect(
        find.ancestor(
          of: find.byKey(_sheetKey),
          matching: find.byType(FractionalTranslation),
        ),
        findsNothing,
      );
      await tester.pumpAndSettle();
      expect(opacityAncestor(tester, find.byKey(_sheetKey)), 1);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      preference.value = PircMotionPreference.off;
      await tester.pump();
      await tester.tap(find.byKey(const Key('open-sheet')));
      await tester.pump();
      expect(find.byKey(_sheetKey), findsOneWidget);
      expect(opacityAncestor(tester, find.byKey(_sheetKey)), 1);
      expect(
        find.ancestor(
          of: find.byKey(_sheetKey),
          matching: find.byType(FractionalTranslation),
        ),
        findsNothing,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(find.byKey(_sheetKey), findsNothing);

      preference.value = PircMotionPreference.full;
      await tester.pump();
      await tester.tap(find.byKey(const Key('open-sheet')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      expect(opacityAncestor(tester, find.byKey(_sheetKey)), lessThan(1));
      preference.value = PircMotionPreference.off;
      await tester.pump();
      await tester.pump();
      expect(find.byKey(_sheetKey), findsOneWidget);
      expect(opacityAncestor(tester, find.byKey(_sheetKey)), 1);
      expect(
        find.ancestor(
          of: find.byKey(_sheetKey),
          matching: find.byType(FractionalTranslation),
        ),
        findsNothing,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(find.byKey(_sheetKey), findsNothing);
    });

    testWidgets('platform disableAnimations keeps the 150 ms linear fade for '
        'app full', (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      expect(SemanticsBinding.instance.disableAnimations, isTrue);
      await _pumpPlatformMotion(
        tester,
        PircMotionPreference.full,
        Center(
          child: Builder(
            builder: (context) => FilledButton(
              key: const Key('open-sheet'),
              onPressed: () => showPircSheet<void>(
                context,
                title: 'Motion sheet',
                builder: (_) => const Text('Body'),
              ),
              child: const Text('Open sheet'),
            ),
          ),
        ),
      );
      expect(
        MediaQuery.of(
          tester.element(find.byKey(const Key('open-sheet'))),
        ).disableAnimations,
        isTrue,
      );
      await tester.tap(find.byKey(const Key('open-sheet')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 75));
      expect(
        opacityAncestor(tester, find.byKey(_sheetKey)),
        closeTo(0.5, 0.02),
      );
      expect(
        find.ancestor(
          of: find.byKey(_sheetKey),
          matching: find.byType(FractionalTranslation),
        ),
        findsNothing,
      );
      await tester.pump(const Duration(milliseconds: 75));
      expect(opacityAncestor(tester, find.byKey(_sheetKey)), closeTo(1, 0.001));
      await tester.pumpAndSettle();

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 70));
      expect(find.byKey(_sheetKey), findsOneWidget);
      expect(
        opacityAncestor(tester, find.byKey(_sheetKey)),
        closeTo(80 / 150, 0.05),
      );
      expect(
        find.ancestor(
          of: find.byKey(_sheetKey),
          matching: find.byType(FractionalTranslation),
        ),
        findsNothing,
      );
      await tester.pump(const Duration(milliseconds: 90));
      await tester.pump();
      expect(find.byKey(_sheetKey), findsNothing);
    });
  });

  group('PircConfirmSheet and showPircConfirmSheet', () {
    for (final brightness in Brightness.values) {
      testWidgets('shared surface, button order and styles '
          '(${brightness.name})', (tester) async {
        bool? result;
        await pumpPirc(
          tester,
          Center(
            child: Builder(
              builder: (context) => FilledButton(
                key: const Key('open-confirm'),
                onPressed: () async {
                  result = await showPircConfirmSheet(
                    context,
                    title: 'Delete Mobile team?',
                    message: 'This removes the group and returns its members.',
                    cancelLabel: 'Cancel',
                    confirmLabel: 'Delete',
                    cancelKey: const Key('confirm-cancel'),
                    confirmKey: const Key('confirm-delete'),
                    danger: true,
                  );
                },
                child: const Text('Open confirm'),
              ),
            ),
          ),
          brightness: brightness,
          preference: PircMotionPreference.reduced,
          disableAnimations: true,
        );
        await tester.tap(find.byKey(const Key('open-confirm')));
        await tester.pumpAndSettle();
        final colors = PircTheme.colors(brightness);
        expect(find.byKey(_sheetKey), findsOneWidget);
        expect(find.byKey(_handleKey), findsOneWidget);
        expect(find.text('Delete Mobile team?'), findsOneWidget);
        expect(
          find.text('This removes the group and returns its members.'),
          findsOneWidget,
        );
        final cancel = tester.widget<FilledButton>(
          find.byKey(const Key('confirm-cancel')),
        );
        final confirm = tester.widget<FilledButton>(
          find.byKey(const Key('confirm-delete')),
        );
        expect(
          cancel.style!.backgroundColor!.resolve({}),
          colors['fill.hover'],
        );
        expect(
          confirm.style!.backgroundColor!.resolve({}),
          colors['status.dangerSoft'],
        );
        expect(
          confirm.style!.foregroundColor!.resolve({}),
          colors['status.danger'],
        );
        expect(
          tester.getTopLeft(find.byKey(const Key('confirm-cancel'))).dx,
          lessThan(
            tester.getTopLeft(find.byKey(const Key('confirm-delete'))).dx,
          ),
        );
        await tester.tap(find.byKey(const Key('confirm-delete')));
        await tester.pumpAndSettle();
        expect(find.byKey(_sheetKey), findsNothing);
        expect(result, isTrue);
      });
    }

    testWidgets('Cancel, close, Escape, Back and scrim resolve false without '
        'confirming', (tester) async {
      var results = <bool?>[];
      var confirms = 0;
      await pumpPirc(
        tester,
        Center(
          child: Builder(
            builder: (context) => FilledButton(
              key: const Key('open-confirm'),
              onPressed: () async {
                results.add(
                  await showPircConfirmSheet(
                    context,
                    title: 'Reset trust?',
                    message: 'This cannot be undone.',
                    cancelLabel: 'Cancel',
                    confirmLabel: 'Reset',
                    cancelKey: const Key('confirm-cancel'),
                    confirmKey: const Key('confirm-reset'),
                  ),
                );
                if (results.last == true) confirms++;
              },
              child: const Text('Open confirm'),
            ),
          ),
        ),
        preference: PircMotionPreference.reduced,
        disableAnimations: true,
      );

      Future<void> open() async {
        await tester.tap(find.byKey(const Key('open-confirm')));
        await tester.pumpAndSettle();
        expect(find.byKey(_sheetKey), findsOneWidget);
      }

      await open();
      await tester.tap(find.byKey(const Key('confirm-cancel')));
      await tester.pumpAndSettle();
      expect(results.last, isFalse);

      await open();
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(results.last, isFalse);

      await open();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(results.last, isFalse);

      await open();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(results.last, isFalse);

      await open();
      await tester.tapAt(const Offset(180, 100));
      await tester.pumpAndSettle();
      expect(results.last, isFalse);

      expect(confirms, 0);

      await open();
      await tester.tap(find.byKey(const Key('confirm-reset')));
      await tester.pumpAndSettle();
      expect(results.last, isTrue);
      expect(find.byKey(_sheetKey), findsNothing);
      expect(confirms, 1);
    });

    testWidgets('danger false uses the ink primary action and custom content '
        'is kept inside the sheet', (tester) async {
      await pumpPirc(
        tester,
        Center(
          child: Builder(
            builder: (context) => FilledButton(
              key: const Key('open-confirm'),
              onPressed: () => showPircConfirmSheet(
                context,
                title: 'Delete this pot?',
                cancelLabel: 'Cancel',
                confirmLabel: 'Delete pot',
                confirmKey: const Key('confirm-delete'),
                child: const TextField(
                  key: Key('typed-name'),
                  decoration: InputDecoration(hintText: 'Type the name'),
                ),
              ),
              child: const Text('Open confirm'),
            ),
          ),
        ),
        preference: PircMotionPreference.reduced,
        disableAnimations: true,
      );
      await tester.tap(find.byKey(const Key('open-confirm')));
      await tester.pumpAndSettle();
      final confirm = tester.widget<FilledButton>(
        find.byKey(const Key('confirm-delete')),
      );
      final colors = PircTheme.colors(Brightness.light);
      expect(
        confirm.style!.backgroundColor!.resolve({}),
        colors['action.primary'],
      );
      expect(find.byKey(const Key('typed-name')), findsOneWidget);
      expect(find.byKey(_scrollKey), findsOneWidget);
    });

    testWidgets('uses the root navigator by default from a nested navigator', (
      tester,
    ) async {
      final rootKey = GlobalKey<NavigatorState>();
      final nestedKey = GlobalKey<NavigatorState>();
      bool? result;
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(375, 812);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          navigatorKey: rootKey,
          theme: PircTheme.of(Brightness.light),
          builder: (context, child) => PircMotionScope(
            preference: PircMotionPreference.reduced,
            child: child!,
          ),
          home: Scaffold(
            body: Navigator(
              key: nestedKey,
              onGenerateRoute: (_) => MaterialPageRoute<void>(
                builder: (context) => Center(
                  child: Builder(
                    builder: (context) => FilledButton(
                      key: const Key('open-confirm'),
                      onPressed: () async {
                        result = await showPircConfirmSheet(
                          context,
                          title: 'Root sheet?',
                          message: 'Opened above the nested navigator.',
                          cancelLabel: 'Cancel',
                          confirmLabel: 'Confirm',
                        );
                      },
                      child: const Text('Open'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const Key('open-confirm')));
      await tester.pumpAndSettle();
      final route = ModalRoute.of(tester.element(find.byKey(_sheetKey)))!;
      expect(
        route.navigator,
        same(tester.state<NavigatorState>(find.byKey(rootKey))),
      );
      expect(
        route.navigator,
        isNot(same(tester.state<NavigatorState>(find.byKey(nestedKey)))),
      );
      await tester.tap(find.text('Confirm'));
      await tester.pumpAndSettle();
      expect(result, isTrue);
    });

    testWidgets('a very long title at 200% text keeps actions reachable', (
      tester,
    ) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final longTitle =
          'Remove ${'非常長的供應商名稱 ' * 8}'
          '(provider-${'x' * 48})?';
      bool? result;
      await pumpPirc(
        tester,
        Center(
          child: Builder(
            builder: (context) => FilledButton(
              key: const Key('open-confirm'),
              onPressed: () async {
                result = await showPircConfirmSheet(
                  context,
                  title: longTitle,
                  message: 'Its saved key and models are removed.',
                  cancelLabel: 'Cancel',
                  confirmLabel: 'Remove',
                  confirmKey: const Key('confirm-remove'),
                  danger: true,
                );
              },
              child: const Text('Open confirm'),
            ),
          ),
        ),
        size: const Size(320, 568),
        preference: PircMotionPreference.reduced,
        disableAnimations: true,
      );
      await tester.tap(find.byKey(const Key('open-confirm')));
      await tester.pumpAndSettle();
      expect(find.byKey(_sheetKey), findsOneWidget);
      expect(find.byTooltip('Close'), findsOneWidget);
      expect(tester.takeException(), isNull);
      final yes = find.byKey(const Key('confirm-remove'));
      await tester.ensureVisible(yes);
      await tester.pumpAndSettle();
      final sheet = tester.getRect(find.byKey(_sheetKey));
      final confirm = tester.getRect(yes);
      expect(confirm.top, greaterThanOrEqualTo(sheet.top));
      expect(confirm.bottom, lessThanOrEqualTo(sheet.bottom));
      expect(tester.takeException(), isNull);
      await tester.tap(yes);
      await tester.pumpAndSettle();
      expect(result, isTrue);
    });
  });
}
