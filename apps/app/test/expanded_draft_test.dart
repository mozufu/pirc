import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/l10n/app_localizations.dart';
import 'package:pirc_app/src/expanded_draft.dart';
import 'package:pirc_app/src/render_bridge.dart';
import 'package:pirc_ui/pirc_ui.dart';

Widget _host(Widget child) => PircMotionScope(
  preference: PircMotionPreference.off,
  child: MaterialApp(
    theme: appTheme(Brightness.light),
    locale: const Locale('en'),
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    home: Scaffold(body: child),
  ),
);

void main() {
  testWidgets('expanded draft preserves draft, selection, composition and '
      'focus, syncs edits and closes with Escape', (tester) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    final changed = <String>[];
    final focus = FocusNode();
    addTearDown(focus.dispose);
    await tester.pumpWidget(
      _host(
        Center(
          child: TextField(
            key: const ValueKey('source'),
            controller: controller,
            focusNode: focus,
            maxLines: null,
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('source')));
    await tester.pump();
    controller.value = const TextEditingValue(
      text: '第一行第二行',
      selection: TextSelection(baseOffset: 1, extentOffset: 4),
      composing: TextRange(start: 0, end: 3),
    );
    await tester.pump();
    expect(focus.hasFocus, isTrue);

    final opened = showExpandedDraft(
      tester.element(find.byKey(const ValueKey('source'))),
      controller: controller,
      onChanged: changed.add,
    );
    await tester.pump();
    await tester.pumpAndSettle();
    expect(find.byKey(expandedDraftKey), findsOneWidget);
    final editor = tester.widget<TextField>(find.byKey(expandedDraftFieldKey));
    expect(editor.controller!.text, '第一行第二行');
    expect(
      editor.controller!.selection,
      const TextSelection(baseOffset: 1, extentOffset: 4),
    );
    expect(
      editor.controller!.value.composing,
      const TextRange(start: 0, end: 3),
    );
    expect(editor.focusNode!.hasFocus, isTrue);
    expect(controller.value, editor.controller!.value);

    await tester.enterText(find.byKey(expandedDraftFieldKey), '更新后的草稿');
    await tester.pump();
    expect(controller.text, '更新后的草稿');
    expect(changed, ['更新后的草稿']);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byKey(expandedDraftKey), findsNothing);
    expect(controller.text, '更新后的草稿');
    expect(changed, ['更新后的草稿']);
    expect(focus.hasFocus, isTrue);
    await opened;
  });

  testWidgets('expanded draft closes with system Back and keeps the draft', (
    tester,
  ) async {
    final controller = TextEditingController(text: 'Keep this');
    controller.selection = const TextSelection.collapsed(offset: 4);
    addTearDown(controller.dispose);
    final focus = FocusNode();
    addTearDown(focus.dispose);
    await tester.pumpWidget(
      _host(
        TextField(
          key: const ValueKey('source'),
          controller: controller,
          focusNode: focus,
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('source')));
    await tester.pump();
    controller.selection = const TextSelection.collapsed(offset: 4);
    await tester.pump();
    final opened = showExpandedDraft(
      tester.element(find.byKey(const ValueKey('source'))),
      controller: controller,
      onChanged: (_) {},
    );
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextField>(find.byKey(expandedDraftFieldKey))
          .controller!
          .selection,
      const TextSelection.collapsed(offset: 4),
    );
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byKey(expandedDraftKey), findsNothing);
    expect(controller.text, 'Keep this');
    expect(controller.selection, const TextSelection.collapsed(offset: 4));
    expect(focus.hasFocus, isTrue);
    await opened;
  });

  test('visual line count follows newlines and width', () {
    const style = TextStyle(fontSize: 16, height: 24 / 16);
    expect(
      draftVisualLineCount(
        'one\ntwo\nthree\nfour',
        style: style,
        maxWidth: 400,
        textDirection: TextDirection.ltr,
      ),
      4,
    );
    expect(
      draftVisualLineCount(
        'one two three four five six seven eight nine ten eleven twelve',
        style: style,
        maxWidth: 80,
        textDirection: TextDirection.ltr,
      ),
      greaterThanOrEqualTo(4),
    );
    expect(
      draftVisualLineCount(
        '',
        style: style,
        maxWidth: 400,
        textDirection: TextDirection.ltr,
      ),
      0,
    );
  });
}
