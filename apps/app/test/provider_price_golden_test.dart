@Tags(['golden'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/add_provider.dart';
import 'support/fonts.dart';
import 'support/harness.dart';

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  for (final (width, mode, language) in const [
    (375.0, ThemeMode.light, 'zh-TW'),
    (375.0, ThemeMode.dark, 'en'),
    (1300.0, ThemeMode.light, 'en'),
    (1300.0, ThemeMode.dark, 'zh-TW'),
  ]) {
    final name = '${language.split('-').first}_${width.toInt()}_${mode.name}';
    appTest('a model\'s price and a server without an end signal $name', (
      tester,
    ) async {
      await tester.runAsync(() => loadGoldenFonts(textFont: cjkGoldenFont));
      await openAddProvider(
        tester,
        found: const [
          {'id': 'llama3:8b'},
          {'id': 'mistral:7b'},
          {'id': 'qwen2.5-coder:14b'},
        ],
        width: width,
        height: goldenHeight(width),
        language: language,
        mode: mode,
        reduceMotion: true,
        capabilities: capabilitiesJson(
          providerNoEndEvent: true,
          providerModelPrices: true,
        ),
      );
      await pickPreset(tester, 'Ollama (local)');
      Future<void> matches(String state) => expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/provider_${state}_$name.png'),
      );
      await matches('no_end_event');
      await _tap(
        tester,
        find.widgetWithText(
          FilledButton,
          language == 'en' ? 'Find models' : '尋找模型',
        ),
      );
      await _tap(
        tester,
        find.byKey(const ValueKey('provider-model-price-mistral:7b')),
      );
      await tester.enterText(
        find.byKey(const ValueKey('model-price-input')),
        '1.5',
      );
      await tester.enterText(
        find.byKey(const ValueKey('model-price-output')),
        '6',
      );
      await tester.pumpAndSettle();
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      await matches('price');
      await _tap(
        tester,
        find.descendant(
          of: find.byKey(const ValueKey('model-price')),
          matching: find.widgetWithText(
            FilledButton,
            language == 'en' ? 'Save' : '儲存',
          ),
        ),
      );
      await matches('priced_list');
    });
  }
}
