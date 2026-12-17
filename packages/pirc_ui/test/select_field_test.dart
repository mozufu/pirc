import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/select_menu_fixtures.dart';

void main() {
  group('PircSelectField', () {
    testWidgets('opens a long menu scrolled to the current option', (
      tester,
    ) async {
      await pumpPirc(
        tester,
        Center(
          child: SelectHost<int>(
            fieldKey: const Key('field'),
            options: numberOptions(14, selected: 12),
            initialValue: 12,
          ),
        ),
        size: const Size(375, 812),
      );
      await tester.tap(find.byKey(const Key('field')));
      await tester.pumpAndSettle();
      expect(find.byKey(sheetKey), findsOneWidget);
      await tester.tapAt(const Offset(180, 20));
      await tester.pumpAndSettle();
      await pumpPirc(
        tester,
        Center(
          child: SelectHost<int>(
            fieldKey: const Key('field'),
            options: numberOptions(14, selected: 12),
            initialValue: 12,
          ),
        ),
        size: const Size(700, 812),
      );
      await tester.tap(find.byKey(const Key('field')));
      await tester.pumpAndSettle();
      final menu = tester.getRect(find.byKey(menuKey));
      expect(menu.height, lessThanOrEqualTo(336));
      final selected = find.descendant(
        of: find.byKey(menuKey),
        matching: find.textContaining('Option 12 with a very long label'),
      );
      expect(selected, findsOneWidget);
      final selectedRect = tester.getRect(selected);
      expect(selectedRect.top, greaterThanOrEqualTo(menu.top));
      expect(selectedRect.bottom, lessThanOrEqualTo(menu.bottom));
      expect(
        tester
            .widget<PircOptionRow>(
              find.ancestor(of: selected, matching: find.byType(PircOptionRow)),
            )
            .selected,
        isTrue,
      );
    });

    testWidgets(
      'disabled field and disabled option do nothing; cancel restores focus',
      (tester) async {
        final focus = FocusNode(debugLabel: 'field-focus');
        addTearDown(focus.dispose);
        final picked = <String>[];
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
        await tester.tap(find.text('Amber').last);
        await tester.pump();
        expect(picked, isEmpty);
        expect(find.byKey(menuKey), findsOneWidget);
        await tester.tapAt(const Offset(180, 80));
        await tester.pumpAndSettle();
        expect(find.byKey(menuKey), findsNothing);
        expect(picked, isEmpty);
        expect(focus.hasFocus, isTrue);

        await pumpPirc(
          tester,
          Center(
            child: SelectHost<String>(
              fieldKey: const Key('disabled'),
              options: colorOptions(),
              initialValue: 'blue',
              enabled: false,
            ),
          ),
        );
        await tester.tap(find.byKey(const Key('disabled')));
        await tester.pumpAndSettle();
        expect(find.byKey(menuKey), findsNothing);
        expect(
          tester
              .widget<Opacity>(
                find
                    .descendant(
                      of: find.byKey(const Key('disabled')),
                      matching: find.byType(Opacity),
                    )
                    .first,
              )
              .opacity,
          PircGeometry.disabledOpacity,
        );
      },
    );

    testWidgets('nullable option calls onChanged(null) once, cancel does not', (
      tester,
    ) async {
      final picked = <String?>[];
      await pumpPirc(
        tester,
        Center(
          child: SelectHost<String?>(
            fieldKey: const Key('field'),
            label: 'Accent',
            options: const [
              PircSelectOption<String?>(value: null, label: 'Use default'),
              PircSelectOption<String?>(value: 'ink', label: 'Ink'),
              PircSelectOption<String?>(value: 'blue', label: 'Blue'),
            ],
            initialValue: 'blue',
            onChanged: picked.add,
          ),
        ),
      );
      await tester.tap(find.byKey(const Key('field')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Use default').last);
      await tester.pumpAndSettle();
      expect(picked, [null]);
      expect(find.text('Use default'), findsOneWidget);
      await tester.tap(find.byKey(const Key('field')));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(180, 80));
      await tester.pumpAndSettle();
      expect(picked, [null]);
      expect(find.text('Use default'), findsOneWidget);
    });

    testWidgets(
      'settings and pill variants keep a 44 px target and Lucide arrow',
      (tester) async {
        await pumpPirc(
          tester,
          Center(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 12,
              children: [
                SelectHost<String>(
                  fieldKey: const Key('settings'),
                  label: null,
                  variant: PircSelectFieldVariant.settings,
                  options: colorOptions(),
                  initialValue: 'green',
                ),
                SelectHost<String>(
                  fieldKey: const Key('pill'),
                  label: null,
                  variant: PircSelectFieldVariant.pill,
                  options: colorOptions(),
                  initialValue: 'blue',
                ),
              ],
            ),
          ),
        );
        for (final key in ['settings', 'pill']) {
          final rect = tester.getRect(find.byKey(Key(key)));
          expect(rect.height, greaterThanOrEqualTo(44));
          expect(rect.width, greaterThanOrEqualTo(44));
          expect(
            find.descendant(
              of: find.byKey(Key(key)),
              matching: find.byIcon(LucideIcons.chevronDown),
            ),
            findsOneWidget,
          );
        }
        await tester.tap(find.byKey(const Key('settings')));
        await tester.pumpAndSettle();
        expect(find.byKey(menuKey), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.byKey(menuKey), findsNothing);
        await tester.tap(find.byKey(const Key('pill')));
        await tester.pumpAndSettle();
        expect(find.byKey(menuKey), findsOneWidget);
      },
    );
  });

  group('PircSelectFormField', () {
    testWidgets(
      'required hint, validation error, cancel keeps state and selection clears',
      (tester) async {
        final formKey = GlobalKey<FormState>();
        final picked = <String>[];
        await pumpPirc(
          tester,
          Padding(
            padding: const EdgeInsets.all(16),
            child: Form(
              key: formKey,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  PircSelectFormField<String>(
                    key: const Key('form-field'),
                    label: 'Host',
                    hint: 'Pick a host',
                    options: const [
                      PircSelectOption(value: 'node-a', label: 'node-a'),
                      PircSelectOption(value: 'node-b', label: 'node-b'),
                      PircSelectOption(
                        value: 'node-off',
                        label: 'node-off',
                        enabled: false,
                      ),
                    ],
                    isRequired: true,
                    requiredHint: 'Required field',
                    requiredMessage: 'Choose a host',
                    autovalidateMode: AutovalidateMode.onUserInteraction,
                    onChanged: picked.add,
                  ),
                  FilledButton(
                    key: const Key('save'),
                    onPressed: () => formKey.currentState!.validate(),
                    child: const Text('Save'),
                  ),
                ],
              ),
            ),
          ),
        );
        final light = PircTheme.colors(Brightness.light);
        expect(find.text('Required field'), findsOneWidget);
        expect(find.text('Choose a host'), findsNothing);
        expect(find.text('Pick a host'), findsOneWidget);
        await tester.tap(find.byKey(const Key('save')));
        await tester.pump();
        expect(find.text('Choose a host'), findsOneWidget);
        expect(find.text('Required field'), findsNothing);
        final errorText = tester.widget<Text>(find.text('Choose a host'));
        expect(errorText.style?.color, light['status.danger']);
        expect(
          fieldBorderColor(tester, find.byKey(const Key('form-field'))),
          light['status.danger'],
        );

        await tester.tap(find.byKey(const Key('form-field')));
        await tester.pumpAndSettle();
        await tester.tapAt(const Offset(180, 760));
        await tester.pumpAndSettle();
        expect(picked, isEmpty);
        expect(find.text('Choose a host'), findsOneWidget);

        await tester.tap(find.byKey(const Key('form-field')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('node-off').last);
        await tester.pump();
        expect(picked, isEmpty);
        await tester.tap(find.text('node-a').last);
        await tester.pumpAndSettle();
        expect(picked, ['node-a']);
        expect(find.text('Choose a host'), findsNothing);
        expect(
          find.descendant(
            of: find.byKey(const Key('form-field')),
            matching: find.text('node-a'),
          ),
          findsOneWidget,
        );
        expect(formKey.currentState!.validate(), isTrue);
      },
    );

    testWidgets('custom validator, helper and disabled form field', (
      tester,
    ) async {
      final formKey = GlobalKey<FormState>();
      await pumpPirc(
        tester,
        Padding(
          padding: const EdgeInsets.all(16),
          child: Form(
            key: formKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                PircSelectFormField<String>(
                  key: const Key('custom'),
                  label: 'Mode',
                  options: const [
                    PircSelectOption(value: 'bad', label: 'Bad'),
                    PircSelectOption(value: 'good', label: 'Good'),
                  ],
                  validator: (value) => value == 'bad' ? 'Not allowed' : null,
                  helperText: 'Choose carefully',
                  autovalidateMode: AutovalidateMode.onUserInteraction,
                  onChanged: (_) {},
                ),
                PircSelectFormField<String>(
                  key: const Key('disabled-form'),
                  label: 'Off',
                  options: colorOptions(),
                  enabled: false,
                  onChanged: (_) {},
                ),
              ],
            ),
          ),
        ),
      );
      expect(find.text('Choose carefully'), findsOneWidget);
      await tester.tap(find.byKey(const Key('custom')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Bad').last);
      await tester.pumpAndSettle();
      expect(find.text('Not allowed'), findsOneWidget);
      await tester.tap(find.byKey(const Key('custom')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Good').last);
      await tester.pumpAndSettle();
      expect(find.text('Not allowed'), findsNothing);
      expect(find.text('Choose carefully'), findsOneWidget);

      await tester.tap(find.byKey(const Key('disabled-form')));
      await tester.pumpAndSettle();
      expect(find.byKey(menuKey), findsNothing);
    });
  });
}
