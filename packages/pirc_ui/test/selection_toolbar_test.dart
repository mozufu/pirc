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
  EdgeInsets viewInsets = EdgeInsets.zero,
  EdgeInsets padding = EdgeInsets.zero,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  final theme = PircTheme.of(brightness);
  await tester.pumpWidget(
    MediaQuery(
      data: MediaQueryData(
        size: size,
        viewInsets: viewInsets,
        padding: padding,
      ),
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
          PircSelectionItem(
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

  testWidgets('Cupertino keeps delete and live text actions localized', (
    tester,
  ) async {
    final log = <String>[];
    await _pumpToolbar(
      tester,
      PircTextSelectionToolbar(
        anchors: const TextSelectionToolbarAnchors(
          primaryAnchor: Offset(180, 230),
        ),
        buttonItems: [
          ContextMenuButtonItem(
            type: ContextMenuButtonType.delete,
            onPressed: () => log.add('delete'),
          ),
          ContextMenuButtonItem(
            type: ContextMenuButtonType.liveTextInput,
            onPressed: () => log.add('scan'),
          ),
        ],
      ),
      platform: TargetPlatform.macOS,
    );
    expect(find.text('Delete'), findsOneWidget);
    expect(find.text('Scan text'), findsOneWidget);
    await tester.tap(find.text('Delete'));
    await tester.tap(find.text('Scan text'));
    expect(log, ['delete', 'scan']);
  });

  testWidgets('stacked toolbars only dismiss the focused top layer on Esc', (
    tester,
  ) async {
    var bottomDismissed = 0;
    var topDismissed = 0;
    final items = _items([]);
    await _pumpToolbar(
      tester,
      Stack(
        fit: StackFit.expand,
        children: [
          PircTextSelectionToolbar(
            key: const ValueKey('bottom-toolbar'),
            anchors: const TextSelectionToolbarAnchors(
              primaryAnchor: Offset(180, 260),
            ),
            buttonItems: items,
            onDismiss: () => bottomDismissed++,
          ),
          PircTextSelectionToolbar(
            key: const ValueKey('top-toolbar'),
            anchors: const TextSelectionToolbarAnchors(
              primaryAnchor: Offset(180, 300),
            ),
            buttonItems: items,
            autofocusFirst: true,
            onDismiss: () => topDismissed++,
          ),
        ],
      ),
    );
    await tester.pump();
    expect(
      FocusManager.instance.primaryFocus?.context
          ?.findAncestorWidgetOfExactType<PircTextSelectionToolbar>()
          ?.key,
      const ValueKey('top-toolbar'),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(topDismissed, 1);
    expect(bottomDismissed, 0);
  });

  testWidgets(
    'stays above the keyboard safe area in a short landscape window and scrolls long labels',
    (tester) async {
      await _pumpToolbar(
        tester,
        PircTextSelectionToolbar(
          anchors: const TextSelectionToolbarAnchors(
            primaryAnchor: Offset(350, 120),
            secondaryAnchor: Offset(350, 140),
          ),
          buttonItems: [
            for (final label in [
              'Cut this selection and keep the rest of the draft',
              'Copy everything selected here',
              'Paste and attach clipboard images',
              'Share with a pot',
              'Search the web for this exact selection',
              'Select everything on this line',
              'Look up on this device',
              'Scan text from the camera',
            ])
              ContextMenuButtonItem(label: label, onPressed: () {}),
          ],
        ),
        size: const Size(700, 320),
        padding: const EdgeInsets.only(top: 24, bottom: 16),
        viewInsets: const EdgeInsets.only(bottom: 160),
      );
      expect(tester.takeException(), isNull);
      final rect = tester.getRect(
        find.byKey(const Key('pirc-selection-toolbar-surface')),
      );
      expect(rect.top, greaterThanOrEqualTo(32 - 0.01));
      expect(rect.bottom, lessThanOrEqualTo(320 - 160 - 8 + 0.01));
      expect(rect.height, lessThanOrEqualTo(120));
      final scrollable = tester.state<ScrollableState>(
        find.descendant(
          of: find.byType(PircTextSelectionToolbar),
          matching: find.byType(Scrollable),
        ),
      );
      expect(scrollable.position.maxScrollExtent, greaterThan(0));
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

  testWidgets('the apps of the phone are a list behind More', (tester) async {
    final log = <String>[];
    await _pumpToolbar(
      tester,
      PircTextSelectionToolbar(
        anchors: const TextSelectionToolbarAnchors(
          primaryAnchor: Offset(180, 400),
          secondaryAnchor: Offset(180, 430),
        ),
        buttonItems: [
          ..._items(log),
          ContextMenuButtonItem(
            type: ContextMenuButtonType.lookUp,
            onPressed: () => log.add('look up'),
          ),
          PircSelectionItem(
            label: 'Share message',
            onPressed: () => log.add('share'),
          ),
          for (var i = 1; i <= 10; i++)
            ContextMenuButtonItem(
              label: 'App $i',
              onPressed: () => log.add('app $i'),
            ),
        ],
      ),
      size: const Size(375, 760),
    );
    for (final label in [
      'Cut',
      'Copy',
      'Paste',
      'Select all',
      'Share message',
    ]) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    expect(find.textContaining('App '), findsNothing);

    await tester.tap(find.byKey(const Key('selection-more')));
    await tester.pumpAndSettle();
    expect(log, isEmpty);
    expect(find.text('Copy'), findsNothing);
    expect(find.text('App 1'), findsOneWidget);
    final surface = tester.getRect(
      find.byKey(const Key('pirc-selection-toolbar-surface')),
    );
    expect(surface.top, greaterThanOrEqualTo(0));
    expect(surface.bottom, lessThanOrEqualTo(760));
    // The last one is reached by scrolling.
    await tester.scrollUntilVisible(
      find.text('App 10'),
      60,
      scrollable: find.descendant(
        of: find.byType(PircTextSelectionToolbar),
        matching: find.byType(Scrollable),
      ),
    );
    await tester.tap(find.text('App 10'));
    await tester.pump();
    expect(log, ['app 10']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Copy of a selected part is confirmed', (tester) async {
    final toast = PircToastController();
    addTearDown(toast.dispose);
    final log = <String>[];
    await _pumpToolbar(
      tester,
      PircToastHost(
        controller: toast,
        copied: 'Copied',
        child: PircTextSelectionToolbar(
          anchors: const TextSelectionToolbarAnchors(
            primaryAnchor: Offset(180, 200),
          ),
          buttonItems: _items(log),
        ),
      ),
    );
    await tester.tap(find.text('Select all'));
    await tester.pump();
    expect(toast.current, isNull);
    await tester.tap(find.text('Copy'));
    await tester.pump();
    expect(toast.current!.message, 'Copied');
    expect(log, ['select all', 'copy']);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
  });
}
