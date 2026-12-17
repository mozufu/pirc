import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_ui/pirc_ui.dart';

Future<void> _pumpToolbar(
  WidgetTester tester,
  Widget toolbar, {
  Brightness brightness = Brightness.light,
  TargetPlatform platform = TargetPlatform.android,
  Size size = const Size(375, 600),
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  final theme = PircTheme.of(brightness);
  await tester.pumpWidget(
    MediaQuery(
      data: MediaQueryData(size: size),
      child: Theme(
        data: theme.copyWith(platform: platform),
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: theme.copyWith(platform: platform),
          home: Scaffold(body: SizedBox.expand(child: toolbar)),
        ),
      ),
    ),
  );
  await tester.pump();
}

List<ContextMenuButtonItem> _items(List<String> log) => [
  ContextMenuButtonItem(
    type: ContextMenuButtonType.cut,
    onPressed: () => log.add('cut'),
  ),
  ContextMenuButtonItem(
    type: ContextMenuButtonType.copy,
    onPressed: () => log.add('copy'),
  ),
  ContextMenuButtonItem(
    type: ContextMenuButtonType.paste,
    onPressed: () => log.add('paste'),
  ),
  ContextMenuButtonItem(
    type: ContextMenuButtonType.selectAll,
    onPressed: () => log.add('select all'),
  ),
];

void main() {
  testWidgets(
    'renders platform labels, pirc surface and runs each action once',
    (tester) async {
      final log = <String>[];
      await _pumpToolbar(
        tester,
        PircTextSelectionToolbar(
          anchors: const TextSelectionToolbarAnchors(
            primaryAnchor: Offset(180, 200),
            secondaryAnchor: Offset(180, 230),
          ),
          buttonItems: _items(log),
        ),
      );
      expect(find.text('Cut'), findsOneWidget);
      expect(find.text('Copy'), findsOneWidget);
      expect(find.text('Paste'), findsOneWidget);
      expect(find.text('Select all'), findsOneWidget);
      expect(find.byType(AdaptiveTextSelectionToolbar), findsNothing);

      final surface = tester.widget<DecoratedBox>(
        find.byKey(const Key('pirc-selection-toolbar-surface')),
      );
      final decoration = surface.decoration as BoxDecoration;
      expect(
        decoration.color,
        PircTheme.colors(Brightness.light)['surface.layer'],
      );
      expect(decoration.borderRadius, BorderRadius.circular(16));
      final rect = tester.getRect(
        find.byKey(const Key('pirc-selection-toolbar-surface')),
      );
      expect(rect.top, lessThan(200));
      expect(rect.bottom, lessThanOrEqualTo(200));

      final semantics = tester.ensureSemantics();
      expect(find.bySemanticsLabel('Paste'), findsOneWidget);
      expect(find.bySemanticsLabel('Select all'), findsOneWidget);
      semantics.dispose();

      await tester.tap(find.text('Paste'));
      await tester.pump();
      expect(log, ['paste']);
      await tester.tap(find.text('Select all'));
      await tester.pump();
      expect(log, ['paste', 'select all']);
    },
  );

  testWidgets('uses platform labels and custom labels win', (tester) async {
    final log = <String>[];
    await _pumpToolbar(
      tester,
      PircTextSelectionToolbar(
        anchors: const TextSelectionToolbarAnchors(
          primaryAnchor: Offset(180, 200),
        ),
        buttonItems: [
          ..._items(log),
          ContextMenuButtonItem(
            label: 'Share with pot',
            onPressed: () => log.add('custom'),
          ),
        ],
      ),
      platform: TargetPlatform.macOS,
    );
    expect(find.text('Cut'), findsOneWidget);
    expect(find.text('Copy'), findsOneWidget);
    expect(find.text('Paste'), findsOneWidget);
    expect(find.text('Select All'), findsOneWidget);
    expect(find.text('Share with pot'), findsOneWidget);
    await tester.tap(find.text('Share with pot'));
    expect(log, ['custom']);
  });

  testWidgets(
    'keyboard focus reaches items, Enter activates and Escape dismisses',
    (tester) async {
      final log = <String>[];
      var dismissed = 0;
      await _pumpToolbar(
        tester,
        PircTextSelectionToolbar(
          anchors: const TextSelectionToolbarAnchors(
            primaryAnchor: Offset(180, 230),
          ),
          buttonItems: _items(log),
          autofocusFirst: true,
          onDismiss: () => dismissed++,
        ),
      );
      expect(FocusManager.instance.primaryFocus, isNotNull);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(log, ['cut']);

      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(log, ['cut', 'copy']);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(dismissed, 1);
    },
  );

  testWidgets(
    'flips below a top anchor and wraps long rows inside a narrow window',
    (tester) async {
      final log = <String>[];
      final items = [
        for (final label in [
          'Cut',
          'Copy',
          'Paste and attach images',
          'Select everything on this line',
          'Search the web for this selection',
        ])
          ContextMenuButtonItem(label: label, onPressed: () => log.add(label)),
      ];
      await _pumpToolbar(
        tester,
        PircTextSelectionToolbar(
          anchors: const TextSelectionToolbarAnchors(
            primaryAnchor: Offset(40, 8),
            secondaryAnchor: Offset(40, 28),
          ),
          buttonItems: items,
        ),
        size: const Size(300, 500),
      );
      expect(tester.takeException(), isNull);
      final rect = tester.getRect(
        find.byKey(const Key('pirc-selection-toolbar-surface')),
      );
      expect(rect.left, greaterThanOrEqualTo(8));
      expect(rect.right, lessThanOrEqualTo(300 - 8));
      expect(rect.top, greaterThanOrEqualTo(28));
      expect(rect.height, greaterThan(48));
    },
  );

  testWidgets('empty button items build nothing', (tester) async {
    await _pumpToolbar(
      tester,
      const PircTextSelectionToolbar(
        anchors: TextSelectionToolbarAnchors(primaryAnchor: Offset(100, 100)),
        buttonItems: [],
      ),
    );
    expect(
      find.byKey(const Key('pirc-selection-toolbar-surface')),
      findsNothing,
    );
  });
}
