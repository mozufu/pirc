import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/pirc_form_dialog_gallery.dart';

Future<ValueNotifier<String?>> _openForm(
  WidgetTester tester, {
  double width = 375,
  double height = 700,
  double textScale = 1,
  String title = 'New project',
  List<String> bends = const [],
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, height);
  addTearDown(tester.view.reset);
  final result = ValueNotifier<String?>(null);
  addTearDown(result.dispose);
  await tester.pumpWidget(
    MaterialApp(
      theme: PircTheme.of(Brightness.light),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(textScale)),
        child: PircMotionScope(
          preference: PircMotionPreference.reduced,
          child: child!,
        ),
      ),
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: FilledButton(
              key: const ValueKey('open-form'),
              onPressed: () async {
                result.value = await showDialog<String>(
                  context: context,
                  builder: (dialogContext) => PircFormDialog(
                    title: title,
                    cancelLabel: 'Cancel',
                    saveLabel: 'Add',
                    cancelKey: const ValueKey('form-cancel'),
                    saveKey: const ValueKey('form-save'),
                    onCancel: () => Navigator.pop(dialogContext),
                    onSave: () => Navigator.pop(dialogContext, 'saved'),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: PircSpacing.stackMd,
                      children: [
                        for (final (index, bend) in [
                          for (var i = 0; i < bends.length; i++) (i, bends[i]),
                        ])
                          TextField(
                            key: ValueKey('form-field-$bend'),
                            decoration: InputDecoration(labelText: bend),
                            maxLines: index == bends.length - 1 ? 3 : 1,
                          ),
                      ],
                    ),
                  ),
                );
              },
              child: const Text('Open form'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.byKey(const ValueKey('open-form')));
  await tester.pumpAndSettle();
  return result;
}

