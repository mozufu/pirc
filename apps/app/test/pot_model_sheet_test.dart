// The sheet that picks a pot's model: the current one is marked, a long list
// scrolls inside it, and a keyboard or screen reader can choose.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/l10n/app_localizations.dart';
import 'package:pirc_app/src/chat/pot_draft.dart';
import 'package:pirc_app/src/chat/pot_form.dart';
import 'package:pirc_app/src/work/composer/model_sheet.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

Map<String, Object?> _model(int i) => {
  'provider': 'local',
  'id': 'm$i',
  'name': 'Model $i',
  'reasoning': false,
  'thinkingLevels': <String>[],
};

Finder _row(int i) => find.byKey(ValueKey('pick-local-m$i'));

bool _marked(WidgetTester tester, int i) =>
    tester.widget<RadioRow>(_row(i)).selected;

void main() {
  late PotDraft draft;

  Future<void> pump(WidgetTester tester, {int models = 3}) async {
    tester.view.physicalSize = const Size(375, 812);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          modelCatalogProvider.overrideWith(
            (ref) async => ModelCatalog.fromJson({
              'models': [for (var i = 0; i < models; i++) _model(i)],
            }),
          ),
        ],
        child: MaterialApp(
          theme: PircTheme.of(Brightness.light),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: SingleChildScrollView(
              child: StatefulBuilder(
                builder: (context, setState) => PotModelsForm(
                  draft: draft,
                  onChanged: (next) => setState(() => draft = next),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> open(WidgetTester tester, String key) async {
    await tester.tap(find.byKey(ValueKey(key)));
    await tester.pumpAndSettle();
  }

  Future<void> close(WidgetTester tester) async {
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
  }

  setUp(() {
    draft = const PotDraft(
      name: 'Butler',
      main: PotModelChoice(provider: 'local', model: 'm1'),
      fallbacks: [PotModelChoice(provider: 'local', model: 'm2')],
    );
  });

  testWidgets('the row of the model in use is marked', (tester) async {
    await pump(tester);
    await open(tester, 'main-model');
    expect(
      [for (var i = 0; i < 3; i++) _marked(tester, i)],
      [false, true, false],
    );
    expect(find.byKey(const ValueKey('remove-fallback')), findsNothing);
    await close(tester);

    await open(tester, 'fallback-0');
    expect(
      [for (var i = 0; i < 3; i++) _marked(tester, i)],
      [false, false, true],
    );
    expect(find.byKey(const ValueKey('remove-fallback')), findsOneWidget);
    await close(tester);

    await open(tester, 'add-fallback');
    expect(
      [for (var i = 0; i < 3; i++) _marked(tester, i)],
      [false, false, false],
    );
    expect(find.byKey(const ValueKey('remove-fallback')), findsNothing);
  });

  testWidgets('a model that is gone leaves every row unmarked', (tester) async {
    draft = draft.copyWith(
      main: const PotModelChoice(provider: 'oauth:anthropic', model: 'm1'),
    );
    await pump(tester);
    await open(tester, 'main-model');
    expect(
      [for (var i = 0; i < 3; i++) _marked(tester, i)],
      [false, false, false],
    );
  });

  testWidgets('removing a fallback stays in the sheet', (tester) async {
    await pump(tester);
    await open(tester, 'fallback-0');
    await open(tester, 'remove-fallback');
    expect(draft.fallbacks, isEmpty);
  });

  testWidgets('a long list scrolls inside the sheet', (tester) async {
    await pump(tester, models: 30);
    await open(tester, 'fallback-0');
    final sheet = find.byKey(const ValueKey('pirc-sheet-scroll'));
    expect(tester.getRect(sheet).top, greaterThan(812 * 0.15));
    expect(tester.getRect(sheet).bottom, lessThanOrEqualTo(812));
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('remove-fallback')),
      200,
      scrollable: find.descendant(of: sheet, matching: find.byType(Scrollable)),
    );
    await tester.ensureVisible(_row(29));
    await tester.pumpAndSettle();
    await tester.tap(_row(29));
    await tester.pumpAndSettle();
    expect(draft.fallbacks.single.model, 'm29');
  });

  testWidgets('a screen reader hears one choice of a group', (tester) async {
    final semantics = tester.ensureSemantics();
    await pump(tester);
    await open(tester, 'main-model');
    for (var i = 0; i < 3; i++) {
      expect(
        tester.getSemantics(_row(i)),
        isSemantics(
          isButton: true,
          isInMutuallyExclusiveGroup: true,
          isChecked: i == 1,
          hasTapAction: true,
        ),
      );
    }
    semantics.dispose();
  });

  testWidgets('the keyboard chooses a model', (tester) async {
    await pump(tester);
    await open(tester, 'main-model');
    bool focused(int i) {
      final context = FocusManager.instance.primaryFocus?.context;
      if (context == null) return false;
      var inside = false;
      context.visitAncestorElements((element) {
        inside = element.widget.key == ValueKey('pick-local-m$i');
        return !inside;
      });
      return inside;
    }

    for (var presses = 0; presses < 10 && !focused(2); presses++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
    }
    expect(focused(2), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(draft.main?.model, 'm2');
  });
}
