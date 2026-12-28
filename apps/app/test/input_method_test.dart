import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/l10n/app_localizations.dart';
import 'package:pirc_app/src/chat/thread_view.dart';
import 'package:pirc_app/src/composer/composer_drafts.dart';
import 'package:pirc_app/src/expanded_draft.dart';
import 'package:pirc_app/src/render_bridge.dart';

const _composing = TextEditingValue(
  text: 'ni',
  selection: TextSelection.collapsed(offset: 2),
  composing: TextRange(start: 0, end: 2),
);

Widget _host(Widget child) => MaterialApp(
  theme: appTheme(Brightness.light),
  locale: const Locale('en'),
  supportedLocales: AppLocalizations.supportedLocales,
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  home: Scaffold(
    body: Column(
      children: [
        const Expanded(child: SizedBox.expand()),
        child,
      ],
    ),
  ),
);

final _field = find.byKey(const ValueKey('thread-composer-field'));

Future<TextEditingController> _compose(WidgetTester tester) async {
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
  await tester.tap(_field);
  await tester.pump();
  tester.testTextInput.updateEditingValue(_composing);
  await tester.pump();
  expect(controller.value.composing, _composing.composing);
  return controller;
}

/// The value the input method was last given, on any connection.
Map<Object?, Object?> _given(WidgetTester tester) =>
    tester.testTextInput.editingState!;

void main() {
  group('leaving a field while composing', () {
    Future<void> expectEnded(
      WidgetTester tester,
      TextEditingController controller,
    ) async {
      expect(controller.text, 'ni');
      expect(controller.value.composing, TextRange.empty);
      await tester.tap(_field);
      await tester.pumpAndSettle();
      expect(_given(tester)['text'], 'ni');
      expect(_given(tester)['composingBase'], -1);
    }

    testWidgets('a click elsewhere ends the composition and keeps its text', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      final controller = await _compose(tester);
      await tester.tapAt(const Offset(20, 20), kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      await expectEnded(tester, controller);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('leaving the window ends the composition', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      FocusManager.instance.listenToApplicationLifecycleChangesIfSupported();
      final controller = await _compose(tester);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pumpAndSettle();
      expect(controller.value.composing, TextRange.empty);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      await expectEnded(tester, controller);
      debugDefaultTargetPlatformOverride = null;
    });

    test('a kept draft has no composition to resume', () {
      final drafts = ComposerDrafts();
      drafts.setText('a', _composing);
      expect(drafts.text('a')!.text, 'ni');
      expect(drafts.text('a')!.composing, TextRange.empty);
    });

    testWidgets('the larger editor never hands a composition back', (
      tester,
    ) async {
      final controller = await _compose(tester);
      final context = tester.element(_field);
      showExpandedDraft(context, controller: controller, onChanged: (_) {});
      await tester.pumpAndSettle();
      expect(_given(tester)['composingBase'], -1);
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: 'ni hao',
          selection: TextSelection.collapsed(offset: 6),
          composing: TextRange(start: 3, end: 6),
        ),
      );
      await tester.tap(find.byKey(expandedDraftDoneKey));
      await tester.pumpAndSettle();
      expect(controller.text, 'ni hao');
      expect(controller.value.composing, TextRange.empty);
      expect(_given(tester)['composingBase'], -1);
    });
  });
}
