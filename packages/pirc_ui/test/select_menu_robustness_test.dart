import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/select_menu_fixtures.dart';

void main() {
  group('stale selection guards', () {
    testWidgets(
      'field ignores an option removed or disabled while the menu is open',
      (tester) async {
        late StateSetter update;
        var options = colorOptions();
        var enabled = true;
        final picked = <String>[];
        await pumpPirc(
          tester,
          StatefulBuilder(
            builder: (context, setState) {
              update = setState;
              return Center(
                child: SelectHost<String>(
                  fieldKey: const Key('field'),
                  options: options,
                  initialValue: 'blue',
                  enabled: enabled,
                  onChanged: picked.add,
                ),
              );
            },
          ),
        );
        await tester.tap(find.byKey(const Key('field')));
        await tester.pumpAndSettle();
        update(() {
          options = [
            for (final option in colorOptions())
              if (option.value != 'blue') option,
          ];
        });
        await tester.pump();
        await tester.tap(find.text('Blue').last);
        await tester.pump();
        expect(picked, isEmpty);
        expect(find.byKey(menuKey), findsOneWidget);
        await tester.tap(find.text('Green').last);
        await tester.pumpAndSettle();
        expect(picked, ['green']);

        update(() {
          options = colorOptions();
        });
        await tester.pump();
        await tester.tap(find.byKey(const Key('field')));
        await tester.pumpAndSettle();
        update(() {
          options = [
            for (final option in colorOptions())
              if (option.value == 'blue')
                PircSelectOption(
                  value: option.value,
                  label: option.label,
                  subtitle: option.subtitle,
                  icon: option.icon,
                  enabled: false,
                )
              else
                option,
          ];
        });
        await tester.pump();
        await tester.tap(find.text('Blue').last);
        await tester.pump();
        expect(picked, ['green']);
        expect(find.byKey(menuKey), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();

        update(() {
          options = colorOptions();
          enabled = false;
        });
        await tester.pump();
        expect(find.byKey(menuKey), findsNothing);
        await tester.tap(find.byKey(const Key('field')), warnIfMissed: false);
        await tester.pumpAndSettle();
        expect(find.byKey(menuKey), findsNothing);
        expect(picked, ['green']);
      },
    );

    testWidgets(
      'action menu ignores stale items and a disabled or removed trigger',
      (tester) async {
        late StateSetter update;
        var items = const [
          PircSelectOption(value: 'alpha', label: 'Alpha'),
          PircSelectOption(value: 'beta', label: 'Beta'),
        ];
        var enabled = true;
        var show = true;
        final picked = <String>[];
        await pumpPirc(
          tester,
          StatefulBuilder(
            builder: (context, setState) {
              update = setState;
              if (!show) return const Center(child: Text('Removed'));
              return Center(
                child: PircActionMenu<String>(
                  key: const Key('actions'),
                  tooltip: 'Actions',
                  enabled: enabled,
                  items: items,
                  onSelected: picked.add,
                ),
              );
            },
          ),
        );
        await tester.tap(find.byKey(const Key('actions')));
        await tester.pumpAndSettle();
        update(() {
          items = const [
            PircSelectOption(value: 'alpha', label: 'Alpha'),
            PircSelectOption(value: 'beta', label: 'Beta', enabled: false),
          ];
        });
        await tester.pump();
        await tester.tap(find.text('Beta').last);
        await tester.pump();
        expect(picked, isEmpty);
        expect(find.byKey(menuKey), findsOneWidget);
        update(() {
          items = const [PircSelectOption(value: 'alpha', label: 'Alpha')];
        });
        await tester.pump();
        await tester.tap(find.text('Beta').last);
        await tester.pump();
        expect(picked, isEmpty);
        expect(find.byKey(menuKey), findsOneWidget);
        await tester.tap(find.text('Alpha').last);
        await tester.pumpAndSettle();
        expect(picked, ['alpha']);
        expect(find.byKey(menuKey), findsNothing);

        await tester.tap(find.byKey(const Key('actions')));
        await tester.pumpAndSettle();
        update(() => enabled = false);
        await tester.pump();
        await tester.tap(find.text('Alpha').last);
        await tester.pump();
        expect(picked, ['alpha']);
        expect(find.byKey(menuKey), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();

        update(() {
          enabled = true;
          items = const [PircSelectOption(value: 'alpha', label: 'Alpha')];
        });
        await tester.pump();
        await tester.tap(find.byKey(const Key('actions')));
        await tester.pumpAndSettle();
        update(() => show = false);
        await tester.pump();
        expect(find.byKey(const Key('actions')), findsNothing);
        await tester.tap(find.text('Alpha').last);
        await tester.pump();
        expect(picked, ['alpha']);
        expect(find.byKey(menuKey), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.byKey(menuKey), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'narrow long-list sheet applies the field guard when options change',
      (tester) async {
        late StateSetter update;
        var options = numberOptions(10, selected: 1);
        final picked = <int>[];
        await pumpPirc(
          tester,
          StatefulBuilder(
            builder: (context, setState) {
              update = setState;
              return Center(
                child: SelectHost<int>(
                  fieldKey: const Key('field'),
                  options: options,
                  initialValue: 1,
                  onChanged: picked.add,
                ),
              );
            },
          ),
        );
        await tester.tap(find.byKey(const Key('field')));
        await tester.pumpAndSettle();
        expect(find.byKey(sheetKey), findsOneWidget);
        update(() {
          options = [
            for (final option in numberOptions(10, selected: 1))
              if (option.value == 4)
                PircSelectOption(
                  value: option.value,
                  label: option.label,
                  subtitle: option.subtitle,
                  enabled: false,
                )
              else
                option,
          ];
        });
        await tester.pump();
        await tester.tap(find.text('Option 4').last);
        await tester.pump();
        expect(picked, isEmpty);
        expect(find.byKey(sheetKey), findsOneWidget);
        await tester.tap(find.text('Option 2').last);
        await tester.pumpAndSettle();
        expect(picked, [2]);
        expect(find.byKey(sheetKey), findsNothing);
      },
    );
  });

  group('disposal, duplicate activation and action timing', () {
    testWidgets('field disposes while open or while its selection exits', (
      tester,
    ) async {
      late StateSetter update;
      var show = true;
      final picked = <String>[];
      await pumpPirc(
        tester,
        StatefulBuilder(
          builder: (context, setState) {
            update = setState;
            if (!show) return const Center(child: Text('Removed'));
            return Center(
              child: SelectHost<String>(
                fieldKey: const Key('field'),
                options: colorOptions(),
                initialValue: 'blue',
                onChanged: picked.add,
              ),
            );
          },
        ),
      );
      await tester.tap(find.byKey(const Key('field')));
      await tester.pumpAndSettle();
      update(() => show = false);
      await tester.pump();
      await tester.tap(find.text('Blue').last);
      await tester.pump();
      expect(picked, isEmpty);
      expect(find.byKey(menuKey), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byKey(menuKey), findsNothing);
      expect(tester.takeException(), isNull);

      update(() => show = true);
      await tester.pump();
      update(() {
        // Rebuild with a fresh host that disposes itself in onChanged.
      });
      await tester.pump();
      await pumpPirc(
        tester,
        StatefulBuilder(
          builder: (context, setState) {
            update = setState;
            if (!show) return const Center(child: Text('Removed'));
            return Center(
              child: SelectHost<String>(
                fieldKey: const Key('field'),
                options: colorOptions(),
                initialValue: 'blue',
                onChanged: (value) {
                  picked.add(value);
                  setState(() => show = false);
                },
              ),
            );
          },
        ),
      );
      await tester.tap(find.byKey(const Key('field')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Green').last);
      await tester.pump();
      expect(picked, ['green']);
      await tester.pumpAndSettle();
      expect(find.byKey(menuKey), findsNothing);
      expect(find.text('Removed'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'selection fires once before exit animation and ignores exit taps',
      (tester) async {
        final picked = <String>[];
        final focus = FocusNode(debugLabel: 'field');
        addTearDown(focus.dispose);
        await pumpPirc(
          tester,
          Center(
            child: SelectHost<String>(
              fieldKey: const Key('field'),
              options: colorOptions(),
              initialValue: 'blue',
              focusNode: focus,
              onChanged: picked.add,
            ),
          ),
        );
        await tester.tap(find.byKey(const Key('field')));
        await tester.pumpAndSettle();
        final option = find.text('Green').last;
        await tester.tap(option);
        await tester.pump();
        expect(picked, ['green']);
        expect(find.byKey(menuKey), findsOneWidget);
        await tester.tap(option, warnIfMissed: false);
        await tester.pump();
        expect(picked, ['green']);
        await tester.pumpAndSettle();
        expect(find.byKey(menuKey), findsNothing);
        expect(focus.hasFocus, isTrue);
      },
    );

    testWidgets(
      'action menu callback runs before exit and can open the next sheet',
      (tester) async {
        final picked = <String>[];
        PircSelectResult<String>? nextResult;
        await pumpPirc(
          tester,
          Center(
            child: Builder(
              builder: (context) => PircActionMenu<String>(
                key: const Key('actions'),
                tooltip: 'Actions',
                items: actionOptions(),
                onSelected: (value) {
                  picked.add(value);
                  unawaited(
                    showPircSelectSheet<String>(
                      context,
                      title: 'Next sheet',
                      options: const [
                        PircSelectOption(value: 'x', label: 'X'),
                        PircSelectOption(value: 'y', label: 'Y'),
                      ],
                      value: 'x',
                    ).then((result) => nextResult = result),
                  );
                },
              ),
            ),
          ),
        );
        await tester.tap(find.byKey(const Key('actions')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Remove').last);
        await tester.pump();
        expect(picked, ['remove']);
        await tester.pumpAndSettle();
        expect(find.byKey(menuKey), findsNothing);
        expect(find.byKey(sheetKey), findsOneWidget);
        expect(find.text('Next sheet'), findsOneWidget);
        await tester.tap(find.text('Y').last);
        await tester.pumpAndSettle();
        expect(find.byKey(sheetKey), findsNothing);
        expect(nextResult, isA<PircSelected<String>>());
        expect((nextResult! as PircSelected<String>).value, 'y');
        expect(picked, ['remove']);
      },
    );

    testWidgets('sheet result completes as soon as an option is chosen', (
      tester,
    ) async {
      PircSelectResult<String>? result;
      await pumpPirc(
        tester,
        Center(
          child: Builder(
            builder: (context) => FilledButton(
              key: const Key('open'),
              onPressed: () async {
                result = await showPircSelectSheet<String>(
                  context,
                  title: 'Pick',
                  options: const [
                    PircSelectOption(value: 'a', label: 'A'),
                    PircSelectOption(value: 'b', label: 'B'),
                  ],
                  value: 'a',
                );
              },
              child: const Text('Open'),
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const Key('open')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('B').last);
      await tester.pump();
      expect(result, isA<PircSelected<String>>());
      expect((result! as PircSelected<String>).value, 'b');
      expect(find.byKey(sheetKey), findsOneWidget);
      await tester.tap(find.text('A').last, warnIfMissed: false);
      await tester.pump();
      expect((result! as PircSelected<String>).value, 'b');
      await tester.pumpAndSettle();
      expect(find.byKey(sheetKey), findsNothing);
    });
  });
}
