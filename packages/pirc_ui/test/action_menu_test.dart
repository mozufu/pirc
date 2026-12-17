import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/select_menu_fixtures.dart';

void main() {
  group('PircActionMenu', () {
    List<PircSelectOption<String>> actions() => const [
      PircSelectOption(value: 'copy', label: 'Copy', icon: LucideIcons.copy),
      PircSelectOption(
        value: 'archive',
        label: 'Archive',
        icon: LucideIcons.archive,
        enabled: false,
      ),
      PircSelectOption(
        value: 'remove',
        label: 'Remove',
        icon: LucideIcons.trash2,
        danger: true,
        dividerBefore: true,
      ),
    ];

    testWidgets(
      'selected check, danger, divider, disabled and selection once',
      (tester) async {
        final focus = FocusNode(debugLabel: 'action-trigger');
        addTearDown(focus.dispose);
        final picked = <String>[];
        await pumpPirc(
          tester,
          Center(
            child: PircActionMenu<String>(
              key: const Key('actions'),
              tooltip: 'More actions',
              focusNode: focus,
              value: 'copy',
              selectionGroup: true,
              items: actions(),
              onSelected: picked.add,
            ),
          ),
        );
        expect(find.byTooltip('More actions'), findsOneWidget);
        final trigger = tester.getRect(find.byKey(const Key('actions')));
        expect(trigger.width, greaterThanOrEqualTo(44));
        expect(trigger.height, greaterThanOrEqualTo(44));
        await tester.tap(find.byKey(const Key('actions')));
        await tester.pumpAndSettle();
        expect(find.byKey(menuKey), findsOneWidget);
        expect(find.byIcon(LucideIcons.copy), findsOneWidget);
        expect(find.byIcon(LucideIcons.trash2), findsOneWidget);
        expect(find.byIcon(LucideIcons.check), findsOneWidget);
        expect(find.byType(PircMenuDivider), findsOneWidget);
        final light = PircTheme.colors(Brightness.light);
        expect(
          tester.widget<Text>(find.text('Remove').last).style?.color,
          light['status.danger'],
        );
        await tester.tap(find.text('Archive').last);
        await tester.pump();
        expect(picked, isEmpty);
        expect(find.byKey(menuKey), findsOneWidget);
        await tester.tap(find.text('Remove').last);
        await tester.pumpAndSettle();
        expect(picked, ['remove']);
        expect(find.byKey(menuKey), findsNothing);
        expect(focus.hasFocus, isTrue);
      },
    );

    testWidgets(
      'keyboard traversal skips disabled, shows focus ring, selects once and restores focus',
      (tester) async {
        final focus = FocusNode(debugLabel: 'action-trigger');
        addTearDown(focus.dispose);
        final picked = <String>[];
        await pumpPirc(
          tester,
          Center(
            child: PircActionMenu<String>(
              key: const Key('actions'),
              tooltip: 'More actions',
              focusNode: focus,
              value: 'copy',
              items: actions(),
              onSelected: picked.add,
            ),
          ),
        );
        focus.requestFocus();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(find.byKey(menuKey), findsOneWidget);
        expect(FocusManager.instance.primaryFocus?.debugLabel, 'pirc-option-0');
        final light = PircTheme.colors(Brightness.light);
        expect(focusedRowBorderColor(tester, 'Copy'), light['accent.default']);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        expect(FocusManager.instance.primaryFocus?.debugLabel, 'pirc-option-2');
        expect(
          focusedRowBorderColor(tester, 'Remove'),
          light['accent.default'],
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(picked, ['remove']);
        expect(find.byKey(menuKey), findsNothing);
        expect(focus.hasFocus, isTrue);
      },
    );

    testWidgets('Esc, Back, outside tap and a point anchor', (tester) async {
      final focus = FocusNode(debugLabel: 'action-trigger');
      addTearDown(focus.dispose);
      final picked = <String>[];
      await pumpPirc(
        tester,
        Center(
          child: PircActionMenu<String>(
            key: const Key('actions'),
            tooltip: 'More actions',
            focusNode: focus,
            value: 'copy',
            items: actions(),
            onSelected: picked.add,
          ),
        ),
      );
      focus.requestFocus();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byKey(menuKey), findsNothing);
      expect(picked, isEmpty);
      expect(focus.hasFocus, isTrue);

      await tester.tap(find.byKey(const Key('actions')));
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byKey(menuKey), findsNothing);
      expect(picked, isEmpty);
      expect(focus.hasFocus, isTrue);

      await tester.tap(find.byKey(const Key('actions')));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(20, 20));
      await tester.pumpAndSettle();
      expect(find.byKey(menuKey), findsNothing);
      expect(picked, isEmpty);
      expect(focus.hasFocus, isTrue);

      String? nullableResult;
      PircSelectResult<String?>? result;
      await pumpPirc(
        tester,
        Center(
          child: Builder(
            builder: (context) => FilledButton(
              key: const Key('open-point'),
              onPressed: () async {
                result = await showPircActionMenu<String?>(
                  context,
                  items: const [
                    PircSelectOption<String?>(
                      value: null,
                      label: 'Use default',
                    ),
                    PircSelectOption<String?>(value: 'one', label: 'One'),
                  ],
                  anchorPoint: const Offset(370, 800),
                );
                nullableResult = result is PircSelected<String?>
                    ? (result! as PircSelected<String?>).value
                    : 'cancelled';
              },
              child: const Text('Open point'),
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const Key('open-point')));
      await tester.pumpAndSettle();
      final menu = tester.getRect(find.byKey(menuKey));
      expect(menu.right, lessThanOrEqualTo(375 - 8));
      expect(menu.bottom, lessThanOrEqualTo(812 - 8));
      await tester.tap(find.text('Use default').last);
      await tester.pumpAndSettle();
      expect(result, isA<PircSelected<String?>>());
      expect(nullableResult, isNull);
      expect(result!.isSelected, isTrue);
    });

    testWidgets('disabled action menu does not open', (tester) async {
      var called = 0;
      await pumpPirc(
        tester,
        Center(
          child: PircActionMenu<String>(
            key: const Key('disabled-actions'),
            tooltip: 'Disabled actions',
            enabled: false,
            items: actions(),
            onSelected: (_) => called++,
          ),
        ),
      );
      await tester.tap(find.byKey(const Key('disabled-actions')));
      await tester.pumpAndSettle();
      expect(find.byKey(menuKey), findsNothing);
      expect(called, 0);
    });

    testWidgets('forwards the barrier label of a field and an action menu', (
      tester,
    ) async {
      await pumpPirc(
        tester,
        Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              PircSelectField<String>(
                key: const Key('field'),
                options: colorOptions(),
                value: 'blue',
                onChanged: (_) {},
                barrierLabel: 'Close field',
              ),
              PircActionMenu<String>(
                key: const Key('actions'),
                tooltip: 'Actions',
                barrierLabel: 'Close actions',
                items: actions(),
                onSelected: (_) {},
              ),
            ],
          ),
        ),
      );
      List<String> barrierLabels() => tester
          .widgetList<ModalBarrier>(find.byType(ModalBarrier))
          .map((barrier) => barrier.semanticsLabel)
          .whereType<String>()
          .toList();
      await tester.tap(find.byKey(const Key('field')));
      await tester.pumpAndSettle();
      expect(barrierLabels(), contains('Close field'));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('actions')));
      await tester.pumpAndSettle();
      expect(barrierLabels(), contains('Close actions'));
    });
  });

  group('PanelTabs', () {
    testWidgets(
      'overflow menu keeps the selected tab and uses the shared menu',
      (tester) async {
        await pumpPirc(tester, const TabsHost());
        expect(find.text('Context'), findsOneWidget);
        expect(find.byTooltip('More'), findsOneWidget);
        await tester.tap(find.byTooltip('More'));
        await tester.pumpAndSettle();
        expect(find.byKey(menuKey), findsOneWidget);
        expect(find.text('Context'), findsNWidgets(2));
        final check = find.byIcon(LucideIcons.check);
        expect(check, findsOneWidget);
        final checkedRow = find.ancestor(
          of: find.text('Context').last,
          matching: find.byType(PircOptionRow),
        );
        expect(tester.widget<PircOptionRow>(checkedRow).selected, isTrue);
        await tester.tap(find.text('Checkpoints').last);
        await tester.pumpAndSettle();
        expect(find.byKey(menuKey), findsNothing);
        expect(find.text('Checkpoints'), findsOneWidget);
        expect(find.text('Context'), findsNothing);
        await tester.tap(find.byTooltip('More'));
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<PircOptionRow>(
                find.ancestor(
                  of: find.text('Checkpoints').last,
                  matching: find.byType(PircOptionRow),
                ),
              )
              .selected,
          isTrue,
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.byKey(menuKey), findsNothing);
        await tester.tap(find.text('Files').last);
        await tester.pumpAndSettle();
        expect(find.text('More'), findsOneWidget);
        expect(find.text('Checkpoints'), findsNothing);
      },
    );
  });
  group('PircActionMenu sheet and resize', () {
    testWidgets(
      'narrow long list uses selection sheet, narrow short and wide long use menu',
      (tester) async {
        final picked = <int>[];
        await pumpPirc(
          tester,
          Center(
            child: PircActionMenu<int>(
              key: const Key('actions'),
              tooltip: 'Actions',
              value: 1,
              items: numberOptions(10, selected: 1),
              onSelected: picked.add,
            ),
          ),
          size: const Size(375, 812),
        );
        await tester.tap(find.byKey(const Key('actions')));
        await tester.pumpAndSettle();
        expect(find.byKey(sheetKey), findsOneWidget);
        expect(find.byKey(menuKey), findsNothing);
        expect(find.byKey(sheetHandleKey), findsOneWidget);
        await tester.tap(find.text('Option 2').last);
        await tester.pumpAndSettle();
        expect(picked, [2]);
        expect(find.byKey(sheetKey), findsNothing);

        await pumpPirc(
          tester,
          Center(
            child: PircActionMenu<int>(
              key: const Key('actions'),
              tooltip: 'Actions',
              items: numberOptions(3, selected: 1),
              onSelected: picked.add,
            ),
          ),
          size: const Size(375, 812),
        );
        await tester.tap(find.byKey(const Key('actions')));
        await tester.pumpAndSettle();
        expect(find.byKey(menuKey), findsOneWidget);
        expect(find.byKey(sheetKey), findsNothing);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();

        await pumpPirc(
          tester,
          Center(
            child: PircActionMenu<int>(
              key: const Key('actions'),
              tooltip: 'Actions',
              value: 1,
              items: numberOptions(10, selected: 1),
              onSelected: picked.add,
            ),
          ),
          size: const Size(700, 812),
        );
        await tester.tap(find.byKey(const Key('actions')));
        await tester.pumpAndSettle();
        expect(find.byKey(menuKey), findsOneWidget);
        expect(find.byKey(sheetKey), findsNothing);
      },
    );

    testWidgets(
      'programmatic action menu long list uses sheet on narrow and returns typed result',
      (tester) async {
        PircSelectResult<int>? result;
        await pumpPirc(
          tester,
          Builder(
            builder: (context) => Center(
              child: FilledButton(
                key: const Key('open'),
                onPressed: () async {
                  result = await showPircActionMenu<int>(
                    context,
                    items: numberOptions(10, selected: 1),
                    value: 1,
                    anchorPoint: const Offset(200, 300),
                    semanticLabel: 'Pick a number',
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        );
        await tester.tap(find.byKey(const Key('open')));
        await tester.pumpAndSettle();
        expect(find.byKey(sheetKey), findsOneWidget);
        await tester.tap(find.text('Option 2').last);
        await tester.pumpAndSettle();
        expect(result, isA<PircSelected<int>>());
        expect((result! as PircSelected<int>).value, 2);
      },
    );

    testWidgets(
      'repositions while open on resize and keeps the current item usable',
      (tester) async {
        final picked = <int>[];
        await pumpPirc(
          tester,
          Center(
            child: PircActionMenu<int>(
              key: const Key('actions'),
              tooltip: 'Actions',
              value: 1,
              items: numberOptions(10, selected: 1),
              onSelected: picked.add,
            ),
          ),
          size: const Size(800, 700),
        );
        await tester.tap(find.byKey(const Key('actions')));
        await tester.pumpAndSettle();
        expect(find.byKey(menuKey), findsOneWidget);
        tester.view.physicalSize = const Size(375, 812);
        await tester.pumpAndSettle();
        final resized = tester.getRect(find.byKey(menuKey));
        expect(resized.left, greaterThanOrEqualTo(8));
        expect(resized.right, lessThanOrEqualTo(375 - 8));
        expect(resized.top, greaterThanOrEqualTo(8));
        expect(resized.bottom, lessThanOrEqualTo(812 - 8));
        expect(find.byKey(menuKey), findsOneWidget);
        final current = find.descendant(
          of: find.byKey(menuKey),
          matching: find.textContaining('Option 1 with a very long label'),
        );
        expect(current, findsOneWidget);
        final currentRect = tester.getRect(current);
        expect(currentRect.top, greaterThanOrEqualTo(resized.top));
        expect(currentRect.bottom, lessThanOrEqualTo(resized.bottom));
        await tester.tap(current);
        await tester.pumpAndSettle();
        expect(picked, [1]);

        await pumpPirc(
          tester,
          Center(
            child: PircActionMenu<int>(
              key: const Key('actions'),
              tooltip: 'Actions',
              value: 1,
              items: numberOptions(10, selected: 1),
              onSelected: picked.add,
            ),
          ),
          size: const Size(375, 812),
        );
        await tester.tap(find.byKey(const Key('actions')));
        await tester.pumpAndSettle();
        expect(find.byKey(sheetKey), findsOneWidget);
        tester.view.physicalSize = const Size(800, 700);
        await tester.pumpAndSettle();
        final sheet = tester.getRect(find.byKey(sheetKey));
        expect(sheet.bottom, lessThanOrEqualTo(700));
        expect(
          find.text(
            'Option 1 with a very long label that wraps in a narrow row and stays readable',
          ),
          findsWidgets,
        );
        final selectedRow = find.ancestor(
          of: find.descendant(
            of: find.byKey(sheetKey),
            matching: find.textContaining('Option 1 with a very long label'),
          ),
          matching: find.byType(PircOptionRow),
        );
        expect(selectedRow, findsOneWidget);
        final selectedRect = tester.getRect(selectedRow);
        expect(selectedRect.top, greaterThanOrEqualTo(sheet.top));
        expect(selectedRect.bottom, lessThanOrEqualTo(sheet.bottom));
        await tester.tap(find.text('Option 2').last);
        await tester.pumpAndSettle();
        expect(picked, [1, 2]);
      },
    );
  });
}
