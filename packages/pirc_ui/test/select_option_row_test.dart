import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/select_menu_fixtures.dart';

void main() {
  group('PircOptionRow', () {
    testWidgets('selected check, danger, disabled and group semantics', (
      tester,
    ) async {
      var taps = 0;
      await pumpPirc(
        tester,
        Column(
          children: [
            PircOptionRow(
              key: const Key('selected'),
              label: 'Selected',
              subtitle: 'Current value',
              selected: true,
              selectionGroup: true,
              onTap: () => taps++,
            ),
            PircOptionRow(
              key: const Key('danger'),
              label: 'Remove',
              danger: true,
              onTap: () => taps++,
            ),
            PircOptionRow(
              key: const Key('disabled'),
              label: 'Disabled',
              enabled: false,
              onTap: () => taps++,
            ),
          ],
        ),
      );
      final light = PircTheme.colors(Brightness.light);
      expect(
        tester.getSize(find.byKey(const Key('selected'))).height,
        greaterThanOrEqualTo(48),
      );
      final check = tester.widget<Icon>(
        find.descendant(
          of: find.byKey(const Key('selected')),
          matching: find.byIcon(LucideIcons.check),
        ),
      );
      expect(check.color, light['accent.default']);
      final danger = tester.widget<Text>(
        find.descendant(
          of: find.byKey(const Key('danger')),
          matching: find.text('Remove'),
        ),
      );
      expect(danger.style?.color, light['status.danger']);
      final opacity = tester.widget<Opacity>(
        find.ancestor(
          of: find.text('Disabled'),
          matching: find.byType(Opacity),
        ),
      );
      expect(opacity.opacity, PircGeometry.disabledOpacity);
      expect(
        tester.getSemantics(find.byKey(const Key('selected'))),
        matchesSemantics(
          label: 'Selected, Current value',
          isButton: true,
          hasEnabledState: true,
          isEnabled: true,
          hasSelectedState: true,
          isSelected: true,
          isInMutuallyExclusiveGroup: true,
          hasTapAction: true,
        ),
      );
      await tester.tap(find.byKey(const Key('selected')));
      await tester.tap(find.byKey(const Key('danger')));
      await tester.tap(find.byKey(const Key('disabled')));
      expect(taps, 2);
    });

    testWidgets('wraps long text and keeps the check from being pushed out', (
      tester,
    ) async {
      await pumpPirc(
        tester,
        const SizedBox(
          width: 260,
          child: Column(
            children: [
              PircOptionRow(
                key: Key('long'),
                label:
                    'A very long option label that wraps on several lines without hiding its trailing selected check mark',
                subtitle:
                    'And a long subtitle that wraps as well at narrow widths and large text scales',
                selected: true,
                selectionGroup: true,
              ),
            ],
          ),
        ),
      );
      final row = tester.getRect(find.byKey(const Key('long')));
      final check = tester.getRect(find.byIcon(LucideIcons.check));
      expect(row.width, 260);
      expect(check.right, lessThanOrEqualTo(row.right));
      expect(
        tester.getSize(find.byKey(const Key('long'))).height,
        greaterThan(48),
      );
    });
  });
}
