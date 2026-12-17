import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_ui/pirc_ui.dart';
import 'package:pirc_app/src/platform/files.dart';

import 'support/harness.dart';
import 'support/session_fixture.dart';

final _png = Uint8List.fromList([0x89, 0x50, 0x4e, 0x47]);

PickedFile _image(String name) =>
    PickedFile(name: name, mimeType: 'image/png', bytes: _png);

Future<FakeFilesPlatform> _openComposer(
  WidgetTester tester, {
  FilePick clipboard = FilePick.empty,
}) async {
  final files = FakeFilesPlatform(clipboard: clipboard);
  final session = FixtureSession('joined-mid-stream.json');
  await pumpApp(
    tester,
    gateway: session.install(),
    location: '/work?open=s2',
    files: files,
  );
  return files;
}

EditableTextState _composerField(WidgetTester tester) =>
    tester.state<EditableTextState>(
      find.descendant(
        of: find.byKey(const Key('composer-field')),
        matching: find.byType(EditableText),
      ),
    );

void _mockClipboard(
  WidgetTester tester,
  String? text, {
  void Function(String? text)? onSet,
}) {
  String? current = text;
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (call) async {
      switch (call.method) {
        case 'Clipboard.getData':
          return current == null ? null : {'text': current};
        case 'Clipboard.hasStrings':
          return {'value': current != null};
        case 'Clipboard.setData':
          current = (call.arguments as Map?)?['text'] as String?;
          onSet?.call(current);
          return null;
        default:
          return null;
      }
    },
  );
  addTearDown(
    () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      null,
    ),
  );
}

void main() {
  group('composer selection toolbar', () {
    appTest('custom Paste attaches images and pastes text once', (
      tester,
    ) async {
      final files = await _openComposer(
        tester,
        clipboard: FilePick(files: [_image('cat.png')]),
      );
      _mockClipboard(tester, 'see');
      await tester.tap(find.byKey(const Key('composer-field')));
      await tester.pumpAndSettle();
      _composerField(tester).showToolbar();
      await tester.pumpAndSettle();

      expect(find.byType(PircTextSelectionToolbar), findsOneWidget);
      expect(find.byType(AdaptiveTextSelectionToolbar), findsNothing);
      expect(find.text('Paste'), findsOneWidget);
      final semantics = tester.ensureSemantics();
      expect(find.bySemanticsLabel('Paste'), findsOneWidget);
      semantics.dispose();

      await tester.tap(find.text('Paste'));
      await tester.pumpAndSettle();
      expect(find.byType(PircTextSelectionToolbar), findsNothing);
      expect(find.byType(AdaptiveTextSelectionToolbar), findsNothing);
      expect(
        find.ancestor(
          of: find.text('cat.png'),
          matching: find.byType(InputChip),
        ),
        findsOneWidget,
      );
      expect(_composerField(tester).textEditingValue.text, 'see');
      expect(files.clipboardReads, 1);
      expect(_composerField(tester).widget.focusNode.hasFocus, isTrue);
    });

    appTest('cancel with Escape closes the styled menu without pasting', (
      tester,
    ) async {
      final files = await _openComposer(
        tester,
        clipboard: FilePick(files: [_image('cancel.png')]),
      );
      _mockClipboard(tester, 'not pasted');
      await tester.tap(find.byKey(const Key('composer-field')));
      await tester.pumpAndSettle();
      _composerField(tester).showToolbar();
      await tester.pumpAndSettle();
      expect(find.byType(PircTextSelectionToolbar), findsOneWidget);
      expect(find.text('Paste'), findsOneWidget);

      // The menu is a focused layer of its own: Escape cancels it only while
      // focus is inside it, and returns focus to the composer field.
      final menuPaste = find.descendant(
        of: find.byType(PircTextSelectionToolbar),
        matching: find.text('Paste'),
      );
      Focus.of(tester.element(menuPaste)).requestFocus();
      await tester.pump();
      expect(
        FocusManager.instance.primaryFocus?.context
            ?.findAncestorWidgetOfExactType<PircTextSelectionToolbar>(),
        isNotNull,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(PircTextSelectionToolbar), findsNothing);
      expect(find.byType(InputChip), findsNothing);
      expect(_composerField(tester).textEditingValue.text, isEmpty);
      expect(files.clipboardReads, 0);
      expect(_composerField(tester).widget.focusNode.hasFocus, isTrue);
    });

    appTest(
      'without the files channel the standard editable fallback is styled',
      (tester) async {
        final session = FixtureSession('joined-mid-stream.json');
        await pumpApp(
          tester,
          gateway: session.install(),
          location: '/work?open=s2',
        );
        String? copied;
        _mockClipboard(tester, 'pasted words', onSet: (text) => copied = text);
        await tester.tap(find.byKey(const Key('composer-field')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('composer-field')),
          'hello',
        );
        final state = _composerField(tester);
        state.widget.controller.selection = const TextSelection(
          baseOffset: 0,
          extentOffset: 5,
        );
        await tester.pump();
        state.showToolbar();
        await tester.pumpAndSettle();

        expect(find.byType(PircTextSelectionToolbar), findsOneWidget);
        expect(find.byType(AdaptiveTextSelectionToolbar), findsNothing);
        final context = tester.element(find.byType(PircTextSelectionToolbar));
        final copyLabel = PircTextSelectionToolbar.labelFor(
          context,
          const ContextMenuButtonItem(
            onPressed: null,
            type: ContextMenuButtonType.copy,
          ),
        );
        final pasteLabel = PircTextSelectionToolbar.labelFor(
          context,
          const ContextMenuButtonItem(
            onPressed: null,
            type: ContextMenuButtonType.paste,
          ),
        );
        expect(find.text(copyLabel), findsOneWidget);
        expect(find.text(pasteLabel), findsOneWidget);

        await tester.tap(find.text(copyLabel));
        await tester.pumpAndSettle();
        expect(find.byType(PircTextSelectionToolbar), findsNothing);
        expect(copied, 'hello');
        expect(_composerField(tester).textEditingValue.text, 'hello');
        final selection = _composerField(tester).textEditingValue.selection;
        if (defaultTargetPlatform == TargetPlatform.android ||
            defaultTargetPlatform == TargetPlatform.fuchsia) {
          // Android/Fuchsia collapse the selection after a toolbar action.
          expect(selection.isCollapsed, isTrue);
          expect(selection.baseOffset, 5);
        } else {
          expect(selection.baseOffset, 0);
          expect(selection.extentOffset, 5);
        }

        // Reopen with the caret at the end and paste through the standard
        // fallback. Copy replaced the clipboard with the selected text.
        final field = _composerField(tester);
        field.widget.controller.selection = const TextSelection.collapsed(
          offset: 5,
        );
        await tester.pump();
        field.showToolbar();
        await tester.pumpAndSettle();
        expect(find.text(pasteLabel), findsOneWidget);
        await tester.tap(find.text(pasteLabel));
        await tester.pumpAndSettle();
        expect(find.byType(PircTextSelectionToolbar), findsNothing);
        expect(_composerField(tester).textEditingValue.text, 'hellohello');
        expect(_composerField(tester).widget.focusNode.hasFocus, isTrue);
      },
    );
  });
}
