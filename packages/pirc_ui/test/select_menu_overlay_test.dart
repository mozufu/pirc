import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/select_menu_fixtures.dart';

void main() {
  group('menu placement', () {
    testWidgets('opens below at the top and flips above near the bottom', (
      tester,
    ) async {
      await pumpPirc(
        tester,
        Align(
          alignment: Alignment.topCenter,
          child: Padding(
            padding: const EdgeInsets.only(top: 20),
            child: SelectHost<String>(
              fieldKey: const Key('top-field'),
              options: colorOptions(),
              initialValue: 'blue',
            ),
          ),
        ),
      );
      final topField = tester.getRect(find.byKey(const Key('top-field')));
      await tester.tap(find.byKey(const Key('top-field')));
      await tester.pumpAndSettle();
      final below = tester.getRect(find.byKey(menuKey));
      expect(below.top, greaterThanOrEqualTo(topField.bottom));
      await tester.tapAt(const Offset(180, 800));
      await tester.pumpAndSettle();

      await pumpPirc(
        tester,
        Align(
          alignment: Alignment.bottomCenter,
          child: Padding(
            padding: const EdgeInsets.only(bottom: 30),
            child: SelectHost<String>(
              fieldKey: const Key('bottom-field'),
              options: colorOptions(),
              initialValue: 'blue',
            ),
          ),
        ),
      );
      final bottomField = tester.getRect(find.byKey(const Key('bottom-field')));
      await tester.tap(find.byKey(const Key('bottom-field')));
      await tester.pumpAndSettle();
      final above = tester.getRect(find.byKey(menuKey));
      expect(above.bottom, lessThanOrEqualTo(bottomField.top));
      expect(above.top, greaterThanOrEqualTo(8));
    });

    testWidgets(
      'clamps to safe area on a narrow window and repositions on resize',
      (tester) async {
        await pumpPirc(
          tester,
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 44, 20, 34),
            child: Align(
              alignment: Alignment.topCenter,
              child: SelectHost<String>(
                fieldKey: const Key('field'),
                options: colorOptions(withLong: true),
                initialValue: 'blue',
              ),
            ),
          ),
          size: const Size(320, 568),
          padding: const EdgeInsets.fromLTRB(20, 44, 20, 34),
        );
        await tester.tap(find.byKey(const Key('field')));
        await tester.pumpAndSettle();
        final narrow = tester.getRect(find.byKey(menuKey));
        expect(narrow.left, greaterThanOrEqualTo(28));
        expect(narrow.right, lessThanOrEqualTo(320 - 28));
        expect(narrow.top, greaterThanOrEqualTo(44 + 8));
        expect(narrow.bottom, lessThanOrEqualTo(568 - 34 - 8));
        final longRow = find.ancestor(
          of: find.textContaining('Blue with a much longer label').last,
          matching: find.byType(PircOptionRow),
        );
        expect(tester.getSize(longRow).height, greaterThan(48));
        expect(tester.getRect(longRow).right, lessThanOrEqualTo(narrow.right));

        tester.view.physicalSize = const Size(900, 600);
        await tester.pumpAndSettle();
        final resized = tester.getRect(find.byKey(menuKey));
        final field = tester.getRect(find.byKey(const Key('field')));
        expect(resized.left, greaterThanOrEqualTo(8));
        expect(resized.right, lessThanOrEqualTo(900 - 8));
        expect(resized.top, greaterThanOrEqualTo(8));
        expect(resized.bottom, lessThanOrEqualTo(600 - 8));
        expect(
          resized.top >= field.bottom || resized.bottom <= field.top,
          isTrue,
        );
      },
    );

    testWidgets('stays above the keyboard inset when it opens or resizes', (
      tester,
    ) async {
      await pumpPirc(
        tester,
        Align(
          alignment: Alignment.bottomCenter,
          child: Padding(
            padding: const EdgeInsets.only(bottom: 20),
            child: SelectHost<String>(
              fieldKey: const Key('field'),
              options: colorOptions(),
              initialValue: 'blue',
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const Key('field')));
      await tester.pumpAndSettle();
      final before = tester.getRect(find.byKey(menuKey));
      expect(before.bottom, lessThanOrEqualTo(812 - 8));
      tester.view.viewInsets = const FakeViewPadding(bottom: 320);
      await tester.pumpAndSettle();
      final after = tester.getRect(find.byKey(menuKey));
      expect(after.bottom, lessThanOrEqualTo(812 - 320 - 8));
      expect(after.top, greaterThanOrEqualTo(8));
      await tester.tapAt(const Offset(180, 60));
      await tester.pumpAndSettle();
      expect(find.byKey(menuKey), findsNothing);
    });
  });

  group('nested popups', () {
    testWidgets(
      'menu over a dialog closes one layer with Esc, back and outside tap',
      (tester) async {
        final fieldFocus = FocusNode(debugLabel: 'dialog-field');
        addTearDown(fieldFocus.dispose);
        var picks = 0;
        await pumpPirc(
          tester,
          Builder(
            builder: (context) => Center(
              child: FilledButton(
                key: const Key('open-dialog'),
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (dialogContext) => AlertDialog(
                    title: const Text('Dialog title'),
                    content: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SelectHost<String>(
                          fieldKey: const Key('dialog-field'),
                          label: 'Dialog field',
                          options: colorOptions(),
                          initialValue: 'blue',
                          focusNode: fieldFocus,
                          onChanged: (_) => picks++,
                        ),
                        const SizedBox(height: 12),
                        PircActionMenu<String>(
                          key: const Key('dialog-actions'),
                          tooltip: 'Dialog actions',
                          items: const [
                            PircSelectOption(value: 'one', label: 'One'),
                          ],
                          onSelected: (_) {},
                        ),
                      ],
                    ),
                  ),
                ),
                child: const Text('Open dialog'),
              ),
            ),
          ),
        );
        await tester.tap(find.byKey(const Key('open-dialog')));
        await tester.pumpAndSettle();
        expect(find.text('Dialog title'), findsOneWidget);

        await tester.tap(find.byKey(const Key('dialog-field')));
        await tester.pumpAndSettle();
        expect(find.byKey(menuKey), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.byKey(menuKey), findsNothing);
        expect(find.text('Dialog title'), findsOneWidget);
        expect(fieldFocus.hasFocus, isTrue);

        await tester.tap(find.byKey(const Key('dialog-field')));
        await tester.pumpAndSettle();
        await tester.tapAt(const Offset(10, 10));
        await tester.pumpAndSettle();
        expect(find.byKey(menuKey), findsNothing);
        expect(find.text('Dialog title'), findsOneWidget);

        await tester.tap(find.byKey(const Key('dialog-actions')));
        await tester.pumpAndSettle();
        expect(find.byKey(menuKey), findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.byKey(menuKey), findsNothing);
        expect(find.text('Dialog title'), findsOneWidget);
        expect(picks, 0);

        await tester.tap(find.byKey(const Key('dialog-field')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Green').last);
        await tester.pumpAndSettle();
        expect(picks, 1);
        expect(find.text('Dialog title'), findsOneWidget);

        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text('Dialog title'), findsNothing);
      },
    );

    testWidgets(
      'sheet over a dialog: Esc, back and outside tap close only the sheet',
      (tester) async {
        await pumpPirc(
          tester,
          Builder(
            builder: (context) => Center(
              child: FilledButton(
                key: const Key('open-dialog'),
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (dialogContext) => AlertDialog(
                    title: const Text('Dialog title'),
                    content: Builder(
                      builder: (contentContext) => FilledButton(
                        key: const Key('dialog-sheet'),
                        onPressed: () => showPircSelectSheet<String>(
                          contentContext,
                          options: colorOptions(),
                          value: 'blue',
                          title: 'Sheet title',
                        ),
                        child: const Text('Open sheet'),
                      ),
                    ),
                  ),
                ),
                child: const Text('Open dialog'),
              ),
            ),
          ),
        );
        await tester.tap(find.byKey(const Key('open-dialog')));
        await tester.pumpAndSettle();
        for (final close in <Future<void> Function()>[
          () => tester.sendKeyEvent(LogicalKeyboardKey.escape),
          () => tester.binding.handlePopRoute(),
          () => tester.tapAt(const Offset(10, 10)),
        ]) {
          await tester.tap(find.byKey(const Key('dialog-sheet')));
          await tester.pumpAndSettle();
          expect(find.byKey(sheetKey), findsOneWidget);
          await close();
          await tester.pumpAndSettle();
          expect(find.byKey(sheetKey), findsNothing);
          expect(find.text('Dialog title'), findsOneWidget);
        }
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text('Dialog title'), findsNothing);
      },
    );
  });
  group('overlay anchor coordinates', () {
    testWidgets('trigger rectangle is relative to a nested navigator overlay', (
      tester,
    ) async {
      await pumpPirc(
        tester,
        Align(
          alignment: Alignment.topLeft,
          child: Padding(
            padding: const EdgeInsets.only(left: 40, top: 90),
            child: SizedBox(
              width: 300,
              height: 500,
              child: Navigator(
                onGenerateRoute: (settings) => MaterialPageRoute<void>(
                  settings: settings,
                  builder: (_) => Center(
                    child: SizedBox(
                      width: 180,
                      child: SelectHost<String>(
                        fieldKey: const Key('nested-field'),
                        options: colorOptions().take(3).toList(),
                        initialValue: 'blue',
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      final field = tester.getRect(find.byKey(const Key('nested-field')));
      await tester.tap(find.byKey(const Key('nested-field')));
      await tester.pumpAndSettle();
      final menu = tester.getRect(find.byKey(menuKey));
      expect(menu.left, closeTo(field.left, 0.5));
      expect(menu.top, closeTo(field.bottom + 4, 0.5));
      expect(menu.right, lessThanOrEqualTo(field.right + 20.5));
      expect(menu.bottom, lessThanOrEqualTo(90 + 500 - 8));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
    });

    testWidgets('trigger rectangle still anchors under a top banner offset', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(375, 812);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: PircTheme.of(Brightness.light),
          builder: (context, child) => PircMotionScope(
            preference: PircMotionPreference.reduced,
            child: Padding(
              padding: const EdgeInsets.only(top: 44),
              child: child!,
            ),
          ),
          home: Scaffold(
            body: Align(
              alignment: Alignment.topCenter,
              child: Padding(
                padding: const EdgeInsets.only(top: 12),
                child: SizedBox(
                  width: 220,
                  child: SelectHost<String>(
                    fieldKey: const Key('banner-field'),
                    options: colorOptions().take(3).toList(),
                    initialValue: 'blue',
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      final field = tester.getRect(find.byKey(const Key('banner-field')));
      await tester.tap(find.byKey(const Key('banner-field')));
      await tester.pumpAndSettle();
      final menu = tester.getRect(find.byKey(menuKey));
      expect(menu.left, closeTo(field.left, 0.5));
      expect(menu.top, closeTo(field.bottom + 4, 0.5));
      expect(menu.bottom, lessThanOrEqualTo(812 - 8));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
    });
  });

  group('constrained placement', () {
    testWidgets(
      'caps a tall menu inside the keyboard-safe bounds for a fixed low trigger',
      (tester) async {
        final picked = <String>[];
        await pumpPirc(
          tester,
          Stack(
            children: [
              Positioned(
                left: 16,
                top: 700,
                width: 300,
                child: SelectHost<String>(
                  fieldKey: const Key('low-field'),
                  options: colorOptions(withLong: true),
                  initialValue: 'blue',
                  onChanged: picked.add,
                ),
              ),
            ],
          ),
        );
        await tester.tap(find.byKey(const Key('low-field')));
        await tester.pumpAndSettle();
        expect(find.byKey(menuKey), findsOneWidget);

        tester.view.viewInsets = const FakeViewPadding(bottom: 660);
        await tester.pumpAndSettle();
        final menu = tester.getRect(find.byKey(menuKey));
        expect(menu.top, greaterThanOrEqualTo(8));
        expect(menu.bottom, lessThanOrEqualTo(812 - 660 - 8));
        expect(menu.height, lessThanOrEqualTo(812 - 660 - 16));
        expect(menu.height, greaterThan(0));

        final scrollable = find.descendant(
          of: find.byKey(menuKey),
          matching: find.byType(Scrollable),
        );
        expect(scrollable, findsWidgets);
        expect(
          tester
              .state<ScrollableState>(scrollable.first)
              .position
              .maxScrollExtent,
          greaterThan(0),
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.byKey(menuKey), findsNothing);
        expect(picked, isEmpty);

        tester.view.viewInsets = FakeViewPadding.zero;
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('low-field')));
        await tester.pumpAndSettle();
        tester.view.viewInsets = const FakeViewPadding(bottom: 660);
        await tester.pumpAndSettle();
        final reopened = tester.getRect(find.byKey(menuKey));
        expect(reopened.top, greaterThanOrEqualTo(8));
        expect(reopened.bottom, lessThanOrEqualTo(812 - 660 - 8));

        final reopenedScroll = find
            .descendant(
              of: find.byKey(menuKey),
              matching: find.byType(Scrollable),
            )
            .first;
        await tester.scrollUntilVisible(
          find.text('Violet').last,
          60,
          scrollable: reopenedScroll,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Violet').last);
        await tester.pumpAndSettle();
        expect(picked, ['violet']);
        expect(find.byKey(menuKey), findsNothing);
      },
    );

    testWidgets(
      'keeps menu actions and barrier cancel accessible when the window shrinks below a fixed low trigger',
      (tester) async {
        final picked = <String>[];
        Widget body() => Stack(
          children: [
            Positioned(
              left: 16,
              top: 700,
              width: 300,
              child: SelectHost<String>(
                fieldKey: const Key('low-field'),
                options: colorOptions(withLong: true),
                initialValue: 'blue',
                onChanged: picked.add,
              ),
            ),
          ],
        );
        await pumpPirc(tester, body());
        await tester.tap(find.byKey(const Key('low-field')));
        await tester.pumpAndSettle();

        tester.view.physicalSize = const Size(375, 180);
        await tester.pumpAndSettle();
        final menu = tester.getRect(find.byKey(menuKey));
        expect(menu.top, greaterThanOrEqualTo(8));
        expect(menu.bottom, lessThanOrEqualTo(180 - 8));
        expect(menu.height, lessThanOrEqualTo(180 - 16));
        expect(menu.height, greaterThan(0));
        expect(menu.left, greaterThanOrEqualTo(8));
        expect(menu.right, lessThanOrEqualTo(375 - 8));

        // The barrier still covers the window outside the clamped menu.
        await tester.tapAt(const Offset(365, 100));
        await tester.pumpAndSettle();
        expect(find.byKey(menuKey), findsNothing);
        expect(picked, isEmpty);

        tester.view.physicalSize = const Size(375, 812);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('low-field')));
        await tester.pumpAndSettle();
        tester.view.physicalSize = const Size(375, 180);
        await tester.pumpAndSettle();
        final reopened = tester.getRect(find.byKey(menuKey));
        expect(reopened.top, greaterThanOrEqualTo(8));
        expect(reopened.bottom, lessThanOrEqualTo(180 - 8));

        final scrollable = find
            .descendant(
              of: find.byKey(menuKey),
              matching: find.byType(Scrollable),
            )
            .first;
        expect(
          tester.state<ScrollableState>(scrollable).position.maxScrollExtent,
          greaterThan(0),
        );
        await tester.scrollUntilVisible(
          find.text('Violet').last,
          60,
          scrollable: scrollable,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Violet').last);
        await tester.pumpAndSettle();
        expect(picked, ['violet']);
        expect(find.byKey(menuKey), findsNothing);
      },
    );

    testWidgets(
      'falls back inside the safe bounds for a stale anchor after the trigger is removed and the window shrinks',
      (tester) async {
        late StateSetter update;
        var show = true;
        final picked = <String>[];
        await pumpPirc(
          tester,
          StatefulBuilder(
            builder: (context, setState) {
              update = setState;
              return Stack(
                children: [
                  if (show)
                    Positioned(
                      left: 16,
                      top: 700,
                      width: 300,
                      child: SelectHost<String>(
                        fieldKey: const Key('low-field'),
                        options: colorOptions(withLong: true),
                        initialValue: 'blue',
                        onChanged: picked.add,
                      ),
                    ),
                ],
              );
            },
          ),
        );
        await tester.tap(find.byKey(const Key('low-field')));
        await tester.pumpAndSettle();
        update(() => show = false);
        await tester.pump();
        expect(find.byKey(const Key('low-field')), findsNothing);
        expect(find.byKey(menuKey), findsOneWidget);

        tester.view.physicalSize = const Size(375, 160);
        await tester.pumpAndSettle();
        final menu = tester.getRect(find.byKey(menuKey));
        expect(menu.top, greaterThanOrEqualTo(8));
        expect(menu.bottom, lessThanOrEqualTo(160 - 8));
        expect(menu.height, lessThanOrEqualTo(160 - 16));
        expect(menu.height, greaterThan(0));
        expect(menu.left, greaterThanOrEqualTo(8));
        expect(menu.right, lessThanOrEqualTo(375 - 8));
        final scrollable = find
            .descendant(
              of: find.byKey(menuKey),
              matching: find.byType(Scrollable),
            )
            .first;
        expect(
          tester.state<ScrollableState>(scrollable).position.maxScrollExtent,
          greaterThan(0),
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.byKey(menuKey), findsNothing);
        expect(picked, isEmpty);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('remeasures a moved trigger when the window resizes', (
      tester,
    ) async {
      await pumpPirc(
        tester,
        Center(
          child: SizedBox(
            width: 220,
            child: SelectHost<String>(
              fieldKey: const Key('field'),
              options: colorOptions().take(3).toList(),
              initialValue: 'blue',
            ),
          ),
        ),
        size: const Size(800, 700),
      );
      await tester.tap(find.byKey(const Key('field')));
      await tester.pumpAndSettle();
      final beforeField = tester.getRect(find.byKey(const Key('field')));
      final beforeMenu = tester.getRect(find.byKey(menuKey));
      expect(beforeMenu.left, closeTo(beforeField.left, 0.5));
      expect(beforeMenu.top, closeTo(beforeField.bottom + 4, 0.5));

      tester.view.physicalSize = const Size(375, 500);
      await tester.pumpAndSettle();
      final movedField = tester.getRect(find.byKey(const Key('field')));
      final movedMenu = tester.getRect(find.byKey(menuKey));
      expect(movedField.left, isNot(closeTo(beforeField.left, 1)));
      expect(movedField.top, isNot(closeTo(beforeField.top, 1)));
      expect(movedMenu.left, closeTo(movedField.left, 0.5));
      expect(movedMenu.top, closeTo(movedField.bottom + 4, 0.5));
      expect(movedMenu.right, lessThanOrEqualTo(375 - 8));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
    });
  });
}
