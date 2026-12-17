import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/select_menu_fixtures.dart';

void main() {
  group('PircSelectSheet', () {
    testWidgets('opens with current option visible, title, handle and check', (
      tester,
    ) async {
      PircSelectResult<int>? result;
      await pumpPirc(
        tester,
        Center(
          child: Builder(
            builder: (context) => FilledButton(
              key: const Key('open-sheet'),
              onPressed: () async {
                result = await showPircSelectSheet<int>(
                  context,
                  options: numberOptions(30, selected: 27),
                  value: 27,
                  title:
                      'Pick a model for this pot with a long title that wraps on a narrow phone screen',
                  closeLabel: 'Close',
                );
              },
              child: const Text('Open sheet'),
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const Key('open-sheet')));
      await tester.pumpAndSettle();
      expect(find.byKey(sheetKey), findsOneWidget);
      final sheet = tester.getRect(find.byKey(sheetKey));
      expect(sheet.width, 375);
      expect(sheet.height, lessThanOrEqualTo(812 * 0.86));
      expect(opacityAncestor(tester, find.byKey(sheetKey)), 1);
      expect(find.textContaining('Pick a model'), findsOneWidget);
      expect(
        tester
            .widget<Text>(find.textContaining('Pick a model'))
            .style
            ?.fontSize,
        20,
      );
      expect(find.byIcon(LucideIcons.check), findsOneWidget);
      expect(find.byTooltip('Close'), findsOneWidget);
      final selected = find.textContaining('Option 27 with a very long label');
      expect(selected, findsOneWidget);
      final selectedRect = tester.getRect(selected);
      expect(selectedRect.top, greaterThanOrEqualTo(sheet.top));
      expect(selectedRect.bottom, lessThanOrEqualTo(sheet.bottom));
      final row = find.ancestor(
        of: selected,
        matching: find.byType(PircOptionRow),
      );
      expect(tester.widget<PircOptionRow>(row).selected, isTrue);
      expect(tester.getSize(row).height, greaterThan(48));
      await tester.tap(find.text('Option 28').last);
      await tester.pumpAndSettle();
      expect(result, isA<PircSelected<int>>());
      expect((result! as PircSelected<int>).value, 28);
      expect(find.byKey(sheetKey), findsNothing);
    });

    testWidgets(
      'close, scrim, Esc and Back cancel; nullable null is selected',
      (tester) async {
        PircSelectResult<String?>? result;
        await pumpPirc(
          tester,
          Center(
            child: Builder(
              builder: (context) => Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  FilledButton(
                    key: const Key('open-sheet'),
                    onPressed: () async {
                      result = await showPircSelectSheet<String?>(
                        context,
                        options: const [
                          PircSelectOption<String?>(
                            value: null,
                            label: 'Use default',
                          ),
                          PircSelectOption<String?>(value: 'ink', label: 'Ink'),
                        ],
                        value: 'ink',
                        title: 'Pick an accent',
                        closeLabel: 'Close sheet',
                      );
                    },
                    child: const Text('Open sheet'),
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.tap(find.byKey(const Key('open-sheet')));
        await tester.pumpAndSettle();
        expect(find.byKey(sheetKey), findsOneWidget);
        await tester.tap(find.byTooltip('Close sheet'));
        await tester.pumpAndSettle();
        expect(result, isA<PircCancelled<String?>>());
        expect(find.byKey(sheetKey), findsNothing);

        await tester.tap(find.byKey(const Key('open-sheet')));
        await tester.pumpAndSettle();
        await tester.tapAt(const Offset(180, 30));
        await tester.pumpAndSettle();
        expect(result, isA<PircCancelled<String?>>());
        expect(find.byKey(sheetKey), findsNothing);

        await tester.tap(find.byKey(const Key('open-sheet')));
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(result, isA<PircCancelled<String?>>());
        expect(find.byKey(sheetKey), findsNothing);

        await tester.tap(find.byKey(const Key('open-sheet')));
        await tester.pumpAndSettle();
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(result, isA<PircCancelled<String?>>());
        expect(find.byKey(sheetKey), findsNothing);

        await tester.tap(find.byKey(const Key('open-sheet')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Use default').last);
        await tester.pumpAndSettle();
        expect(result, isA<PircSelected<String?>>());
        final selected = result! as PircSelected<String?>;
        expect(selected.value, isNull);
        expect(selected.isSelected, isTrue);
        expect(result!.isCancelled, isFalse);
      },
    );

    testWidgets(
      'narrow long list uses the sheet; short list and desktop use the menu',
      (tester) async {
        Future<void> openAndExpect(bool sheet) async {
          await tester.tap(find.byKey(const Key('field')));
          await tester.pumpAndSettle();
          expect(find.byKey(sheetKey), sheet ? findsOneWidget : findsNothing);
          expect(find.byKey(menuKey), sheet ? findsNothing : findsOneWidget);
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();
        }

        await pumpPirc(
          tester,
          Center(
            child: SelectHost<int>(
              fieldKey: const Key('field'),
              options: numberOptions(10, selected: 1),
              initialValue: 1,
            ),
          ),
          size: const Size(375, 812),
        );
        await openAndExpect(true);

        await pumpPirc(
          tester,
          Center(
            child: SelectHost<int>(
              fieldKey: const Key('field'),
              options: numberOptions(4, selected: 1),
              initialValue: 1,
            ),
          ),
          size: const Size(375, 812),
        );
        await openAndExpect(false);

        await pumpPirc(
          tester,
          Center(
            child: SelectHost<int>(
              fieldKey: const Key('field'),
              options: numberOptions(10, selected: 1),
              initialValue: 1,
            ),
          ),
          size: const Size(700, 812),
        );
        await openAndExpect(false);

        await pumpPirc(
          tester,
          Center(
            child: SelectHost<int>(
              fieldKey: const Key('field'),
              options: numberOptions(2, selected: 1),
              initialValue: 1,
              presentation: PircSelectPresentation.sheet,
            ),
          ),
          size: const Size(700, 812),
        );
        await openAndExpect(true);
      },
    );

    testWidgets(
      'keyboard traversal skips disabled in the sheet and selects once',
      (tester) async {
        PircSelectResult<int>? result;
        await pumpPirc(
          tester,
          Center(
            child: Builder(
              builder: (context) => FilledButton(
                key: const Key('open-sheet'),
                onPressed: () async {
                  result = await showPircSelectSheet<int>(
                    context,
                    options: numberOptions(6, selected: 2),
                    value: 2,
                    title: 'Numbers',
                  );
                },
                child: const Text('Open sheet'),
              ),
            ),
          ),
        );
        await tester.tap(find.byKey(const Key('open-sheet')));
        await tester.pumpAndSettle();
        expect(FocusManager.instance.primaryFocus?.debugLabel, 'pirc-option-2');
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        expect(FocusManager.instance.primaryFocus?.debugLabel, 'pirc-option-4');
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        expect(FocusManager.instance.primaryFocus?.debugLabel, 'pirc-option-5');
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(result, isA<PircSelected<int>>());
        expect((result! as PircSelected<int>).value, 5);
      },
    );

    testWidgets('respects safe area and keyboard inset', (tester) async {
      await pumpPirc(
        tester,
        Center(
          child: Builder(
            builder: (context) => FilledButton(
              key: const Key('open-sheet'),
              onPressed: () => showPircSelectSheet<int>(
                context,
                options: numberOptions(12, selected: 8),
                value: 8,
                title: 'Long list',
              ),
              child: const Text('Open sheet'),
            ),
          ),
        ),
        padding: const EdgeInsets.fromLTRB(0, 44, 0, 34),
      );
      await tester.tap(find.byKey(const Key('open-sheet')));
      await tester.pumpAndSettle();
      final sheet = tester.getRect(find.byKey(sheetKey));
      expect(sheet.bottom, 812);
      final close = tester.getRect(find.byTooltip('Close'));
      expect(close.top, greaterThanOrEqualTo(44));
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pumpAndSettle();
      final lifted = tester.getRect(find.byKey(sheetKey));
      expect(lifted.bottom, lessThanOrEqualTo(812 - 300));
      expect(lifted.height, lessThanOrEqualTo((812 - 300) * 0.86 + 0.01));
      expect(
        tester.getRect(find.textContaining('Option 8')).bottom,
        lessThanOrEqualTo(lifted.bottom),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byKey(sheetKey), findsNothing);
    });
  });
  group('PircSelectSheet embedding, focus and resize', () {
    testWidgets(
      'draws one handle in the custom route and none inside a themed Material sheet',
      (tester) async {
        await pumpPirc(
          tester,
          Center(
            child: Builder(
              builder: (context) => Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  FilledButton(
                    key: const Key('open-custom'),
                    onPressed: () => showPircSelectSheet<String>(
                      context,
                      title: 'Custom',
                      options: colorOptions(),
                      value: 'blue',
                    ),
                    child: const Text('Custom'),
                  ),
                  FilledButton(
                    key: const Key('open-material'),
                    onPressed: () => showModalBottomSheet<void>(
                      context: context,
                      builder: (sheetContext) => PircSelectSheet<String>(
                        title: 'Material',
                        options: colorOptions(),
                        value: 'blue',
                        onSelected: (_) => Navigator.of(sheetContext).pop(),
                        onCancel: () => Navigator.of(sheetContext).pop(),
                      ),
                    ),
                    child: const Text('Material'),
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.tap(find.byKey(const Key('open-custom')));
        await tester.pumpAndSettle();
        expect(find.byKey(sheetHandleKey), findsOneWidget);
        expect(tester.getSize(find.byKey(sheetHandleKey)), const Size(36, 5));
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('open-material')));
        await tester.pumpAndSettle();
        expect(find.byKey(sheetKey), findsOneWidget);
        expect(find.byKey(sheetHandleKey), findsNothing);
        expect(find.byType(BottomSheet), findsOneWidget);
        await tester.tap(find.text('Red').last);
        await tester.pumpAndSettle();
        expect(find.byKey(sheetKey), findsNothing);
      },
    );

    testWidgets('field narrow long-list sheet returns focus to the trigger', (
      tester,
    ) async {
      final focus = FocusNode(debugLabel: 'field');
      addTearDown(focus.dispose);
      final picked = <int>[];
      await pumpPirc(
        tester,
        Center(
          child: SelectHost<int>(
            fieldKey: const Key('field'),
            options: numberOptions(10, selected: 1),
            initialValue: 1,
            focusNode: focus,
            onChanged: picked.add,
          ),
        ),
      );
      await tester.tap(find.byKey(const Key('field')));
      await tester.pumpAndSettle();
      expect(find.byKey(sheetKey), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byKey(sheetKey), findsNothing);
      expect(picked, isEmpty);
      expect(focus.hasFocus, isTrue);
    });

    testWidgets(
      'sheet keeps the selected option visible when resized while open',
      (tester) async {
        PircSelectResult<int>? result;
        await pumpPirc(
          tester,
          Center(
            child: Builder(
              builder: (context) => FilledButton(
                key: const Key('open'),
                onPressed: () async {
                  result = await showPircSelectSheet<int>(
                    context,
                    title: 'Options',
                    options: numberOptions(24, selected: 16),
                    value: 16,
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        );
        await tester.tap(find.byKey(const Key('open')));
        await tester.pumpAndSettle();
        tester.view.physicalSize = const Size(700, 600);
        await tester.pumpAndSettle();
        final resized = tester.getRect(find.byKey(sheetKey));
        expect(resized.bottom, lessThanOrEqualTo(600));
        expect(resized.top, greaterThanOrEqualTo(0));
        expect(resized.width, 700);
        final selected = find.descendant(
          of: find.byKey(sheetKey),
          matching: find.textContaining('Option 16 with a very long label'),
        );
        expect(selected, findsOneWidget);
        final selectedRect = tester.getRect(selected);
        expect(selectedRect.top, greaterThanOrEqualTo(resized.top));
        expect(selectedRect.bottom, lessThanOrEqualTo(resized.bottom));
        await tester.tap(selected.last);
        await tester.pumpAndSettle();
        expect(result, isA<PircSelected<int>>());
        expect((result! as PircSelected<int>).value, 16);
        expect(find.byKey(sheetKey), findsNothing);
      },
    );
  });
}
