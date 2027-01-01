import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/l10n/app_localizations.dart';
import 'package:pirc_app/src/back_resolver.dart';
import 'package:pirc_app/src/chat/thread_view.dart';
import 'package:pirc_app/src/composer/composer_drafts.dart';
import 'package:pirc_app/src/composer/ime_keys.dart';
import 'package:pirc_app/src/expanded_draft.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/render_bridge.dart';
import 'package:pirc_app/src/router.dart';

import 'support/chat_fixtures.dart';
import 'support/harness.dart';
import 'support/work_fixtures.dart';

const _composing = TextEditingValue(
  text: 'ni',
  selection: TextSelection.collapsed(offset: 2),
  composing: TextRange(start: 0, end: 2),
);

Widget _host(Widget child, {TransitionBuilder? builder}) => MaterialApp(
  builder: builder,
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

  group('Escape while composing', () {
    Future<void> composeAndEscape(WidgetTester tester, Finder field) async {
      await tester.tap(field);
      await tester.pumpAndSettle();
      tester.testTextInput.updateEditingValue(_composing);
      await tester.pump();
      expect(await tester.sendKeyEvent(LogicalKeyboardKey.escape), isFalse);
      await tester.pumpAndSettle();
      expect(field, findsOneWidget);
    }

    /// Ends the composition: Escape is the app's again.
    Future<void> commitAndEscape(WidgetTester tester, Finder field) async {
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: 'ni',
          selection: TextSelection.collapsed(offset: 2),
        ),
      );
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(field, findsNothing);
    }

    testWidgets('does not close the larger editor', (tester) async {
      final controller = await _compose(tester);
      showExpandedDraft(
        tester.element(_field),
        controller: controller,
        onChanged: (_) {},
      );
      await tester.pumpAndSettle();
      final editor = find.byKey(expandedDraftFieldKey);
      await composeAndEscape(tester, editor);
      await commitAndEscape(tester, editor);
    });

    testWidgets('does not close a page with a field on it', (tester) async {
      await tester.pumpWidget(
        _host(const SizedBox(), builder: (_, app) => ImeKeyGuard(child: app!)),
      );
      showDialog<void>(
        context: tester.element(find.byType(Column)),
        builder: (_) => const Dialog(child: TextField()),
      );
      await tester.pumpAndSettle();
      final field = find.byType(TextField);
      await composeAndEscape(tester, field);
      await commitAndEscape(tester, field);
    });

    appTest('does not close the message search', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      await pumpApp(
        tester,
        gateway: ConversationFixture().install(),
        location: '/chat?open=pot:p-butler',
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
        reduceMotion: true,
      );
      await tester.tap(find.byKey(const ValueKey('thread-composer-field')));
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pumpAndSettle();
      final field = find.byKey(const ValueKey('message-search-field'));
      await composeAndEscape(tester, field);
      await commitAndEscape(tester, field);
      debugDefaultTargetPlatformOverride = null;
    });
  });

  testWidgets('an Enter that follows the end of a composition is not the '
      'app\'s', (tester) async {
    // Safari's order: the composition ends, then the confirming key arrives.
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    final before = compositionJustEnded;
    var justEnded = true;
    compositionJustEnded = () => justEnded;
    final sent = <String>[];
    await tester.pumpWidget(
      _host(
        ThreadComposer(
          hint: 'Message',
          onSend: (body) async {
            sent.add(body);
            return true;
          },
        ),
      ),
    );
    await tester.tap(_field);
    await tester.enterText(_field, '你好');
    await tester.pump();
    expect(await tester.sendKeyEvent(LogicalKeyboardKey.enter), isFalse);
    expect(sent, isEmpty);
    justEnded = false;
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(sent, ['你好']);
    compositionJustEnded = before;
    debugDefaultTargetPlatformOverride = null;
  });

  group('Back on Android with a field that kept its focus', () {
    for (final (name, location, field, back) in const [
      (
        'a chat',
        '/chat?open=pot:p-butler',
        ValueKey('thread-composer-field'),
        '/chat',
      ),
    ]) {
      appTest('leaves $name once the keyboard was closed', (tester) async {
        final container = await pumpApp(
          tester,
          gateway: ConversationFixture().install(),
          width: 375,
          height: 812,
          location: location,
          overrides: [clockProvider.overrideWithValue(() => fixedNow)],
          reduceMotion: true,
        );
        String at() => container
            .read(routerProvider)
            .routeInformationProvider
            .value
            .uri
            .toString();
        await tester.tap(find.byKey(field));
        // An empty field lets go of the focus by itself.
        await tester.enterText(find.byKey(field), 'Draft');
        tester.view.viewInsets = const FakeViewPadding(bottom: 300);
        await tester.pumpAndSettle();
        // Android closes its keyboard itself and leaves the focus.
        tester.view.viewInsets = FakeViewPadding.zero;
        await tester.pumpAndSettle();
        expect(hasEditableFocus(), isTrue);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(at(), back);
      });
    }

    appTest('closes the keyboard first while it is up', (tester) async {
      final container = await pumpApp(
        tester,
        gateway: ConversationFixture().install(),
        width: 375,
        height: 812,
        location: '/chat?open=pot:p-butler',
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
        reduceMotion: true,
      );
      await tester.tap(find.byKey(const ValueKey('thread-composer-field')));
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(hasEditableFocus(), isFalse);
      expect(
        container.read(routerProvider).routeInformationProvider.value.uri.query,
        contains('open='),
      );
    });
  });
}
