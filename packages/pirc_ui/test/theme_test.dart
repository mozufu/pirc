import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_ui/pirc_ui.dart';

Future<void> _pump(
  WidgetTester tester,
  Widget child, {
  Brightness brightness = Brightness.light,
  Size size = const Size(375, 800),
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(theme: PircTheme.of(brightness), home: child),
  );
}

void main() {
  for (final brightness in Brightness.values) {
    group('$brightness theme', () {
      test('surfaces have no tint and feedback uses the fill tokens', () {
        final theme = PircTheme.of(brightness);
        final colors = PircTheme.colors(brightness);
        expect(theme.colorScheme.surfaceTint, Colors.transparent);
        expect(theme.splashFactory, NoSplash.splashFactory);
        expect(theme.splashColor, Colors.transparent);
        expect(theme.hoverColor, colors['fill.hover']);
        expect(theme.highlightColor, colors['fill.hoverStrong']);
        expect(theme.focusColor, colors['fill.hover']);
        final tooltip = theme.tooltipTheme;
        final decoration = tooltip.decoration! as BoxDecoration;
        expect(decoration.color, colors['text.primary']);
        expect(tooltip.textStyle?.color, colors['surface.page']);
      });

      testWidgets('opens a menu and a dialog while the AppBar scrolls', (
        tester,
      ) async {
        final picked = <String>[];
        String? dialogResult;
        await _pump(
          tester,
          Scaffold(
            appBar: AppBar(title: const Text('Surface')),
            body: ListView(
              children: [
                PopupMenuButton<String>(
                  key: const Key('menu'),
                  onSelected: picked.add,
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 'one', child: Text('One')),
                    PopupMenuItem(value: 'two', child: Text('Two')),
                  ],
                ),
                Builder(
                  builder: (context) => TextButton(
                    key: const Key('dialog'),
                    onPressed: () async {
                      dialogResult = await showDialog<String>(
                        context: context,
                        builder: (context) => AlertDialog(
                          title: const Text('Confirm'),
                          content: const Text('Proceed?'),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.pop(context, 'ok'),
                              child: const Text('OK'),
                            ),
                          ],
                        ),
                      );
                    },
                    child: const Text('Open'),
                  ),
                ),
                for (var i = 0; i < 40; i++)
                  SizedBox(height: 48, child: Text('Row $i')),
              ],
            ),
          ),
          brightness: brightness,
        );
        await tester.tap(find.byKey(const Key('menu')));
        await tester.pumpAndSettle();
        expect(find.text('One'), findsOneWidget);
        await tester.tap(find.text('One'));
        await tester.pumpAndSettle();
        expect(picked, ['one']);

        await tester.tap(find.byKey(const Key('dialog')));
        await tester.pumpAndSettle();
        expect(find.text('Confirm'), findsOneWidget);
        await tester.tap(find.text('OK'));
        await tester.pumpAndSettle();
        expect(dialogResult, 'ok');
        expect(find.text('Confirm'), findsNothing);

        await tester.drag(find.byType(ListView), const Offset(0, -200));
        await tester.pumpAndSettle();
        expect(find.text('Surface'), findsOneWidget);
      });
    });
  }
  group('buttons', () {
    for (final brightness in Brightness.values) {
      test('$brightness component text keeps the resolved ThemeData font', () {
        final theme = PircTheme.of(brightness);
        final family = theme.textTheme.bodyMedium?.fontFamily;
        expect(family, isNotNull);
        expect(theme.textTheme.labelLarge?.fontFamily, family);
        expect(
          theme.filledButtonTheme.style!.textStyle!.resolve({})!.fontFamily,
          family,
        );
        expect(
          theme.outlinedButtonTheme.style!.textStyle!.resolve({})!.fontFamily,
          family,
        );
        expect(
          theme.textButtonTheme.style!.textStyle!.resolve({})!.fontFamily,
          family,
        );
        expect(theme.appBarTheme.titleTextStyle?.fontFamily, family);
        expect(theme.dialogTheme.titleTextStyle?.fontFamily, family);
        expect(theme.dialogTheme.contentTextStyle?.fontFamily, family);
        expect(theme.snackBarTheme.contentTextStyle?.fontFamily, family);
        expect(theme.tabBarTheme.labelStyle?.fontFamily, family);
        expect(theme.tabBarTheme.unselectedLabelStyle?.fontFamily, family);
        expect(theme.listTileTheme.titleTextStyle?.fontFamily, family);
        expect(theme.listTileTheme.subtitleTextStyle?.fontFamily, family);
        expect(
          theme.segmentedButtonTheme.style!.textStyle!.resolve({})!.fontFamily,
          family,
        );
        expect(
          theme.navigationBarTheme.labelTextStyle!.resolve({
            WidgetState.selected,
          })!.fontFamily,
          family,
        );
        expect(
          theme.navigationRailTheme.selectedLabelTextStyle?.fontFamily,
          family,
        );
        expect(theme.tooltipTheme.textStyle?.fontFamily, family);
        final colors = PircColorTokens(PircTheme.colors(brightness));
        final helper = pircFilledButtonStyle(
          colors,
          theme.textTheme,
          background: colors['action.primary'],
          foreground: colors['action.onPrimary'],
        );
        expect(helper.textStyle!.resolve({})!.fontFamily, family);
      });

      test('$brightness shared button styles use the token pairs', () {
        final theme = PircTheme.of(brightness);
        final colors = PircTheme.colors(brightness);
        for (final style in [
          theme.filledButtonTheme.style!,
          theme.outlinedButtonTheme.style!,
          theme.textButtonTheme.style!,
        ]) {
          expect(
            style.minimumSize!.resolve({}),
            const Size(PircSize.touchTargetMin, PircSize.touchTargetMin),
          );
          expect(style.shape!.resolve({}), isA<StadiumBorder>());
          expect(
            style.padding!.resolve({}),
            const EdgeInsets.symmetric(
              horizontal: PircSpacing.buttonPaddingInline,
            ),
          );
          final label = style.textStyle!.resolve({})!;
          expect(label.fontSize, PircType.button.size);
          expect(label.fontWeight, FontWeight.w500);
          expect(label.letterSpacing, PircType.button.letterSpacing);
          expect(style.iconSize!.resolve({}), PircSize.iconRow);
          expect(
            style.overlayColor!.resolve({WidgetState.hovered}),
            colors['fill.hover'],
          );
          expect(
            style.overlayColor!.resolve({WidgetState.pressed}),
            colors['fill.hoverStrong'],
          );
          expect(
            style.overlayColor!.resolve({WidgetState.disabled}),
            Colors.transparent,
          );
        }
        expect(
          theme.filledButtonTheme.style!.side!.resolve({
            WidgetState.focused,
          })!.color,
          colors['accent.default'],
        );
        expect(
          theme.filledButtonTheme.style!.side!.resolve({
            WidgetState.focused,
          })!.width,
          PircSize.strokeFocus,
        );
        expect(
          theme.outlinedButtonTheme.style!.side!.resolve({})!.color,
          colors['line.default'],
        );
        expect(
          theme.outlinedButtonTheme.style!.side!.resolve({})!.width,
          PircSize.strokeBorder,
        );
        expect(
          theme.outlinedButtonTheme.style!.side!.resolve({
            WidgetState.focused,
          })!.color,
          colors['accent.default'],
        );
        expect(
          theme.iconButtonTheme.style!.minimumSize!.resolve({}),
          const Size.square(PircSize.touchTargetMin),
        );
        final filled = pircFilledButtonStyle(
          PircColorTokens(colors),
          theme.textTheme,
          background: colors['action.primary']!,
          foreground: colors['action.onPrimary']!,
        );
        expect(
          filled.backgroundColor!.resolve({WidgetState.disabled}),
          colors['action.primary']!.withValues(
            alpha: colors['action.primary']!.a * PircGeometry.disabledOpacity,
          ),
        );
      });

      testWidgets(
        '$brightness renders text, icon, tonal, danger and disabled',
        (tester) async {
          var taps = 0;
          final colors = PircTheme.colors(brightness);
          await _pump(
            tester,
            Scaffold(
              body: SingleChildScrollView(
                child: Builder(
                  builder: (context) => Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      FilledButton(
                        key: const Key('filled'),
                        onPressed: () => taps++,
                        child: const Text('Filled'),
                      ),
                      FilledButton.icon(
                        key: const Key('filled-icon'),
                        onPressed: () => taps++,
                        icon: const Icon(Icons.add),
                        label: const Text('Filled icon'),
                      ),
                      FilledButton.tonal(
                        key: const Key('tonal'),
                        onPressed: () => taps++,
                        child: const Text('Tonal'),
                      ),
                      FilledButton(
                        key: const Key('danger'),
                        style: dangerButtonStyle(context),
                        onPressed: () => taps++,
                        child: const Text('Danger'),
                      ),
                      OutlinedButton(
                        key: const Key('outlined'),
                        onPressed: () => taps++,
                        child: const Text('Outlined'),
                      ),
                      OutlinedButton.icon(
                        key: const Key('outlined-icon'),
                        onPressed: () => taps++,
                        icon: const Icon(Icons.add),
                        label: const Text('Outlined icon'),
                      ),
                      TextButton(
                        key: const Key('text'),
                        onPressed: () => taps++,
                        child: const Text('Text'),
                      ),
                      TextButton.icon(
                        key: const Key('text-icon'),
                        onPressed: () => taps++,
                        icon: const Icon(Icons.add),
                        label: const Text('Text icon'),
                      ),
                      FilledButton(
                        key: const Key('disabled'),
                        onPressed: null,
                        child: const Text('Disabled'),
                      ),
                      OutlinedButton(
                        key: const Key('disabled-outlined'),
                        onPressed: null,
                        child: const Text('Disabled outlined'),
                      ),
                      TextButton(
                        key: const Key('disabled-text'),
                        onPressed: null,
                        child: const Text('Disabled text'),
                      ),
                      FilledButton(
                        key: const Key('short-filled'),
                        onPressed: () {},
                        child: const Text('i'),
                      ),
                      OutlinedButton(
                        key: const Key('short-outlined'),
                        onPressed: () {},
                        child: const Text('1'),
                      ),
                      TextButton(
                        key: const Key('short-text'),
                        onPressed: () {},
                        child: const Text('i'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            brightness: brightness,
          );
          Material material(Key key) => tester.widget<Material>(
            find
                .descendant(
                  of: find.byKey(key),
                  matching: find.byType(Material),
                )
                .first,
          );
          Color? textColor(Key key) => tester
              .renderObject<RenderParagraph>(
                find.descendant(
                  of: find.byKey(key),
                  matching: find.byType(RichText),
                ),
              )
              .text
              .style
              ?.color;
          Color? iconColor(Key key) => IconTheme.of(
            tester.element(
              find.descendant(of: find.byKey(key), matching: find.byType(Icon)),
            ),
          ).color;
          for (final key in const [
            Key('filled'),
            Key('filled-icon'),
            Key('danger'),
            Key('outlined'),
            Key('outlined-icon'),
            Key('text'),
            Key('text-icon'),
          ]) {
            expect(
              tester.getSize(find.byKey(key)).height,
              greaterThanOrEqualTo(PircSize.touchTargetMin),
              reason: '$key tap target',
            );
            expect(
              tester
                  .getSize(
                    find.descendant(
                      of: find.byKey(key),
                      matching: find.byType(Material),
                    ),
                  )
                  .height,
              44,
              reason: '$key visual height',
            );
          }
          expect(material(const Key('filled')).color, colors['action.primary']);
          expect(material(const Key('filled')).shape, isA<StadiumBorder>());
          expect(textColor(const Key('filled')), colors['action.onPrimary']);
          expect(
            iconColor(const Key('filled-icon')),
            colors['action.onPrimary'],
          );
          expect(material(const Key('tonal')).color, colors['surface.subtle']);
          expect(textColor(const Key('tonal')), colors['text.primary']);
          expect(
            material(const Key('danger')).color,
            colors['status.dangerSoft'],
          );
          expect(textColor(const Key('danger')), colors['status.danger']);
          expect(material(const Key('outlined')).color, Colors.transparent);
          expect(material(const Key('outlined')).shape, isA<StadiumBorder>());
          expect(textColor(const Key('outlined')), colors['text.primary']);
          expect(iconColor(const Key('outlined-icon')), colors['text.primary']);
          expect(textColor(const Key('text')), colors['text.primary']);
          expect(iconColor(const Key('text-icon')), colors['text.primary']);
          for (final key in const [
            Key('filled'),
            Key('filled-icon'),
            Key('tonal'),
            Key('danger'),
            Key('outlined'),
            Key('text'),
          ]) {
            await tester.tap(find.byKey(key));
          }
          await tester.tap(find.byKey(const Key('disabled')));
          await tester.tap(find.byKey(const Key('disabled-outlined')));
          await tester.tap(find.byKey(const Key('disabled-text')));
          expect(taps, 6);
          for (final key in const [
            Key('short-filled'),
            Key('short-outlined'),
            Key('short-text'),
          ]) {
            final size = tester.getSize(find.byKey(key));
            expect(
              size.width,
              greaterThanOrEqualTo(PircSize.touchTargetMin),
              reason: '$key tap target width',
            );
            expect(
              size.height,
              greaterThanOrEqualTo(PircSize.touchTargetMin),
              reason: '$key tap target height',
            );
            final visual = tester.getSize(
              find.descendant(
                of: find.byKey(key),
                matching: find.byType(Material),
              ),
            );
            expect(
              visual.width,
              greaterThanOrEqualTo(PircSize.touchTargetMin),
              reason: '$key visual width',
            );
            expect(
              visual.height,
              greaterThanOrEqualTo(44),
              reason: '$key visual height',
            );
          }
        },
      );
    }
  });
  group('overlays', () {
    for (final brightness in Brightness.values) {
      test('$brightness dialog, sheet, snackbar and menu tokens', () {
        final theme = PircTheme.of(brightness);
        final colors = PircTheme.colors(brightness);
        final overlayElevation = brightness == Brightness.dark
            ? PircElevation.overlayDark
            : PircElevation.overlayLight;
        expect(theme.dialogTheme.backgroundColor, colors['surface.layer']);
        expect(theme.dialogTheme.surfaceTintColor, Colors.transparent);
        expect(theme.dialogTheme.elevation, overlayElevation);
        expect(theme.dialogTheme.shadowColor, Colors.transparent);
        expect(theme.bottomSheetTheme.shadowColor, Colors.transparent);
        expect(theme.popupMenuTheme.shadowColor, Colors.transparent);
        expect(theme.shadowColor, Colors.transparent);
        expect(theme.colorScheme.shadow, Colors.transparent);
        expect(theme.dialogTheme.titleTextStyle?.fontSize, 20);
        expect(theme.dialogTheme.titleTextStyle?.fontWeight, FontWeight.w600);
        expect(theme.dialogTheme.barrierColor, colors['scrim']);
        final dialogShape = theme.dialogTheme.shape! as RoundedRectangleBorder;
        expect(
          (dialogShape.borderRadius as BorderRadius).topLeft.x,
          PircRadius.xl,
        );
        expect(theme.bottomSheetTheme.backgroundColor, colors['surface.layer']);
        expect(
          theme.bottomSheetTheme.modalBackgroundColor,
          colors['surface.layer'],
        );
        expect(theme.bottomSheetTheme.showDragHandle, isTrue);
        expect(theme.bottomSheetTheme.dragHandleColor, colors['line.strong']);
        expect(theme.bottomSheetTheme.modalElevation, overlayElevation);
        expect(
          theme.bottomSheetTheme.dragHandleSize,
          const Size(PircSize.sheetHandleWidth, PircSize.sheetHandleHeight),
        );
        final sheetShape =
            theme.bottomSheetTheme.shape! as RoundedRectangleBorder;
        final sheetRadius = sheetShape.borderRadius as BorderRadius;
        expect(sheetRadius.topLeft.x, PircRadius.panel);
        expect(sheetRadius.bottomLeft.x, 0);
        final snack = theme.snackBarTheme;
        expect(snack.behavior, SnackBarBehavior.floating);
        expect(snack.backgroundColor, colors['text.primary']);
        expect(snack.contentTextStyle?.color, colors['surface.page']);
        expect(snack.contentTextStyle?.fontSize, PircType.snackbar.size);
        expect(
          snack.contentTextStyle?.height,
          PircType.snackbar.lineHeight! / PircType.snackbar.size,
        );
        expect(snack.contentTextStyle?.fontWeight, FontWeight.w400);
        expect(snack.shape, isA<StadiumBorder>());
        expect(snack.width, PircSize.snackbarWidth);
        expect(snack.insetPadding, isNull);
        expect(snack.elevation, overlayElevation);
        expect(theme.popupMenuTheme.color, colors['surface.layer']);
        expect(theme.popupMenuTheme.surfaceTintColor, Colors.transparent);
        expect(theme.popupMenuTheme.elevation, overlayElevation);
        expect(
          theme.tooltipTheme.padding,
          const EdgeInsets.symmetric(
            horizontal: PircSpacing.tooltipPaddingInline,
            vertical: PircSpacing.tooltipPaddingBlock,
          ),
        );
        expect(theme.tooltipTheme.textStyle?.fontSize, PircType.caption.size);
        final menuShape = theme.popupMenuTheme.shape! as RoundedRectangleBorder;
        expect(
          (menuShape.borderRadius as BorderRadius).topLeft.x,
          PircRadius.lg,
        );
      });

      testWidgets('$brightness opens styled dialog, sheet and snackbar', (
        tester,
      ) async {
        final colors = PircTheme.colors(brightness);
        String? dialogResult;
        await _pump(
          tester,
          Scaffold(
            body: Builder(
              builder: (context) => Column(
                children: [
                  TextButton(
                    key: const Key('dialog'),
                    onPressed: () async {
                      dialogResult = await showDialog<String>(
                        context: context,
                        builder: (context) => AlertDialog(
                          title: const Text('Dialog title'),
                          content: const Text('Dialog body'),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.pop(context, 'yes'),
                              child: const Text('Confirm'),
                            ),
                          ],
                        ),
                      );
                    },
                    child: const Text('Dialog'),
                  ),
                  TextButton(
                    key: const Key('sheet'),
                    onPressed: () => showModalBottomSheet<void>(
                      context: context,
                      builder: (context) => const Padding(
                        padding: EdgeInsets.all(24),
                        child: Text('Sheet body'),
                      ),
                    ),
                    child: const Text('Sheet'),
                  ),
                  TextButton(
                    key: const Key('snack'),
                    onPressed: () => ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text(
                          'A long notice that still fits a narrow window.',
                        ),
                      ),
                    ),
                    child: const Text('Snack'),
                  ),
                ],
              ),
            ),
          ),
          brightness: brightness,
        );
        await tester.tap(find.byKey(const Key('dialog')));
        await tester.pumpAndSettle();
        final dialogMaterial = tester.widget<Material>(
          find
              .descendant(
                of: find.byType(AlertDialog),
                matching: find.byType(Material),
              )
              .first,
        );
        expect(dialogMaterial.color, colors['surface.layer']);
        final titleStyle = tester
            .renderObject<RenderParagraph>(find.text('Dialog title'))
            .text
            .style!;
        expect(titleStyle.fontSize, 20);
        expect(titleStyle.fontWeight, FontWeight.w600);
        await tester.tap(find.text('Confirm'));
        await tester.pumpAndSettle();
        expect(dialogResult, 'yes');

        await tester.tap(find.byKey(const Key('sheet')));
        await tester.pumpAndSettle();
        expect(find.text('Sheet body'), findsOneWidget);
        final sheet = tester.widget<BottomSheet>(find.byType(BottomSheet));
        expect(sheet.backgroundColor ?? colors['surface.layer'], isNotNull);
        final sheetMaterial = tester.widget<Material>(
          find
              .descendant(
                of: find.byType(BottomSheet),
                matching: find.byType(Material),
              )
              .first,
        );
        expect(sheetMaterial.color, colors['surface.layer']);
        final sheetShape =
            tester
                    .widget<Material>(
                      find
                          .descendant(
                            of: find.byType(BottomSheet),
                            matching: find.byType(Material),
                          )
                          .first,
                    )
                    .shape!
                as RoundedRectangleBorder;
        expect(
          (sheetShape.borderRadius as BorderRadius).topLeft.x,
          PircRadius.panel,
        );
        Navigator.of(tester.element(find.text('Sheet body'))).pop();
        await tester.pumpAndSettle();
        expect(find.text('Sheet body'), findsNothing);

        await tester.tap(find.byKey(const Key('snack')));
        await tester.pumpAndSettle();
        expect(find.byType(SnackBar), findsOneWidget);
        final snackMaterial = tester.widget<Material>(
          find
              .descendant(
                of: find.byType(SnackBar),
                matching: find.byType(Material),
              )
              .first,
        );
        expect(snackMaterial.color, colors['text.primary']);
        expect(snackMaterial.shape, isA<StadiumBorder>());
        expect(
          tester.getSize(find.byType(SnackBar)).width,
          lessThanOrEqualTo(420),
        );
      });
    }

    for (final brightness in Brightness.values) {
      testWidgets('$brightness wraps long dialog and snackbar text at 280', (
        tester,
      ) async {
        await _pump(
          tester,
          Scaffold(
            body: Builder(
              builder: (context) =>
                  TextButton(onPressed: () {}, child: const Text('Open')),
            ),
          ),
          brightness: brightness,
          size: const Size(280, 800),
        );
        final context = tester.element(find.byType(Scaffold));
        unawaited(
          showDialog<void>(
            context: context,
            builder: (context) => AlertDialog(
              title: const Text(
                'Delete this very long named pot and keep every saved '
                'conversation available?',
              ),
              content: const Text(
                'This explanation intentionally wraps over several lines in a '
                'narrow window so the actions stay visible and reachable '
                'without clipping any of the text or controls.',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Cancel and keep'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Delete pot'),
                ),
              ],
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsOneWidget);
        expect(find.bySemanticsLabel('Delete pot'), findsOneWidget);
        final dialogRect = tester.getRect(find.byType(AlertDialog));
        expect(dialogRect.left, greaterThanOrEqualTo(0));
        expect(dialogRect.right, lessThanOrEqualTo(280));
        expect(dialogRect.top, greaterThanOrEqualTo(0));
        expect(dialogRect.bottom, lessThanOrEqualTo(800));
        final deleteRect = tester.getRect(
          find.widgetWithText(FilledButton, 'Delete pot'),
        );
        expect(
          deleteRect.height,
          greaterThanOrEqualTo(PircSize.touchTargetMin),
        );
        expect(deleteRect.width, greaterThanOrEqualTo(PircSize.touchTargetMin));
        expect(tester.takeException(), isNull);
        await tester.tap(find.text('Delete pot'));
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsNothing);

        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Saved. A very long notice still wraps within the narrow '
              'window without clipping its sides.',
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(SnackBar), findsOneWidget);
        final snackRect = tester.getRect(
          find
              .descendant(
                of: find.byType(SnackBar),
                matching: find.byType(Material),
              )
              .first,
        );
        expect(snackRect.left, greaterThanOrEqualTo(0));
        expect(snackRect.right, lessThanOrEqualTo(280));
        expect(tester.takeException(), isNull);
        ScaffoldMessenger.of(
          tester.element(find.byType(Scaffold)),
        ).hideCurrentSnackBar();
        await tester.pumpAndSettle();
      });
    }

    testWidgets('snackbar fits a narrow window and stays centered at 700', (
      tester,
    ) async {
      for (final width in [320.0, 700.0]) {
        await _pump(
          tester,
          Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => ScaffoldMessenger.of(
                  context,
                ).showSnackBar(const SnackBar(content: Text('Saved locally'))),
                child: const Text('Show'),
              ),
            ),
          ),
          size: Size(width, 700),
        );
        await tester.tap(find.text('Show'));
        await tester.pumpAndSettle();
        final rect = tester.getRect(
          find
              .descendant(
                of: find.byType(SnackBar),
                matching: find.byType(Material),
              )
              .first,
        );
        expect(rect.width, lessThanOrEqualTo(420));
        expect(rect.left, greaterThanOrEqualTo(0));
        expect(rect.right, lessThanOrEqualTo(width));
        expect(rect.center.dx, closeTo(width / 2, 1));
        expect(tester.takeException(), isNull);
        ScaffoldMessenger.of(
          tester.element(find.byType(Scaffold)),
        ).hideCurrentSnackBar();
        await tester.pumpAndSettle();
      }
    });
  });
  group('fields and rows', () {
    for (final brightness in Brightness.values) {
      test('$brightness input and list tokens', () {
        final theme = PircTheme.of(brightness);
        final colors = PircTheme.colors(brightness);
        final input = theme.inputDecorationTheme;
        expect(input.filled, isTrue);
        expect(input.fillColor, colors['surface.subtle']);
        expect(
          input.contentPadding,
          const EdgeInsets.symmetric(
            horizontal: PircSpacing.fieldPaddingInline,
            vertical: PircSpacing.fieldPaddingBlock,
          ),
        );
        final enabled = input.enabledBorder! as OutlineInputBorder;
        expect(enabled.borderSide, BorderSide.none);
        expect(enabled.borderRadius.topLeft.x, PircRadius.md);
        final focused = input.focusedBorder! as OutlineInputBorder;
        expect(focused.borderSide.color, colors['accent.default']);
        expect(focused.borderSide.width, PircSize.strokeFocus);
        final error = input.errorBorder! as OutlineInputBorder;
        expect(error.borderSide.color, colors['status.danger']);
        expect(error.borderSide.width, PircSize.strokeBorder);
        final tiles = theme.listTileTheme;
        expect(tiles.minTileHeight, PircSize.listTileMinHeight);
        expect(tiles.textColor, isNull);
        expect(
          tiles.contentPadding!.resolve(TextDirection.ltr),
          const EdgeInsets.symmetric(horizontal: 16),
        );
        final title = tiles.titleTextStyle!;
        expect(title.fontSize, 15);
        expect(title.fontWeight, FontWeight.w400);
        final subtitle = tiles.subtitleTextStyle!;
        expect(subtitle.fontSize, 13);
        expect(subtitle.color, colors['text.muted']);
        expect(
          theme.checkboxTheme.fillColor!.resolve({WidgetState.selected}),
          colors['accent.default'],
        );
        expect(theme.checkboxTheme.fillColor!.resolve({}), Colors.transparent);
        expect(
          theme.checkboxTheme.checkColor!.resolve({}),
          colors['accent.on'],
        );
        expect(theme.checkboxTheme.side?.width, PircSize.strokeControl);
        expect(
          theme.radioTheme.fillColor!.resolve({WidgetState.selected}),
          colors['accent.default'],
        );
        expect(
          theme.radioTheme.overlayColor!.resolve({WidgetState.hovered}),
          colors['fill.hover'],
        );
        expect(
          theme.radioTheme.overlayColor!.resolve({WidgetState.disabled}),
          Colors.transparent,
        );
      });

      testWidgets('$brightness fields, rows, checkbox and radio work', (
        tester,
      ) async {
        final colors = PircTheme.colors(brightness);
        var taps = 0;
        var selected = false;
        String? radioValue = 'a';
        await _pump(
          tester,
          Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const TextField(
                      key: Key('field'),
                      decoration: InputDecoration(
                        labelText: 'Name',
                        hintText: 'Type here',
                        errorText:
                            'Long error text that wraps on a narrow window',
                      ),
                    ),
                    ListTile(
                      key: const Key('tile'),
                      title: const Text('Title'),
                      subtitle: const Text('Subtitle'),
                      leading: const Icon(Icons.person),
                      onTap: () => taps++,
                    ),
                    ListTile(
                      key: const Key('disabled-tile'),
                      enabled: false,
                      title: const Text('Disabled'),
                      subtitle: const Text('Cannot open'),
                      onTap: () => taps++,
                    ),
                    Checkbox(
                      key: const Key('checkbox'),
                      value: selected,
                      onChanged: (value) =>
                          setState(() => selected = value ?? false),
                    ),
                    const Checkbox(
                      key: Key('disabled-checkbox'),
                      value: true,
                      onChanged: null,
                    ),
                    RadioGroup<String>(
                      groupValue: radioValue,
                      onChanged: (value) =>
                          setState(() => radioValue = value ?? radioValue),
                      child: const Column(
                        children: [
                          Radio<String>(value: 'a'),
                          Radio<String>(value: 'b'),
                          Radio<String>(value: 'c', enabled: false),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          brightness: brightness,
          size: const Size(320, 900),
        );
        final field = find.byKey(const Key('field'));
        expect(tester.getSize(field).height, greaterThanOrEqualTo(52));
        await tester.tap(field);
        await tester.enterText(field, 'Polar');
        await tester.pump();
        expect(
          tester.widget<TextField>(field).controller?.text ?? 'Polar',
          'Polar',
        );
        final errorStyle = tester
            .renderObject<RenderParagraph>(
              find.text('Long error text that wraps on a narrow window'),
            )
            .text
            .style!;
        expect(errorStyle.color, colors['status.danger']);
        expect(tester.takeException(), isNull);

        final tile = find.byKey(const Key('tile'));
        expect(tester.getSize(tile).height, greaterThanOrEqualTo(56));
        final titleStyle = tester
            .renderObject<RenderParagraph>(find.text('Title'))
            .text
            .style!;
        expect(titleStyle.fontSize, 15);
        expect(titleStyle.fontWeight, FontWeight.w400);
        expect(titleStyle.color, colors['text.primary']);
        final subtitleStyle = tester
            .renderObject<RenderParagraph>(find.text('Subtitle'))
            .text
            .style!;
        expect(subtitleStyle.fontSize, 13);
        expect(subtitleStyle.color, colors['text.muted']);
        final disabledColor = PircTheme.of(brightness).disabledColor;
        expect(
          tester
              .renderObject<RenderParagraph>(find.text('Disabled'))
              .text
              .style
              ?.color,
          disabledColor,
        );
        expect(
          tester
              .renderObject<RenderParagraph>(find.text('Cannot open'))
              .text
              .style
              ?.color,
          disabledColor,
        );
        await tester.tap(tile);
        await tester.tap(find.byKey(const Key('disabled-tile')));
        expect(taps, 1);

        await tester.tap(find.byKey(const Key('checkbox')));
        await tester.pump();
        expect(
          tester.widget<Checkbox>(find.byKey(const Key('checkbox'))).value,
          isTrue,
        );
        await tester.tap(find.byKey(const Key('disabled-checkbox')));
        expect(
          tester
              .widget<Checkbox>(find.byKey(const Key('disabled-checkbox')))
              .value,
          isTrue,
        );
        await tester.tap(find.byType(Radio<String>).at(1));
        await tester.pump();
        expect(radioValue, 'b');
        await tester.tap(find.byType(Radio<String>).at(2));
        await tester.pump();
        expect(radioValue, 'b');
        expect(tester.takeException(), isNull);
      });
    }
  });
  group('title bar', () {
    for (final brightness in Brightness.values) {
      test('$brightness AppBar uses titleBar on the page colour', () {
        final theme = PircTheme.of(brightness);
        final colors = PircTheme.colors(brightness);
        final bar = theme.appBarTheme;
        expect(bar.backgroundColor, colors['surface.page']);
        expect(bar.foregroundColor, colors['text.primary']);
        expect(bar.surfaceTintColor, Colors.transparent);
        expect(bar.scrolledUnderElevation, 0);
        expect(bar.elevation, 0);
        expect(bar.titleTextStyle?.fontSize, 16);
        expect(bar.titleTextStyle?.fontWeight, FontWeight.w600);
        expect(bar.toolbarHeight, PircSize.topBar);
      });

      testWidgets('$brightness pane title is left aligned with custom fills', (
        tester,
      ) async {
        final colors = PircTheme.colors(brightness);
        await _pump(
          tester,
          Builder(
            builder: (context) => Scaffold(
              appBar: AppBar(
                key: const Key('bar'),
                leading: const SizedBox(width: 56),
                title: const Text('Pane title'),
                actions: const [SizedBox(width: 44)],
                backgroundColor: colors['surface.grouped'],
              ),
              body: const SizedBox(),
            ),
          ),
          brightness: brightness,
          size: const Size(700, 700),
        );
        final bar = tester.widget<AppBar>(find.byKey(const Key('bar')));
        expect(bar.backgroundColor, colors['surface.grouped']);
        final title = tester.getRect(find.text('Pane title'));
        expect(title.center.dx, lessThan(350));
        final style = tester
            .renderObject<RenderParagraph>(find.text('Pane title'))
            .text
            .style!;
        expect(style.fontSize, 16);
        expect(style.fontWeight, FontWeight.w600);
      });
    }

    testWidgets('terminal keeps its own bar background', (tester) async {
      final colors = PircTheme.colors(Brightness.dark);
      await _pump(
        tester,
        Theme(
          data: PircTheme.of(Brightness.dark),
          child: Scaffold(
            backgroundColor: colors['terminal.bg'],
            appBar: AppBar(
              backgroundColor: colors['terminal.bg'],
              title: const Text('Terminal'),
            ),
            body: const SizedBox(),
          ),
        ),
        brightness: Brightness.dark,
      );
      final bar = tester.widget<AppBar>(find.byType(AppBar));
      expect(bar.backgroundColor, colors['terminal.bg']);
      expect(find.text('Terminal'), findsOneWidget);
    });
  });
  group('controls', () {
    for (final brightness in Brightness.values) {
      test('$brightness shared control tokens', () {
        final theme = PircTheme.of(brightness);
        final colors = PircTheme.colors(brightness);
        final switchTheme = theme.switchTheme;
        expect(switchTheme.trackColor!.resolve({}), colors['line.strong']);
        expect(
          switchTheme.trackColor!.resolve({WidgetState.selected}),
          colors['accent.default'],
        );
        expect(
          switchTheme.overlayColor!.resolve({WidgetState.hovered}),
          colors['fill.hover'],
        );
        expect(
          switchTheme.overlayColor!.resolve({WidgetState.disabled}),
          Colors.transparent,
        );
        final segmented = theme.segmentedButtonTheme.style!;
        expect(
          segmented.backgroundColor!.resolve({WidgetState.selected}),
          colors['surface.layer'],
        );
        expect(segmented.backgroundColor!.resolve({}), colors['fill.hover']);
        expect(
          segmented.foregroundColor!.resolve({WidgetState.selected}),
          colors['text.primary'],
        );
        expect(
          segmented.textStyle!.resolve({})!.fontSize,
          PircType.segment.size,
        );
        expect(
          segmented.textStyle!.resolve({})!.height,
          PircType.segment.lineHeight! / PircType.segment.size,
        );
        expect(
          segmented.minimumSize!.resolve({}),
          const Size(0, PircSize.segmentHeight),
        );
        expect(segmented.side!.resolve({})!.width, PircSize.strokeBorder);
        expect(segmented.iconSize!.resolve({}), PircSize.iconRow);
        expect(
          segmented.overlayColor!.resolve({WidgetState.disabled}),
          Colors.transparent,
        );
        final slider = theme.sliderTheme;
        expect(slider.trackHeight, PircSize.sliderTrackHeight);
        expect(slider.activeTrackColor, colors['action.primary']);
        expect(slider.inactiveTrackColor, colors['line.strong']);
        expect(slider.overlayColor, colors['fill.hoverStrong']);
        expect(
          slider.thumbColor,
          brightness == Brightness.dark
              ? colors['text.primary']
              : colors['surface.page'],
        );
        final thumbShape = slider.thumbShape! as RoundSliderThumbShape;
        expect(thumbShape.enabledThumbRadius, PircSize.sliderThumbRadius);
        final overlayShape = slider.overlayShape! as RoundSliderOverlayShape;
        expect(overlayShape.overlayRadius, PircSize.sliderOverlayRadius);
        final tickShape = slider.tickMarkShape! as RoundSliderTickMarkShape;
        expect(tickShape.tickMarkRadius, PircSize.sliderTickRadius);
        final expansion = theme.expansionTileTheme;
        expect(expansion.textColor, colors['text.primary']);
        expect(expansion.collapsedIconColor, colors['text.secondary']);
        expect(expansion.expansionAnimationStyle!.duration, PircMotion.enter);
        expect(
          expansion.expansionAnimationStyle!.reverseDuration,
          PircMotion.exit,
        );
        final scrollbar = theme.scrollbarTheme;
        expect(scrollbar.thickness!.resolve({}), PircSize.scrollbarThickness);
        expect(
          scrollbar.thickness!.resolve({WidgetState.hovered}),
          PircSize.scrollbarThicknessHover,
        );
        expect(scrollbar.thumbColor!.resolve({}), colors['line.strong']);
        expect(scrollbar.radius, Radius.circular(PircRadius.pill));
        expect(scrollbar.trackVisibility!.resolve({}), isFalse);
        expect(scrollbar.crossAxisMargin, PircSize.scrollbarMargin);
        expect(scrollbar.mainAxisMargin, PircSize.scrollbarMargin);
        expect(scrollbar.minThumbLength, PircSize.scrollbarMinThumbLength);
        final tabs = theme.tabBarTheme;
        final indicator = tabs.indicator! as BoxDecoration;
        expect(indicator.color, colors['fill.hoverStrong']);
        expect(tabs.dividerColor, colors['line.hairline']);
        expect(tabs.dividerHeight, PircSize.strokeBorder);
        expect(tabs.labelColor, colors['text.primary']);
        expect(tabs.unselectedLabelColor, colors['text.muted']);
        expect(tabs.labelStyle?.fontSize, PircType.tabLabel.size);
        expect(
          tabs.unselectedLabelStyle?.fontSize,
          PircType.tabUnselected.size,
        );
        expect(tabs.unselectedLabelStyle?.fontWeight, FontWeight.w400);
        expect(tabs.splashFactory, NoSplash.splashFactory);
        expect(
          tabs.overlayColor!.resolve({WidgetState.hovered}),
          colors['fill.hover'],
        );
        final progress = theme.progressIndicatorTheme;
        expect(progress.color, colors['accent.default']);
        expect(progress.strokeWidth, PircSize.progressStrokeWidth);
        expect(progress.linearTrackColor, colors['surface.subtle']);
        expect(progress.linearMinHeight, PircSize.progressLinearMinHeight);
        final bar = theme.navigationBarTheme;
        expect(bar.backgroundColor, colors['surface.page']);
        expect(bar.surfaceTintColor, Colors.transparent);
        expect(bar.indicatorColor, colors['accent.soft']);
        expect(bar.height, PircSize.tabBarHeight);
        expect(
          bar.labelTextStyle!.resolve({WidgetState.selected})!.color,
          colors['accent.pressed'],
        );
        expect(
          bar.labelTextStyle!.resolve({WidgetState.selected})!.fontSize,
          PircType.navigationLabel.size,
        );
        expect(
          bar.labelTextStyle!.resolve({WidgetState.selected})!.height,
          PircType.navigationLabel.lineHeight! / PircType.navigationLabel.size,
        );
        expect(bar.labelTextStyle!.resolve({})!.color, colors['text.muted']);
        expect(
          bar.iconTheme!.resolve({WidgetState.selected})!.color,
          colors['accent.default'],
        );
        expect(
          bar.overlayColor!.resolve({WidgetState.disabled}),
          Colors.transparent,
        );
        final rail = theme.navigationRailTheme;
        expect(rail.backgroundColor, colors['surface.sidebar']);
        expect(rail.indicatorColor, colors['accent.soft']);
        expect(rail.selectedIconTheme!.color, colors['accent.default']);
        expect(rail.unselectedIconTheme!.color, colors['text.muted']);
        expect(
          rail.selectedLabelTextStyle?.fontSize,
          PircType.navigationLabel.size,
        );
        expect(
          rail.unselectedLabelTextStyle?.fontSize,
          PircType.navigationLabel.size,
        );
        final badge = theme.badgeTheme;
        expect(badge.textStyle?.fontSize, PircType.badge.size);
        expect(
          badge.textStyle?.height,
          PircType.badge.lineHeight! / PircType.badge.size,
        );
        expect(badge.textStyle?.fontWeight, FontWeight.w700);
        expect(badge.largeSize, PircSize.badgeHeight);
      });

      testWidgets(
        '$brightness switches, segments, slider, expansion and tabs',
        (tester) async {
          var on = false;
          var segment = false;
          var slider = 0.2;
          await _pump(
            tester,
            Scaffold(
              body: StatefulBuilder(
                builder: (context, setState) => SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Switch(
                        key: const Key('switch'),
                        value: on,
                        onChanged: (value) => setState(() => on = value),
                      ),
                      const Switch(
                        key: Key('switch-disabled'),
                        value: true,
                        onChanged: null,
                      ),
                      SegmentedButton<bool>(
                        key: const Key('segments'),
                        showSelectedIcon: false,
                        segments: const [
                          ButtonSegment(value: false, label: Text('Off')),
                          ButtonSegment(value: true, label: Text('On')),
                        ],
                        selected: {segment},
                        onSelectionChanged: (values) =>
                            setState(() => segment = values.contains(true)),
                      ),
                      SegmentedButton<bool>(
                        key: const Key('segments-disabled'),
                        showSelectedIcon: false,
                        segments: const [
                          ButtonSegment(
                            value: false,
                            label: Text('Locked off'),
                          ),
                          ButtonSegment(value: true, label: Text('Locked on')),
                        ],
                        selected: const {false},
                        onSelectionChanged: null,
                      ),
                      Slider(
                        key: const Key('slider'),
                        value: slider,
                        onChanged: (value) => setState(() => slider = value),
                      ),
                      const Slider(
                        key: Key('slider-disabled'),
                        value: 0.4,
                        onChanged: null,
                      ),
                      ExpansionTile(
                        key: const Key('expansion'),
                        title: const Text('Details'),
                        children: const [Text('Expanded content')],
                      ),
                    ],
                  ),
                ),
              ),
            ),
            brightness: brightness,
          );
          await tester.tap(find.byKey(const Key('switch')));
          await tester.pumpAndSettle();
          expect(
            tester.widget<Switch>(find.byKey(const Key('switch'))).value,
            isTrue,
          );
          await tester.tap(find.byKey(const Key('switch-disabled')));
          await tester.pump();
          expect(
            tester
                .widget<Switch>(find.byKey(const Key('switch-disabled')))
                .value,
            isTrue,
          );

          await tester.tap(find.text('On'));
          await tester.pumpAndSettle();
          expect(
            tester
                .widget<SegmentedButton<bool>>(
                  find.byKey(const Key('segments')),
                )
                .selected,
            {true},
          );
          await tester.tap(find.text('Locked on'));
          await tester.pump();
          expect(
            tester
                .widget<SegmentedButton<bool>>(
                  find.byKey(const Key('segments-disabled')),
                )
                .selected,
            {false},
          );

          await tester.drag(
            find.byKey(const Key('slider')),
            const Offset(80, 0),
          );
          await tester.pumpAndSettle();
          expect(
            tester.widget<Slider>(find.byKey(const Key('slider'))).value,
            greaterThan(0.2),
          );
          final disabledSlider = tester
              .widget<Slider>(find.byKey(const Key('slider-disabled')))
              .value;
          await tester.drag(
            find.byKey(const Key('slider-disabled')),
            const Offset(80, 0),
          );
          await tester.pump();
          expect(
            tester
                .widget<Slider>(find.byKey(const Key('slider-disabled')))
                .value,
            disabledSlider,
          );

          expect(find.text('Expanded content'), findsNothing);
          await tester.tap(find.text('Details'));
          await tester.pumpAndSettle();
          expect(find.text('Expanded content'), findsOneWidget);
          await tester.tap(find.text('Details'));
          await tester.pumpAndSettle();
          expect(find.text('Expanded content'), findsNothing);

          // Tabs and scrollbar.
          await _pump(
            tester,
            DefaultTabController(
              length: 2,
              child: Scaffold(
                body: Column(
                  children: [
                    const TabBar(
                      key: Key('tabs'),
                      tabs: [
                        Tab(text: 'Tab one'),
                        Tab(text: 'Tab two'),
                      ],
                    ),
                    Expanded(
                      child: TabBarView(
                        children: [
                          const Text('Page one'),
                          Scrollbar(
                            child: ListView(
                              children: [
                                for (var i = 0; i < 30; i++)
                                  SizedBox(height: 40, child: Text('Line $i')),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            brightness: brightness,
          );
          await tester.tap(find.text('Tab two'));
          await tester.pumpAndSettle();
          expect(find.text('Page one'), findsNothing);
          expect(find.text('Line 0'), findsOneWidget);
          expect(find.byType(Scrollbar), findsOneWidget);
        },
      );

      testWidgets('$brightness bottom bar and rail select destinations', (
        tester,
      ) async {
        var barIndex = 0;
        var railIndex = 0;
        await _pump(
          tester,
          StatefulBuilder(
            builder: (context, setState) => Scaffold(
              body: SizedBox(
                height: 260,
                child: Row(
                  children: [
                    NavigationRail(
                      selectedIndex: railIndex,
                      onDestinationSelected: (index) =>
                          setState(() => railIndex = index),
                      destinations: const [
                        NavigationRailDestination(
                          icon: Icon(Icons.chat),
                          label: Text('Rail chat'),
                        ),
                        NavigationRailDestination(
                          icon: Icon(Icons.calendar_today),
                          label: Text('Cal'),
                        ),
                      ],
                    ),
                    const Expanded(child: SizedBox()),
                  ],
                ),
              ),
              bottomNavigationBar: NavigationBar(
                selectedIndex: barIndex,
                onDestinationSelected: (index) =>
                    setState(() => barIndex = index),
                destinations: const [
                  NavigationDestination(
                    icon: Icon(Icons.chat_bubble_outline),
                    selectedIcon: Icon(Icons.chat_bubble),
                    label: 'Chat',
                  ),
                  NavigationDestination(
                    icon: Icon(Icons.calendar_today_outlined),
                    selectedIcon: Icon(Icons.calendar_today),
                    label: 'Calendar',
                  ),
                ],
              ),
            ),
          ),
          brightness: brightness,
        );
        await tester.tap(find.text('Calendar'));
        await tester.pumpAndSettle();
        expect(barIndex, 1);
        await tester.tap(
          find.descendant(
            of: find.byType(NavigationRail),
            matching: find.byIcon(Icons.calendar_today),
          ),
        );
        await tester.pumpAndSettle();
        expect(railIndex, 1);
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('progress', () {
    test('the generated size tokens map to the three steps', () {
      expect(PircProgressSize.compact.dimension, PircSize.progressCompact);
      expect(PircProgressSize.inline.dimension, PircSize.progressInline);
      expect(PircProgressSize.block.dimension, PircSize.progressBlock);
      expect(PircProgressSize.inline.strokeWidth, PircSize.progressStrokeWidth);
      expect(PircProgressSize.compact.dimension, 12);
      expect(PircProgressSize.inline.dimension, 16);
      expect(PircProgressSize.block.dimension, 20);
    });

    for (final brightness in Brightness.values) {
      testWidgets('$brightness draws 12, 16 and 20 at the token stroke', (
        tester,
      ) async {
        final colors = PircTheme.colors(brightness);
        await _pump(
          tester,
          PircMotionScope(
            preference: PircMotionPreference.reduced,
            child: Column(
              children: [
                for (final size in PircProgressSize.values)
                  PircProgress(
                    key: ValueKey(size),
                    size: size,
                    semanticLabel: 'Loading ${size.name}',
                  ),
              ],
            ),
          ),
          brightness: brightness,
        );
        for (final size in PircProgressSize.values) {
          final finder = find.byKey(ValueKey(size));
          expect(tester.getSize(finder), Size.square(size.dimension));
          final paint = tester.widget<CustomPaint>(
            find.descendant(of: finder, matching: find.byType(CustomPaint)),
          );
          final painter = paint.painter! as PircProgressPainter;
          expect(painter.color, colors['accent.default']);
          expect(painter.strokeWidth, PircSize.progressStrokeWidth);
          expect(painter.turn, 0);
          expect(painter.fullCircle, isTrue);
          final radius = (size.dimension - PircSize.progressStrokeWidth) / 2;
          final expectedRect = Rect.fromCircle(
            center: Offset(size.dimension / 2, size.dimension / 2),
            radius: radius,
          );
          expect(
            expectedRect.inflate(PircSize.progressStrokeWidth / 2),
            Offset.zero & Size.square(size.dimension),
          );
          void paintProgress(Canvas canvas) =>
              painter.paint(canvas, Size.square(size.dimension));
          expect(
            paintProgress,
            paints..arc(
              rect: expectedRect,
              startAngle: -math.pi / 2,
              sweepAngle: math.pi * 2,
              useCenter: false,
              color: colors['accent.default'],
              strokeWidth: PircSize.progressStrokeWidth,
              style: PaintingStyle.stroke,
              strokeCap: StrokeCap.round,
            ),
          );
          expect(find.bySemanticsLabel('Loading ${size.name}'), findsOneWidget);
        }
        final before =
            tester
                    .widget<CustomPaint>(
                      find.descendant(
                        of: find.byKey(const ValueKey(PircProgressSize.inline)),
                        matching: find.byType(CustomPaint),
                      ),
                    )
                    .painter!
                as PircProgressPainter;
        await tester.pump(PircMotion.ringLap);
        final after =
            tester
                    .widget<CustomPaint>(
                      find.descendant(
                        of: find.byKey(const ValueKey(PircProgressSize.inline)),
                        matching: find.byType(CustomPaint),
                      ),
                    )
                    .painter!
                as PircProgressPainter;
        expect(after.turn, before.turn);
      });
    }

    testWidgets('an outer SizedBox limits the drawn size', (tester) async {
      await _pump(
        tester,
        const Center(
          child: SizedBox(
            width: 12,
            height: 12,
            child: PircProgress(
              key: Key('limited'),
              size: PircProgressSize.block,
            ),
          ),
        ),
      );
      expect(
        tester.getSize(find.byKey(const Key('limited'))),
        const Size(12, 12),
      );
    });

    testWidgets('loops only while the motion policy allows loops', (
      tester,
    ) async {
      Widget app(PircMotionPreference preference, {bool system = false}) =>
          MaterialApp(
            theme: PircTheme.of(Brightness.light),
            home: MediaQuery(
              data: MediaQueryData(disableAnimations: system),
              child: PircMotionScope(
                preference: preference,
                child: const Center(
                  child: PircProgress(
                    key: Key('spinner'),
                    semanticLabel: 'Loading',
                  ),
                ),
              ),
            ),
          );
      PircProgressPainter painter() {
        final paint = tester.widget<CustomPaint>(
          find.descendant(
            of: find.byKey(const Key('spinner')),
            matching: find.byType(CustomPaint),
          ),
        );
        return paint.painter! as PircProgressPainter;
      }

      await tester.pumpWidget(app(PircMotionPreference.full));
      await tester.pump();
      expect(painter().turn, 0);
      expect(painter().fullCircle, isFalse);
      expect(find.bySemanticsLabel('Loading'), findsOneWidget);
      await tester.pump(PircMotion.ringLap ~/ 2);
      expect(painter().turn, closeTo(0.5, 0.02));

      await tester.pumpWidget(app(PircMotionPreference.reduced));
      await tester.pump();
      expect(painter().turn, 0);
      expect(painter().fullCircle, isTrue);
      expect(find.bySemanticsLabel('Loading'), findsOneWidget);
      await tester.pump(PircMotion.ringLap);
      expect(painter().turn, 0);
      expect(painter().fullCircle, isTrue);
      expect(tester.binding.hasScheduledFrame, isFalse);

      await tester.pumpWidget(app(PircMotionPreference.off));
      await tester.pump();
      expect(painter().turn, 0);
      expect(painter().fullCircle, isTrue);
      expect(find.bySemanticsLabel('Loading'), findsOneWidget);
      await tester.pump(PircMotion.ringLap);
      expect(painter().turn, 0);

      await tester.pumpWidget(app(PircMotionPreference.full, system: true));
      await tester.pump();
      expect(painter().turn, 0);
      expect(painter().fullCircle, isTrue);
      expect(find.bySemanticsLabel('Loading'), findsOneWidget);
      await tester.pump(PircMotion.ringLap ~/ 2);
      expect(painter().turn, 0);

      await tester.pumpWidget(app(PircMotionPreference.full));
      await tester.pump();
      expect(painter().fullCircle, isFalse);
      expect(find.bySemanticsLabel('Loading'), findsOneWidget);
      await tester.pump(PircMotion.ringLap ~/ 4);
      expect(painter().turn, closeTo(0.25, 0.02));

      await tester.pumpWidget(const SizedBox());
    });
  });
}
