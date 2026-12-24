import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/l10n/app_localizations.dart';
import 'package:pirc_app/src/chat/thread_view.dart';
import 'package:pirc_app/src/expanded_draft.dart';
import 'package:pirc_app/src/render_bridge.dart';
import 'package:pirc_ui/pirc_ui.dart';

const _shell = ValueKey('thread-composer-shell');
const _field = ValueKey('thread-composer-field');
const _send = ValueKey('thread-send');

Widget _host(
  Widget child, {
  Size size = const Size(375, 812),
  PircMotionPreference motion = PircMotionPreference.off,
  ThemeData? theme,
}) => PircMotionScope(
  preference: motion,
  child: MaterialApp(
    theme: theme ?? appTheme(Brightness.light),
    locale: const Locale('en'),
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    builder: (context, child) {
      final media = MediaQuery.of(context);
      return MediaQuery(
        data: media.copyWith(size: size),
        child: child!,
      );
    },
    home: Scaffold(
      body: Align(alignment: Alignment.bottomCenter, child: child),
    ),
  ),
);

Future<void> _setView(WidgetTester tester, Size size) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
}

void main() {
  testWidgets('expansion keeps Stop fixed and live between frames', (
    tester,
  ) async {
    await _setView(tester, const Size(375, 812));
    var stops = 0;
    await tester.pumpWidget(
      _host(
        ThreadComposer(
          hint: 'Message',
          onSend: (_) async => true,
          onStop: () => stops++,
        ),
        motion: PircMotionPreference.full,
      ),
    );
    final button = find.byKey(_send);
    final start = tester.getRect(button);
    await tester.tap(find.byKey(_field));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    expect(
      tester.getSize(find.byKey(_shell)).height,
      inExclusiveRange(52, 100),
    );
    expect(tester.getRect(button), start);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(stops, 1);
  });

  testWidgets(
    'chat composer collapses to a single row and expands on focus or content',
    (tester) async {
      await _setView(tester, const Size(375, 812));
      final controller = TextEditingController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _host(
          ThreadComposer(
            hint: 'Message',
            controller: controller,
            onSend: (_) async => true,
          ),
        ),
      );
      final field = find.byKey(_field);
      expect(tester.getSize(find.byKey(_shell)).height, closeTo(52, 1));
      expect(find.byKey(_send).hitTestable(), findsOneWidget);

      await tester.tap(field);
      await tester.pump();
      expect(
        tester.getSize(find.byKey(_shell)).height,
        inInclusiveRange(92, 100),
      );

      await tester.enterText(field, 'first\nsecond');
      await tester.pump();
      expect(tester.getSize(find.byKey(_shell)).height, greaterThan(100));

      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();
      expect(
        tester.getSize(find.byKey(_shell)).height,
        greaterThan(100),
        reason: 'a draft keeps the expanded composer',
      );

      controller.clear();
      await tester.pump();
      expect(tester.getSize(find.byKey(_shell)).height, closeTo(52, 1));
    },
  );

  testWidgets('stop stays reachable while the chat composer is collapsed', (
    tester,
  ) async {
    await _setView(tester, const Size(375, 812));
    var stops = 0;
    await tester.pumpWidget(
      _host(
        ThreadComposer(
          hint: 'Message',
          onSend: (_) async => true,
          onStop: () => stops++,
        ),
      ),
    );
    expect(tester.getSize(find.byKey(_shell)).height, closeTo(52, 1));
    final stop = find.byKey(_send);
    expect(stop.hitTestable(), findsOneWidget);
    expect(find.byTooltip('Stop this reply'), findsOneWidget);
    await tester.tap(stop);
    await tester.pump();
    expect(stops, 1);
  });

  testWidgets(
    'drafts with many newlines offer the larger editor and caret moves do '
    'not rebuild the composer',
    (tester) async {
      await _setView(tester, const Size(375, 812));
      final controller = TextEditingController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _host(
          ThreadComposer(
            hint: 'Message',
            controller: controller,
            onSend: (_) async => true,
          ),
        ),
      );
      final field = find.byKey(_field);
      await tester.tap(field);
      await tester.pump();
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
      expect(counts['ThreadComposer'] ?? 0, 0);
    },
  );

  testWidgets('the draft is measured in the style the field draws it with', (
    tester,
  ) async {
    await _setView(tester, const Size(375, 812));
    // A theme whose text is far wider than the composer's own overrides say:
    // the line count is right only if it starts from the theme too.
    final base = appTheme(Brightness.light);
    final wide = base.copyWith(
      textTheme: base.textTheme.copyWith(
        bodyLarge: base.textTheme.bodyLarge!.copyWith(letterSpacing: 30),
      ),
    );
    await tester.pumpWidget(
      _host(
        ThreadComposer(hint: 'Message', onSend: (_) async => true),
        theme: wide,
      ),
    );
    await tester.tap(find.byKey(_field));
    await tester.pump();
    await tester.enterText(find.byKey(_field), 'a' * 30);
    await tester.pump();
    expect(find.byKey(expandDraftButtonKey), findsOneWidget);
  });

  testWidgets(
    'four visual lines offer the larger editor and keep draft, composition, '
    'selection and focus through Escape',
    (tester) async {
      await _setView(tester, const Size(375, 812));
      final controller = TextEditingController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _host(
          ThreadComposer(
            hint: 'Message',
            controller: controller,
            onSend: (_) async => true,
          ),
        ),
      );
      final field = find.byKey(_field);
      await tester.tap(field);
      await tester.pump();
      await tester.enterText(field, 'one\ntwo\nthree');
      await tester.pump();
      expect(find.byKey(expandDraftButtonKey), findsNothing);

      controller.value = const TextEditingValue(
        text: 'one\ntwo\nthree\nfour',
        selection: TextSelection(baseOffset: 2, extentOffset: 6),
        composing: TextRange(start: 0, end: 3),
      );
      await tester.pump();
      expect(find.byKey(expandDraftButtonKey), findsOneWidget);
      expect(find.byTooltip('Expand draft'), findsOneWidget);

      await tester.tap(find.byKey(expandDraftButtonKey));
      await tester.pumpAndSettle();
      expect(find.byKey(expandedDraftKey), findsOneWidget);
      final editor = tester.widget<TextField>(
        find.byKey(expandedDraftFieldKey),
      );
      expect(editor.controller!.text, controller.text);
      expect(editor.controller!.selection, controller.selection);
      expect(editor.controller!.value.composing, controller.value.composing);
      expect(
        controller.selection,
        const TextSelection(baseOffset: 2, extentOffset: 6),
      );
      expect(controller.value.composing, const TextRange(start: 0, end: 3));
      expect(editor.focusNode!.hasFocus, isTrue);

      await tester.enterText(find.byKey(expandedDraftFieldKey), 'edited\ntext');
      await tester.pump();
      expect(controller.text, 'edited\ntext');

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byKey(expandedDraftKey), findsNothing);
      expect(controller.text, 'edited\ntext');
      expect(tester.widget<TextField>(field).controller!.text, 'edited\ntext');
      final editable = tester.widget<EditableText>(
        find.descendant(of: field, matching: find.byType(EditableText)),
      );
      expect(editable.focusNode.hasFocus, isTrue);
    },
  );

  testWidgets('system Back closes the larger editor and returns focus', (
    tester,
  ) async {
    await _setView(tester, const Size(375, 812));
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _host(
        ThreadComposer(
          hint: 'Message',
          controller: controller,
          onSend: (_) async => true,
        ),
      ),
    );
    final field = find.byKey(_field);
    await tester.enterText(field, 'one\ntwo\nthree\nfour');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(expandDraftButtonKey));
    await tester.pumpAndSettle();
    expect(find.byKey(expandedDraftKey), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byKey(expandedDraftKey), findsNothing);
    expect(controller.text, 'one\ntwo\nthree\nfour');
    final editable = tester.widget<EditableText>(
      find.descendant(of: field, matching: find.byType(EditableText)),
    );
    expect(editable.focusNode.hasFocus, isTrue);
  });
}
