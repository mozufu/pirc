import 'package:flutter/material.dart';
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
}
