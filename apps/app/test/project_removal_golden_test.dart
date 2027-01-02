@Tags(['golden'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/l10n/app_localizations.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_app/src/work/project_screen.dart';

import 'support/fonts.dart';
import 'support/harness.dart';
import 'support/project_removal.dart';
import 'support/work_fixtures.dart';

/// Removing a project: the question, what still runs there, and a host that
/// is away.
void main() {
  for (final language in ['en', 'zh-TW']) {
    for (final width in goldenWidths) {
      for (final theme in [ThemeMode.light, ThemeMode.dark]) {
        final name =
            '${language == 'en' ? 'en' : 'zh'}_${width.toInt()}_${theme.name}';

        Future<AppLocalizations> ask(
          WidgetTester tester,
          RemovalFixture fixture,
        ) async {
          await tester.runAsync(() => loadGoldenFonts(textFont: cjkGoldenFont));
          final container = await pumpApp(
            tester,
            gateway: fixture.gateway,
            location: '/work?open=project:laptop:pirc',
            width: width,
            height: goldenHeight(width),
            reduceMotion: true,
            overrides: [clockProvider.overrideWithValue(() => fixedNow)],
          );
          container.read(themeModeProvider.notifier).select(theme);
          container.read(languageProvider.notifier).select(language);
          await tester.pumpAndSettle();
          final l10n = AppLocalizations.of(
            tester.element(find.byType(ProjectScreen)),
          );
          await tester.tap(find.byTooltip(l10n.moreActions).last);
          await tester.pumpAndSettle();
          await tester.tap(find.text(l10n.projectRemove));
          await tester.pumpAndSettle();
          return l10n;
        }

        Future<void> image(String step) => expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/project_removal_${step}_$name.png'),
        );

        Future<void> confirm(WidgetTester tester, AppLocalizations l10n) async {
          await tester.tap(
            find.widgetWithText(FilledButton, l10n.projectRemoveConfirm),
          );
          await tester.pumpAndSettle();
        }

        appTest('project removal refused $name', (tester) async {
          final fixture = RemovalFixture()
            ..answer = () => apiError(
              409,
              'workspace_terminal_running',
              'A terminal in this project is still open. Close it first.',
            );
          final l10n = await ask(tester, fixture);
          await image('ask');
          await confirm(tester, l10n);
          await image('refused');
        }, tags: 'golden');

        appTest('project removal with a host away $name', (tester) async {
          final fixture = RemovalFixture()..away();
          final l10n = await ask(tester, fixture);
          await confirm(tester, l10n);
          await image('waiting');
          final menu = find.byTooltip(l10n.openDrawer);
          if (menu.evaluate().isNotEmpty) {
            await tester.tap(menu.first);
            await tester.pumpAndSettle();
          }
          await image('host');
        }, tags: 'golden');
      }
    }
  }
}
