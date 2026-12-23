import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/chat/pot_form.dart';
import 'package:pirc_ui/pirc_ui.dart';

/// The field of a grouped row has no box of its own: the row is its shape and
/// the caret its sign of focus, so none of the theme's field outlines may
/// show around the text.
void main() {
  for (final brightness in Brightness.values) {
    for (final (state, error, enabled) in [
      ('enabled', null, true),
      ('disabled', null, false),
      ('in error', 'No', true),
    ]) {
      testWidgets('a plain field $state draws no outline, focused or not '
          '(${brightness.name})', (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: PircTheme.of(brightness),
            home: Scaffold(
              body: Builder(
                builder: (context) => TextField(
                  enabled: enabled,
                  decoration: plainField(
                    context,
                    'hint',
                  ).copyWith(errorText: error),
                ),
              ),
            ),
          ),
        );
        InputDecoration drawn() => tester
            .widget<InputDecorator>(find.byType(InputDecorator))
            .decoration;
        void expectNone() {
          final decoration = drawn();
          for (final border in [
            decoration.border,
            decoration.enabledBorder,
            decoration.focusedBorder,
            decoration.disabledBorder,
            decoration.errorBorder,
            decoration.focusedErrorBorder,
          ]) {
            expect(border, InputBorder.none);
          }
          expect(decoration.filled, isNot(isTrue));
        }

        expectNone();
        if (enabled) {
          await tester.tap(find.byType(TextField));
          await tester.pump();
          expect(
            tester
                .widget<InputDecorator>(find.byType(InputDecorator))
                .isFocused,
            isTrue,
          );
          expectNone();
        }
      });
    }
  }
}
