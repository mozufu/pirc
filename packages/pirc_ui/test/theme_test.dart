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
}
