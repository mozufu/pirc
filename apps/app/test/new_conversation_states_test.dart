import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/composer/composer_drafts.dart';
import 'package:pirc_app/src/expanded_draft.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_app/src/work/composer/attachments.dart';

import 'support/harness.dart';
import 'support/work_fixtures.dart';

Future<ProviderContainer> _open(
  WidgetTester tester, {
  double width = 375,
  double height = 812,
  List overrides = const [],
}) async {
  final gateway = WorkFixture().install();
  gateway.json['GET /api/models'] = (_) => {'models': <Object?>[]};
  return pumpApp(
    tester,
    gateway: gateway,
    width: width,
    height: height,
    location: '/work?open=new',
    overrides: overrides,
    reduceMotion: true,
  );
}

Finder _chip(String name) =>
    find.ancestor(of: find.text(name), matching: find.byType(InputChip));

Finder _editable(WidgetTester tester, Finder field) =>
    find.descendant(of: field, matching: find.byType(EditableText));

void main() {
  appTest('new conversation is one compact row until focus, draft or '
      'attachment', (tester) async {
    await _open(tester);
    final field = find.byKey(const Key('new-conversation-field'));
    final attach = find.byTooltip('Attach files');
    final send = find.byTooltip('Send');

    expect(field, findsOneWidget);
    expect(attach, findsOneWidget);
    expect(send, findsOneWidget);
    expect(find.text('Default model'), findsNothing);
    expect(find.byKey(expandDraftButtonKey), findsNothing);
    expect(tester.getSize(field).height, closeTo(52, 0.01));
    final fieldRect = tester.getRect(field);
    for (final target in [attach, send]) {
      final rect = tester.getRect(target);
      expect(rect.top, greaterThanOrEqualTo(fieldRect.top - 0.01));
      expect(rect.bottom, lessThanOrEqualTo(fieldRect.bottom + 0.01));
    }
    final editable = tester.state<EditableTextState>(_editable(tester, field));

    await tester.tap(field);
    await tester.pumpAndSettle();
    expect(find.text('Default model'), findsOneWidget);
    expect(attach, findsOneWidget);
    expect(send, findsOneWidget);
    final model = find.widgetWithText(TextButton, 'Default model');
    expect(
      tester.getRect(model).top,
      greaterThanOrEqualTo(tester.getRect(field).bottom - 0.01),
    );
    expect(
      tester.state<EditableTextState>(_editable(tester, field)),
      same(editable),
    );
    expect(
      tester
          .state<EditableTextState>(_editable(tester, field))
          .widget
          .focusNode
          .hasFocus,
      isTrue,
    );

    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    expect(find.text('Default model'), findsNothing);
    expect(
      tester.state<EditableTextState>(_editable(tester, field)),
      same(editable),
    );

    // A draft keeps the editing tools open without focus.
    await tester.enterText(field, 'A draft');
    await tester.pump();
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    expect(find.text('Default model'), findsOneWidget);
    expect(find.byTooltip('Attach files'), findsOneWidget);

    final controller = tester.widget<TextField>(field).controller!;
    controller.value = TextEditingValue.empty;
    await tester.pumpAndSettle();
    expect(find.text('Default model'), findsNothing);
    expect(field, findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  appTest('caret moves do not rebuild the composer and width changes '
      'remeasure the draft', (tester) async {
    await _open(tester);
    final field = find.byKey(const Key('new-conversation-field'));
    await tester.tap(field);
    await tester.pumpAndSettle();
    final controller = tester.widget<TextField>(field).controller!;
    controller.value = TextEditingValue(
      text: List.filled(20, 'line').join('\n'),
      selection: const TextSelection.collapsed(offset: 0),
    );
    await tester.pump();
    expect(find.byKey(expandDraftButtonKey), findsOneWidget);

    final counts = <String, int>{};
    debugOnRebuildDirtyWidget = (element, _) {
      final name = element.widget.runtimeType.toString();
      counts[name] = (counts[name] ?? 0) + 1;
    };
    try {
      controller.selection = const TextSelection.collapsed(offset: 6);
      await tester.pump();
    } finally {
      debugOnRebuildDirtyWidget = null;
    }
    expect(counts['NewConversationScreen'] ?? 0, 0);
    expect(counts['ValueListenableBuilder<TextEditingValue>'] ?? 0, 0);

    final style = Theme.of(tester.element(field)).textTheme.bodyLarge!;
    final scaler = MediaQuery.textScalerOf(tester.element(field));
    var wrapped = '';
    while (draftVisualLineCount(
          wrapped,
          style: style,
          maxWidth: 311,
          textDirection: TextDirection.ltr,
          textScaler: scaler,
        ) <
        expandedDraftLineThreshold) {
      wrapped += 'word ';
    }
    controller.value = TextEditingValue(
      text: wrapped,
      selection: TextSelection.collapsed(offset: wrapped.length),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(expandDraftButtonKey), findsOneWidget);

    tester.view.physicalSize = const Size(1300, 812);
    await tester.pumpAndSettle();
    expect(find.byKey(expandDraftButtonKey), findsNothing);

    tester.view.physicalSize = const Size(375, 812);
    await tester.pumpAndSettle();
    expect(find.byKey(expandDraftButtonKey), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  appTest('external draft clearing resets text and expanded state', (
    tester,
  ) async {
    final container = await _open(tester);
    final field = find.byKey(const Key('new-conversation-field'));
    await tester.enterText(field, 'one\ntwo\nthree\nfour');
    await tester.pumpAndSettle();
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    expect(find.byKey(expandDraftButtonKey), findsOneWidget);
    expect(find.text('Default model'), findsOneWidget);

    container.read(composerDraftsProvider).clearAll();
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(field).controller!.text, isEmpty);
    expect(find.byKey(expandDraftButtonKey), findsNothing);
    expect(find.text('Default model'), findsNothing);
    expect(field, findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  appTest('new conversation expands for an attachment and compacts when it is '
      'removed', (tester) async {
    await _open(
      tester,
      overrides: [
        filePickerProvider.overrideWithValue(
          () async => AttachmentPick([
            PendingAttachment(
              id: 'n1',
              name: 'note.png',
              mimeType: 'image/png',
              bytes: Uint8List(2),
            ),
          ]),
        ),
      ],
    );
    final field = find.byKey(const Key('new-conversation-field'));
    expect(find.text('Default model'), findsNothing);

    await tester.tap(find.byTooltip('Attach files'));
    await tester.pumpAndSettle();
    expect(_chip('note.png'), findsOneWidget);
    expect(find.text('Default model'), findsOneWidget);
    expect(
      tester.getRect(find.text('Default model')).top,
      greaterThanOrEqualTo(tester.getRect(field).bottom - 0.01),
    );

    tester.widget<InputChip>(_chip('note.png')).onDeleted!();
    await tester.pumpAndSettle();
    expect(_chip('note.png'), findsNothing);
    expect(find.text('Default model'), findsNothing);
    expect(field, findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  appTest('long draft opens the larger editor with draft, selection, '
      'composition and focus kept', (tester) async {
    await _open(tester);
    final field = find.byKey(const Key('new-conversation-field'));
    await tester.enterText(field, 'one\ntwo\nthree');
    await tester.pumpAndSettle();
    expect(find.byKey(expandDraftButtonKey), findsNothing);

    await tester.enterText(field, 'one\ntwo\nthree\nfour');
    await tester.pumpAndSettle();
    expect(find.byKey(expandDraftButtonKey), findsOneWidget);
    expect(find.byTooltip('Expand draft'), findsOneWidget);

    final controller = tester.widget<TextField>(field).controller!;
    const value = TextEditingValue(
      text: '第一行\n第二行\n第三行\n第四行',
      selection: TextSelection(baseOffset: 2, extentOffset: 5),
      composing: TextRange(start: 0, end: 4),
    );
    controller.value = value;
    await tester.pump();
    final editable = tester.state<EditableTextState>(_editable(tester, field));

    await tester.tap(find.byKey(expandDraftButtonKey));
    await tester.pumpAndSettle();
    expect(find.byKey(expandedDraftKey), findsOneWidget);
    final editor = tester.widget<TextField>(find.byKey(expandedDraftFieldKey));
    expect(editor.controller!.text, value.text);
    expect(editor.controller!.selection, value.selection);
    expect(editor.controller!.value.composing, value.composing);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byKey(expandedDraftKey), findsNothing);
    expect(controller.text, value.text);
    expect(controller.selection, value.selection);
    expect(controller.value.composing, value.composing);
    expect(
      tester.state<EditableTextState>(_editable(tester, field)),
      same(editable),
    );
    expect(
      tester
          .state<EditableTextState>(_editable(tester, field))
          .widget
          .focusNode
          .hasFocus,
      isTrue,
    );

    await tester.tap(find.byKey(expandDraftButtonKey));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(expandedDraftFieldKey),
      'Changed\nline\nthree\nfour\nfive',
    );
    await tester.pump();
    await tester.tap(find.byKey(expandedDraftDoneKey));
    await tester.pumpAndSettle();
    expect(find.byKey(expandedDraftKey), findsNothing);
    expect(controller.text, 'Changed\nline\nthree\nfour\nfive');
    expect(find.byKey(expandDraftButtonKey), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  appTest('narrow large-text new conversation stays in bounds with keyboard', (
    tester,
  ) async {
    final container = await _open(tester, width: 320, height: 640);
    container.read(textScaleProvider.notifier).select(1.3);
    await tester.pumpAndSettle();
    final field = find.byKey(const Key('new-conversation-field'));
    expect(tester.takeException(), isNull);
    expect(tester.getRect(field).right, lessThanOrEqualTo(320));
    await tester.tap(field);
    await tester.pumpAndSettle();
    await tester.enterText(
      field,
      'A narrow wrapped draft that reaches several lines without overflowing '
      'the new conversation composer and its tools row at large text.',
    );
    await tester.pumpAndSettle();
    tester.view.viewInsets = const FakeViewPadding(bottom: 260);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    expect(find.text('Default model'), findsOneWidget);
    expect(find.byKey(expandDraftButtonKey), findsOneWidget);
    expect(tester.takeException(), isNull);
    for (final target in [
      field,
      find.byTooltip('Attach files'),
      find.byTooltip('Send'),
      find.byKey(expandDraftButtonKey),
    ]) {
      expect(target.hitTestable(), findsOneWidget);
      final rect = tester.getRect(target);
      expect(rect.left, greaterThanOrEqualTo(0));
      expect(rect.right, lessThanOrEqualTo(320 + 0.01));
      expect(rect.bottom, lessThanOrEqualTo(640 - 260 + 0.01));
    }
  });
}
