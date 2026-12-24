@Tags(['golden'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/add_provider.dart';
import 'support/fonts.dart';
import 'support/harness.dart';

const _search = Key('provider-model-search');

/// A catalog as a large router lists it: the default first, then names and
/// IDs of the usual lengths.
final _catalog = <Map<String, Object?>>[
  {'id': defaultModelId, 'name': 'The default model'},
  {
    'id': 'maker/a-very-long-model-identifier-with-a-dated-snapshot-2026-12-01',
    'name':
        'A model whose name is long enough to take a second line on a phone',
  },
  for (var i = 3; i <= 452; i++)
    if (i.isEven)
      {'id': numberedId(i), 'name': 'Maker Model $i'}
    else
      {'id': numberedId(i)},
];

final _localModels = <Map<String, Object?>>[
  {'id': 'llama3:8b'},
  {'id': 'mistral:7b'},
  {'id': 'qwen2.5-coder:14b'},
];

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _find(WidgetTester tester, String preset, String label) async {
  await pickPreset(tester, preset);
  await _tap(tester, find.widgetWithText(FilledButton, label));
}

typedef _State =
    Future<void> Function(
      WidgetTester tester, {
      required double width,
      required ThemeMode mode,
      required String language,
    });

Future<FakeGateway> _open(
  WidgetTester tester,
  double width,
  ThemeMode mode,
  String language, {
  List<Map<String, Object?>>? found,
  Object? Function(Map<String, Object?>)? save,
}) async {
  await tester.runAsync(() => loadGoldenFonts(textFont: cjkGoldenFont));
  return openAddProvider(
    tester,
    found: found ?? _catalog,
    save: save,
    width: width,
    height: goldenHeight(width),
    language: language,
    mode: mode,
    reduceMotion: true,
  );
}

String _findLabel(String language) => language == 'en' ? 'Find models' : '尋找模型';

final _states = <String, _State>{
  // The preset and its address, before looking for models.
  'connection':
      (tester, {required width, required mode, required language}) async {
        await _open(tester, width, mode, language);
        await pickPreset(tester, 'OpenRouter');
        await tester.enterText(
          find.byKey(const Key('provider-api-key')),
          'made-up-key',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();
      },
  'local': (tester, {required width, required mode, required language}) async {
    await _open(tester, width, mode, language, found: _localModels);
    await pickPreset(tester, 'Ollama (local)');
    await tester.enterText(
      find.byKey(const Key('provider-base-url')),
      'http://192.0.2.7:11434/v1',
    );
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
  },
  // More than 200: the default alone is chosen.
  'choose': (tester, {required width, required mode, required language}) async {
    await _open(tester, width, mode, language);
    await _find(tester, 'OpenRouter', _findLabel(language));
  },
  'search': (tester, {required width, required mode, required language}) async {
    await _open(tester, width, mode, language);
    await _find(tester, 'OpenRouter', _findLabel(language));
    await tester.enterText(find.byKey(_search), 'model-002');
    await tester.pumpAndSettle();
    await _tap(tester, find.byKey(const ValueKey('provider-models-select')));
  },
  'limit': (tester, {required width, required mode, required language}) async {
    await _open(tester, width, mode, language);
    await _find(tester, 'OpenRouter', _findLabel(language));
    await _tap(tester, find.byKey(const ValueKey('provider-models-select')));
    // The last chosen rows, and the first that cannot be.
    await tester.scrollUntilVisible(
      find.byKey(ValueKey('provider-model-${numberedId(202)}')),
      400,
      scrollable: find
          .descendant(
            of: find.byKey(const ValueKey('pirc-form-scroll')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
  },
  'error': (tester, {required width, required mode, required language}) async {
    await _open(
      tester,
      width,
      mode,
      language,
      found: _localModels,
      save: (_) => apiError(409, 'conflict', 'Backend ID already exists'),
    );
    await _find(tester, 'Ollama (local)', _findLabel(language));
    await _tap(
      tester,
      find.widgetWithText(FilledButton, language == 'en' ? 'Save' : '儲存'),
    );
  },
};

/// The Add provider dialog. The CJK font covers both languages.
void main() {
  for (final MapEntry(key: state, value: show) in _states.entries) {
    for (final (language, width, mode) in [
      ('en', 375.0, ThemeMode.light),
      ('en', 375.0, ThemeMode.dark),
      ('en', 1300.0, ThemeMode.light),
      ('en', 1300.0, ThemeMode.dark),
      ('zh-TW', 375.0, ThemeMode.light),
    ]) {
      final name =
          'add_provider_${state}_${language.split('-').first}_'
          '${width.toInt()}_${mode.name}';
      appTest(name, (tester) async {
        await show(tester, width: width, mode: mode, language: language);
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/$name.png'),
        );
      });
    }
  }

  // The search on a phone with its keyboard up.
  appTest('add_provider_keyboard_zh_375_dark', (tester) async {
    await _open(tester, 375, ThemeMode.dark, 'zh-TW');
    await _find(tester, 'OpenRouter', '尋找模型');
    await tester.tap(find.byKey(_search));
    tester.view.viewInsets = const FakeViewPadding(bottom: 320);
    await tester.enterText(find.byKey(_search), 'maker');
    await tester.pumpAndSettle();
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/add_provider_keyboard_zh_375_dark.png'),
    );
  });

  // The preset list open over the dialog: a sheet on a phone, a menu on a
  // desktop.
  for (final (width, mode) in [
    (375.0, ThemeMode.light),
    (1300.0, ThemeMode.dark),
  ]) {
    final name = 'add_provider_presets_en_${width.toInt()}_${mode.name}';
    appTest(name, (tester) async {
      await _open(tester, width, mode, 'en');
      await tester.tap(find.byKey(const Key('provider-preset')));
      await tester.pumpAndSettle();
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/$name.png'),
      );
    });
  }
}
