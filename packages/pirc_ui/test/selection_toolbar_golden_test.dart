@Tags(['golden'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/fonts.dart';

Future<void> _pumpToolbar(
  WidgetTester tester, {
  required Brightness brightness,
  required double width,
  required double height,
  required List<ContextMenuButtonItem> items,
  required Offset anchor,
  bool autofocus = true,
}) async {
  tester.view.devicePixelRatio = 2;
  tester.view.physicalSize = Size(width * 2, height * 2);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MediaQuery(
      data: MediaQueryData(size: Size(width, height), devicePixelRatio: 2),
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: PircTheme.of(brightness),
        home: Scaffold(
          body: Builder(
            builder: (context) => Stack(
              children: [
                Positioned(
                  left: 16,
                  top: anchor.dy > 120 ? anchor.dy + 12 : anchor.dy - 46,
                  right: 16,
                  child: Text(
                    'Check the nightly build and paste the result',
                    style: Theme.of(context).textTheme.bodyLarge,
                  ),
                ),
                PircTextSelectionToolbar(
                  anchors: TextSelectionToolbarAnchors(primaryAnchor: anchor),
                  buttonItems: items,
                  autofocusFirst: autofocus,
                  onDismiss: () {},
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

List<ContextMenuButtonItem> _items() => [
  for (final type in [
    ContextMenuButtonType.cut,
    ContextMenuButtonType.copy,
    ContextMenuButtonType.paste,
    ContextMenuButtonType.selectAll,
  ])
    ContextMenuButtonItem(type: type, onPressed: () {}),
];

void main() {
  setUpAll(loadGoldenFonts);

  for (final brightness in Brightness.values) {
    final mode = brightness.name;
    testWidgets('opened selection toolbar with focus, $mode', (tester) async {
      await _pumpToolbar(
        tester,
        brightness: brightness,
        width: 375,
        height: 812,
        items: _items(),
        anchor: const Offset(188, 260),
      );
      expect(
        find.byKey(const Key('pirc-selection-toolbar-surface')),
        findsOneWidget,
      );
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/selection_toolbar_$mode.png'),
      );
    });

    for (final open in [false, true]) {
      final name = open ? 'more_open' : 'more';
      testWidgets('ten apps behind More, $name, $mode', (tester) async {
        await _pumpToolbar(
          tester,
          brightness: brightness,
          width: 375,
          height: 600,
          autofocus: false,
          anchor: const Offset(188, 420),
          items: [
            ..._items(),
            for (final label in [
              'Look up',
              'Search the web',
              'Translate',
              'Add to notes',
              'Read aloud',
              'Save to reading list with a very long name',
              'Send to computer',
              'Ask the assistant',
              'Define',
              'New task',
            ])
              ContextMenuButtonItem(label: label, onPressed: () {}),
          ],
        );
        if (open) {
          await tester.tap(find.byKey(const Key('selection-more')));
          await tester.pumpAndSettle();
        }
        expect(tester.takeException(), isNull);
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/selection_toolbar_${name}_$mode.png'),
        );
      });
    }

    testWidgets('narrow window wraps long custom labels, $mode', (
      tester,
    ) async {
      await _pumpToolbar(
        tester,
        brightness: brightness,
        width: 300,
        height: 500,
        autofocus: false,
        anchor: const Offset(120, 160),
        items: [
          for (final label in [
            'Cut',
            'Copy',
            'Paste and attach images',
            'Select everything on this line',
            'Share this selection',
          ])
            PircSelectionItem(label: label, onPressed: () {}),
        ],
      );
      expect(tester.takeException(), isNull);
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/selection_toolbar_wrapped_$mode.png'),
      );
    });
  }
}
