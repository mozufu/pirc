import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/select_menu_fixtures.dart';

BoxDecoration _surfaceDecoration(WidgetTester tester, Finder surface) =>
    tester.widget<DecoratedBox>(surface).decoration as BoxDecoration;

void _expectOverlayShadow(
  WidgetTester tester,
  Finder surface,
  Brightness brightness,
) {
  final colors = PircTheme.colors(brightness);
  final decoration = _surfaceDecoration(tester, surface);
  expect(decoration.color, colors['surface.layer']);
  final expected = brightness == Brightness.dark
      ? const <BoxShadow>[]
      : PircElevation.floatLight;
  expect(decoration.boxShadow, expected);
}

void main() {
  test('overlay shadows use the light float/pop tokens and none in dark', () {
    final light = PircTheme.of(
      Brightness.light,
    ).extension<PircElevationTokens>()!;
    final dark = PircTheme.of(
      Brightness.dark,
    ).extension<PircElevationTokens>()!;

    expect(light.overlayDepth, PircElevation.overlayLight);
    expect(dark.overlayDepth, PircElevation.overlayDark);
    expect(light.overlayFloat, PircElevation.floatLight);
    expect(light.overlayPop, PircElevation.popLight);
    expect(dark.overlayFloat, isEmpty);
    expect(dark.overlayPop, isEmpty);

    // Regular float/pop tokens stay available for non-overlay components.
    expect(light.float, PircElevation.floatLight);
    expect(light.pop, PircElevation.popLight);
    expect(dark.float, PircElevation.floatDark);
    expect(dark.pop, PircElevation.popDark);
    expect(dark.float, isNotEmpty);
    expect(dark.pop, isNotEmpty);
  });

  for (final brightness in Brightness.values) {
    final mode = brightness.name;

    testWidgets('select menu shadow, $mode', (tester) async {
      await pumpPirc(
        tester,
        Center(
          child: SelectHost<String>(
            fieldKey: const Key('select-field'),
            options: colorOptions(),
            initialValue: 'blue',
          ),
        ),
        brightness: brightness,
        preference: PircMotionPreference.reduced,
        disableAnimations: true,
      );
      await tester.tap(find.byKey(const Key('select-field')));
      await tester.pumpAndSettle();
      expect(find.byKey(menuKey), findsOneWidget);
      _expectOverlayShadow(tester, find.byKey(menuKey), brightness);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
    });

    testWidgets('action menu shadow, $mode', (tester) async {
      await pumpPirc(
        tester,
        Center(
          child: PircActionMenu<String>(
            key: const Key('action-trigger'),
            tooltip: 'More actions',
            icon: LucideIcons.ellipsis,
            items: const [
              PircSelectOption(value: 'copy', label: 'Copy'),
              PircSelectOption(value: 'remove', label: 'Remove', danger: true),
            ],
            onSelected: (_) {},
          ),
        ),
        brightness: brightness,
        preference: PircMotionPreference.reduced,
        disableAnimations: true,
      );
      await tester.tap(find.byKey(const Key('action-trigger')));
      await tester.pumpAndSettle();
      expect(find.byKey(menuKey), findsOneWidget);
      _expectOverlayShadow(tester, find.byKey(menuKey), brightness);
    });

    testWidgets('nested dialog menu uses subtle surface in dark, $mode', (
      tester,
    ) async {
      await pumpPirc(
        tester,
        Builder(
          builder: (context) => Center(
            child: FilledButton(
              key: const Key('open-dialog'),
              onPressed: () => showDialog<void>(
                context: context,
                builder: (dialogContext) => AlertDialog(
                  title: const Text('New project'),
                  content: SelectHost<String>(
                    fieldKey: const Key('dialog-field'),
                    options: colorOptions(),
                    initialValue: 'blue',
                  ),
                ),
              ),
              child: const Text('Open dialog'),
            ),
          ),
        ),
        brightness: brightness,
        preference: PircMotionPreference.reduced,
        disableAnimations: true,
      );
      await tester.tap(find.byKey(const Key('open-dialog')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('dialog-field')));
      await tester.pumpAndSettle();
      expect(find.byKey(menuKey), findsOneWidget);
      final colors = PircTheme.colors(brightness);
      final decoration = _surfaceDecoration(tester, find.byKey(menuKey));
      expect(
        decoration.color,
        brightness == Brightness.dark
            ? colors['surface.subtle']
            : colors['surface.layer'],
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byKey(menuKey), findsNothing);
    });

    testWidgets('nested sheet action menu uses subtle surface in dark, $mode', (
      tester,
    ) async {
      await pumpPirc(
        tester,
        Builder(
          builder: (context) => Center(
            child: FilledButton(
              key: const Key('open-bottom-sheet'),
              onPressed: () => showModalBottomSheet<void>(
                context: context,
                builder: (sheetContext) => SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: PircActionMenu<String>(
                      key: const Key('sheet-actions'),
                      tooltip: 'More actions',
                      icon: LucideIcons.ellipsis,
                      items: const [
                        PircSelectOption(value: 'copy', label: 'Copy'),
                        PircSelectOption(
                          value: 'remove',
                          label: 'Remove',
                          danger: true,
                        ),
                      ],
                      onSelected: (_) {},
                    ),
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
      await tester.tap(find.byKey(const Key('open-bottom-sheet')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('sheet-actions')));
      await tester.pumpAndSettle();
      expect(find.byKey(menuKey), findsOneWidget);
      final colors = PircTheme.colors(brightness);
      final decoration = _surfaceDecoration(tester, find.byKey(menuKey));
      expect(
        decoration.color,
        brightness == Brightness.dark
            ? colors['surface.subtle']
            : colors['surface.layer'],
      );
    });

    testWidgets('select sheet shadow, $mode', (tester) async {
      await pumpPirc(
        tester,
        Center(
          child: Builder(
            builder: (context) => FilledButton(
              key: const Key('open-sheet'),
              onPressed: () => showPircSelectSheet<int>(
                context,
                options: numberOptions(12),
                value: 0,
                title: 'Pick an option',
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
      expect(find.byKey(sheetKey), findsOneWidget);
      final decoration = _surfaceDecoration(tester, find.byKey(sheetKey));
      expect(decoration.color, PircTheme.colors(brightness)['surface.layer']);
      expect(
        decoration.boxShadow,
        brightness == Brightness.dark
            ? const <BoxShadow>[]
            : PircElevation.popLight,
      );
    });

    testWidgets('selection toolbar shadow, $mode', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(375, 812);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: PircTheme.of(brightness),
          home: Scaffold(
            body: PircTextSelectionToolbar(
              anchors: const TextSelectionToolbarAnchors(
                primaryAnchor: Offset(180, 200),
              ),
              buttonItems: [
                ContextMenuButtonItem(
                  type: ContextMenuButtonType.copy,
                  onPressed: () {},
                ),
                ContextMenuButtonItem(
                  type: ContextMenuButtonType.paste,
                  onPressed: () {},
                ),
              ],
              onDismiss: () {},
            ),
          ),
        ),
      );
      await tester.pump();
      final surface = find.byKey(const Key('pirc-selection-toolbar-surface'));
      expect(surface, findsOneWidget);
      _expectOverlayShadow(tester, surface, brightness);
    });

    testWidgets('time picker shadow, $mode', (tester) async {
      await pumpPirc(
        tester,
        Builder(
          builder: (context) => Center(
            child: FilledButton(
              key: const Key('open-picker'),
              onPressed: () => showPircTimePicker(
                context: context,
                initialTime: const TimeOfDay(hour: 9, minute: 5),
              ),
              child: const Text('Open picker'),
            ),
          ),
        ),
        brightness: brightness,
        preference: PircMotionPreference.reduced,
        disableAnimations: true,
      );
      await tester.tap(find.byKey(const Key('open-picker')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('time-picker-help')), findsOneWidget);
      final surface = find
          .ancestor(
            of: find.byKey(const Key('time-picker-help')),
            matching: find.byType(DecoratedBox),
          )
          .evaluate()
          .map((element) => element.widget as DecoratedBox)
          .firstWhere((box) {
            final decoration = box.decoration as BoxDecoration;
            return decoration.color ==
                    PircTheme.colors(brightness)['surface.layer'] &&
                decoration.borderRadius == BorderRadius.circular(PircRadius.xl);
          });
      expect(
        (surface.decoration as BoxDecoration).boxShadow,
        brightness == Brightness.dark
            ? const <BoxShadow>[]
            : PircElevation.floatLight,
      );
    });
  }
}
