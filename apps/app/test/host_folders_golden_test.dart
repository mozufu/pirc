@Tags(['golden'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/preferences.dart';

import 'support/fonts.dart';
import 'support/harness.dart';
import 'support/host_folders.dart';

/// The form for a new project and the folders of its host (P90).
void main() {
  for (final language in ['en', 'zh-TW']) {
    for (final width in goldenWidths) {
      for (final theme in [ThemeMode.light, ThemeMode.dark]) {
        final name =
            '${language == 'en' ? 'en' : 'zh'}_${width.toInt()}_${theme.name}';
        appTest('host folders $name', (tester) async {
          await tester.runAsync(() => loadGoldenFonts(textFont: cjkGoldenFont));
          final g = FakeGateway(
            capabilities: capabilitiesJson(hostFolders: true),
          );
          g.json['GET /api/sessions'] = (_) => {'sessions': <Object?>[]};
          g.json['GET /api/nodes'] = (_) => {
            'nodes': [
              {'id': 'laptop', 'role': 'node', 'workspaces': <Object?>[]},
            ],
          };
          FakeHostFolders(g);
          final container = await pumpApp(
            tester,
            gateway: g,
            location: '/work',
            width: width,
            height: goldenHeight(width),
            reduceMotion: true,
          );
          container.read(themeModeProvider.notifier).select(theme);
          container.read(languageProvider.notifier).select(language);
          await tester.pumpAndSettle();
          await tester.tap(
            find.byTooltip(language == 'en' ? 'New project' : '新專案'),
          );
          await tester.pumpAndSettle();
          await tester.enterText(
            find.byKey(const Key('project-name')),
            'website',
          );
          await tester.pumpAndSettle();
          Future<void> image(String step) => expectLater(
            find.byType(MaterialApp),
            matchesGoldenFile('goldens/host_folders_${step}_$name.png'),
          );
          await image('form');
          Future<void> tap(String key) async {
            await tester.tap(find.byKey(ValueKey(key)));
            await tester.pumpAndSettle();
          }

          await tap('project-folder-own');
          await image('own');
          await tap('host-folder-browse');
          await tap('host-folder-code');
          await image('browse');
          await tap('host-folder-up');
          await tap('host-folder-new');
          await image('new');
        }, tags: 'golden');
      }
    }
  }
}