/// A sliver form of a header above 500 rows.
Future<void> _openList(
  WidgetTester tester, {
  required double width,
  required double height,
  double textScale = 1,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, height);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: PircTheme.of(Brightness.light),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: Builder(
        builder: (context) => Scaffold(
          body: FilledButton(
            key: const ValueKey('open-form'),
            onPressed: () => showDialog<void>(
              context: context,
              builder: (_) => PircFormDialog.slivers(
                title: 'Choose',
                cancelLabel: 'Cancel',
                saveLabel: 'Save',
                onCancel: null,
                onSave: null,
                dialogHeight: 600,
                header: const TextField(key: ValueKey('list-search')),
                slivers: [
                  SliverList.builder(
                    itemCount: 500,
                    itemBuilder: (_, i) =>
                        SizedBox(height: 48, child: Text('Row $i')),
                  ),
                ],
              ),
            ),
            child: const Text('Open form'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.byKey(const ValueKey('open-form')));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('phone form is full-screen, scrolls the focused field above '
      'the keyboard and returns Save once', (tester) async {
    final result = await _openForm(
      tester,
      bends: const ['Host', 'Name', 'Folder', 'Notes'],
    );
    expect(find.byKey(const ValueKey('pirc-form-fullscreen')), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.byKey(const ValueKey('pirc-form-header')), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('form-field-Folder')),
      '~/code/app',
    );
    await tester.pump();
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    final header = tester.getRect(
      find.byKey(const ValueKey('pirc-form-header')),
    );
    final field = tester.getRect(
      find.byKey(const ValueKey('form-field-Folder')),
    );
    expect(field.top, greaterThanOrEqualTo(header.bottom - 0.01));
    expect(field.bottom, lessThanOrEqualTo(400.01));
    expect(find.text('~/code/app'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(const ValueKey('form-save')));
    await tester.pumpAndSettle();
    expect(result.value, 'saved');
    expect(find.byKey(const ValueKey('pirc-form-fullscreen')), findsNothing);
  });

  testWidgets('phone Cancel, Escape and Back return null without saving', (
    tester,
  ) async {
    final result = await _openForm(tester, bends: const ['Name']);
    await tester.tap(find.byKey(const ValueKey('form-cancel')));
    await tester.pumpAndSettle();
    expect(result.value, isNull);
    expect(find.byKey(const ValueKey('pirc-form-fullscreen')), findsNothing);

    result.value = 'unchanged';
    await tester.tap(find.byKey(const ValueKey('open-form')));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('pirc-form-fullscreen')), findsNothing);
    expect(result.value, isNull);

    result.value = 'unchanged';
    await tester.tap(find.byKey(const ValueKey('open-form')));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('pirc-form-fullscreen')), findsNothing);
    expect(result.value, isNull);
  });

  testWidgets('tablet/desktop form is a centred limited-width dialog and '
      'keyboard activation saves', (tester) async {
    final result = await _openForm(
      tester,
      width: 834,
      height: 1112,
      bends: const ['Name'],
    );
    expect(find.byKey(const ValueKey('pirc-form-dialog')), findsOneWidget);
    expect(find.byKey(const ValueKey('pirc-form-fullscreen')), findsNothing);
    final card = tester.getRect(
      find
          .descendant(
            of: find.byType(AlertDialog),
            matching: find.byType(Material),
          )
          .first,
    );
    expect(card.width, lessThanOrEqualTo(520));
    expect(card.center.dx, closeTo(417, 0.5));
    expect(card.left, greaterThanOrEqualTo(PircSpacing.stackXl));
    expect(card.right, lessThanOrEqualTo(834 - PircSpacing.stackXl));
    await tester.tap(find.byKey(const ValueKey('form-save')));
    await tester.pumpAndSettle();
    expect(result.value, 'saved');
  });

  testWidgets('a dialog shows all of its first field\'s floating label', (
    tester,
  ) async {
    await _openForm(tester, width: 1280, height: 800, bends: ['Name']);
    await tester.enterText(find.byType(TextField), 'pirc');
    await tester.pumpAndSettle();
    final viewport = tester.getRect(
      find.byKey(const ValueKey('pirc-form-scroll')),
    );
    expect(
      tester.getRect(find.text('Name')).top,
      greaterThanOrEqualTo(viewport.top),
    );
  });

  testWidgets('tablet dialog keeps the focused field above the keyboard', (
    tester,
  ) async {
    await _openForm(
      tester,
      width: 834,
      height: 1112,
      bends: const ['Host', 'Name', 'Folder', 'Notes'],
    );
    expect(find.byKey(const ValueKey('pirc-form-dialog')), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('form-field-Folder')),
      '~/code/app',
    );
    await tester.pump();
    tester.view.viewInsets = const FakeViewPadding(bottom: 400);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    final field = tester.getRect(
      find.byKey(const ValueKey('form-field-Folder')),
    );
    expect(field.bottom, lessThanOrEqualTo(712.01));
    final card = tester.getRect(
      find
          .descendant(
            of: find.byType(AlertDialog),
            matching: find.byType(Material),
          )
          .first,
    );
    expect(card.top, greaterThanOrEqualTo(0));
    expect(card.bottom, lessThanOrEqualTo(712.01));
    expect(card.center.dx, closeTo(417, 0.5));
    expect(tester.takeException(), isNull);
  });

  testWidgets('limited height uses the full-screen form without overflow', (
    tester,
  ) async {
    await _openForm(
      tester,
      width: 812,
      height: 375,
      bends: const ['Host', 'Name', 'Folder', 'Notes'],
    );
    expect(find.byKey(const ValueKey('pirc-form-fullscreen')), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.byKey(const ValueKey('form-save')), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('form-field-Folder')),
      '~/code/app',
    );
    await tester.pump();
    tester.view.viewInsets = const FakeViewPadding(bottom: 120);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    final header = tester.getRect(
      find.byKey(const ValueKey('pirc-form-header')),
    );
    final field = tester.getRect(
      find.byKey(const ValueKey('form-field-Folder')),
    );
    expect(field.top, greaterThanOrEqualTo(header.bottom - 0.01));
    expect(field.bottom, lessThanOrEqualTo(255.01));
    expect(tester.takeException(), isNull);
  });

  testWidgets('large text keeps header actions and fields usable', (
    tester,
  ) async {
    await _openForm(tester, textScale: 2, bends: const ['Host', 'Name']);
    expect(find.byKey(const ValueKey('pirc-form-fullscreen')), findsOneWidget);
    expect(find.byKey(const ValueKey('form-cancel')), findsOneWidget);
    expect(find.byKey(const ValueKey('form-save')), findsOneWidget);
    expect(find.byKey(const ValueKey('form-field-Host')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'narrow phone with large text and a long title does not overlap',
    (tester) async {
      await _openForm(
        tester,
        width: 320,
        height: 568,
        textScale: 2,
        title: 'New agent task',
        bends: const ['Host', 'Name'],
      );
      expect(
        find.byKey(const ValueKey('pirc-form-fullscreen')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('form-cancel')), findsOneWidget);
      expect(find.byKey(const ValueKey('form-save')), findsOneWidget);
      expect(find.byKey(const ValueKey('pirc-form-title')), findsOneWidget);
      final header = tester.getRect(
        find.byKey(const ValueKey('pirc-form-header')),
      );
      final cancel = tester.getRect(find.byKey(const ValueKey('form-cancel')));
      final save = tester.getRect(find.byKey(const ValueKey('form-save')));
      expect(cancel.right, lessThanOrEqualTo(save.left));
      expect(header.bottom, greaterThanOrEqualTo(cancel.bottom));
      expect(header.bottom, greaterThanOrEqualTo(save.bottom));
      expect(tester.takeException(), isNull);
    },
  );

  for (final (width, height) in const [(375.0, 700.0), (1300.0, 900.0)]) {
    testWidgets('a sliver form builds only what it shows and keeps its header '
        'at ${width.toInt()}x${height.toInt()}', (tester) async {
      await _openList(tester, width: width, height: height);
      expect(find.text('Row 0'), findsOneWidget);
      expect(find.text('Row 100'), findsNothing);
      final before = tester.getRect(find.byKey(const ValueKey('list-search')));
      await tester.drag(find.text('Row 3'), const Offset(0, -2000));
      await tester.pumpAndSettle();
      expect(find.text('Row 0'), findsNothing);
      expect(tester.getRect(find.byKey(const ValueKey('list-search'))), before);
      expect(tester.takeException(), isNull);
    });
  }

  for (final (name, width, height, textScale) in const [
    ('a low window', 640.0, 300.0, 1.0),
    ('very large text', 375.0, 700.0, 2.0),
  ]) {
    testWidgets('the header of a sliver form scrolls with the list in $name', (
      tester,
    ) async {
      await _openList(
        tester,
        width: width,
        height: height,
        textScale: textScale,
      );
      expect(find.byKey(const ValueKey('list-search')), findsOneWidget);
      await tester.drag(find.text('Row 0'), const Offset(0, -2000));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('list-search')), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  for (final width in const [375.0, 1300.0]) {
    testWidgets('a form without a primary action has only Cancel '
        'at ${width.toInt()}', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 900);
      addTearDown(tester.view.reset);
      var cancelled = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: PircTheme.of(Brightness.light),
          home: PircFormDialog(
            title: 'Waiting',
            cancelLabel: 'Cancel',
            saveLabel: null,
            onCancel: () => cancelled++,
            onSave: null,
            child: const Text('Body'),
          ),
        ),
      );
      expect(find.byType(FilledButton), findsNothing);
      if (width < 600) {
        // The title stays in the middle without a button on its right.
        expect(tester.getCenter(find.text('Waiting')).dx, width / 2);
      }
      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      expect(cancelled, 1);
    });
  }

  test('gallery fixture names the shared component', () {
    expect(PircFormDialog, isNotNull);
    expect(pircFormDialogGallerySample, isNotNull);
  });
}
