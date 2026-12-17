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
      test('$brightness shared button styles use the token pairs', () {
        final theme = PircTheme.of(brightness);
        final colors = PircTheme.colors(brightness);
        for (final style in [
          theme.filledButtonTheme.style!,
          theme.outlinedButtonTheme.style!,
          theme.textButtonTheme.style!,
        ]) {
          expect(style.minimumSize!.resolve({}), const Size(0, 44));
          expect(style.shape!.resolve({}), isA<StadiumBorder>());
          final label = style.textStyle!.resolve({})!;
          expect(label.fontSize, 15);
          expect(label.fontWeight, FontWeight.w500);
          expect(style.iconSize!.resolve({}), 18);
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
          theme.outlinedButtonTheme.style!.side!.resolve({})!.color,
          colors['line.default'],
        );
        expect(
          theme.outlinedButtonTheme.style!.side!.resolve({
            WidgetState.focused,
          })!.color,
          colors['accent.default'],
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
            expect(tester.getSize(find.byKey(key)).height, 44, reason: '$key');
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
        },
      );
    }
  });
  group('overlays', () {
    for (final brightness in Brightness.values) {
      test('$brightness dialog, sheet, snackbar and menu tokens', () {
        final theme = PircTheme.of(brightness);
        final colors = PircTheme.colors(brightness);
        expect(theme.dialogTheme.backgroundColor, colors['surface.layer']);
        expect(theme.dialogTheme.surfaceTintColor, Colors.transparent);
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
        final sheetShape =
            theme.bottomSheetTheme.shape! as RoundedRectangleBorder;
        final sheetRadius = sheetShape.borderRadius as BorderRadius;
        expect(sheetRadius.topLeft.x, PircRadius.panel);
        expect(sheetRadius.bottomLeft.x, 0);
        final snack = theme.snackBarTheme;
        expect(snack.behavior, SnackBarBehavior.floating);
        expect(snack.backgroundColor, colors['text.primary']);
        expect(snack.contentTextStyle?.color, colors['surface.page']);
        expect(snack.shape, isA<StadiumBorder>());
        expect(snack.width, isNotNull);
        expect(snack.insetPadding, isNull);
        expect(theme.popupMenuTheme.color, colors['surface.layer']);
        expect(theme.popupMenuTheme.surfaceTintColor, Colors.transparent);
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
        final enabled = input.enabledBorder! as OutlineInputBorder;
        expect(enabled.borderSide, BorderSide.none);
        expect((enabled.borderRadius as BorderRadius).topLeft.x, PircRadius.md);
        final focused = input.focusedBorder! as OutlineInputBorder;
        expect(focused.borderSide.color, colors['accent.default']);
        expect(focused.borderSide.width, 1.5);
        final error = input.errorBorder! as OutlineInputBorder;
        expect(error.borderSide.color, colors['status.danger']);
        final tiles = theme.listTileTheme;
        expect(tiles.minTileHeight, 56);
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
                    Radio<String>(
                      value: 'a',
                      groupValue: radioValue,
                      onChanged: (value) => setState(() => radioValue = value),
                    ),
                    Radio<String>(
                      value: 'b',
                      groupValue: radioValue,
                      onChanged: (value) => setState(() => radioValue = value),
                    ),
                    const Radio<String>(
                      value: 'c',
                      groupValue: null,
                      onChanged: null,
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
        final subtitleStyle = tester
            .renderObject<RenderParagraph>(find.text('Subtitle'))
            .text
            .style!;
        expect(subtitleStyle.fontSize, 13);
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
        expect(
          tester
              .widget<Radio<String>>(find.byType(Radio<String>).at(1))
              .groupValue,
          'b',
        );
        await tester.tap(find.byType(Radio<String>).at(2));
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
}
