import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/chat/decision_sheet.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/preferences.dart';

import '../settings_pots_test.dart' show PotsSettingsFixture;
import 'chat_fixtures.dart';
import 'fonts.dart';
import 'harness.dart';
import 'pot_no_limits.dart';
import 'work_fixtures.dart';

/// A pot whose two limits are off, on every screen that names a limit: the
/// warning that turns the second one off (open), the settings form after it,
/// the profile, the conversation's header and budget card, the budget sheet,
/// the settings list and the group's mention popover. At 375 and 1000 in both
/// themes, in [language].
void noLimitsGoldens(String language, {String? textFont}) {
  final suffix = language == 'en' ? '' : '_zh';

  for (final width in const [375.0, 1000.0]) {
    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      final tag = '${width.toInt()}_${mode.name}';

      Future<void> pump(
        WidgetTester tester,
        FakeGateway gateway,
        String location,
      ) async {
        await tester.runAsync(
          () => textFont == null
              ? loadGoldenFonts()
              : loadGoldenFonts(textFont: textFont),
        );
        final container = await pumpApp(
          tester,
          gateway: gateway,
          width: width,
          height: goldenHeight(width),
          location: location,
          reduceMotion: true,
          saved: Saved(
            prefs: {
              PrefKeys.gatewayUrl: 'https://gateway.test/',
              PrefKeys.language: language,
            },
          ),
          overrides: [clockProvider.overrideWithValue(() => fixedNow)],
        );
        container.read(themeModeProvider.notifier).select(mode);
        await tester.pumpAndSettle();
      }

      Future<void> tap(WidgetTester tester, String key) async {
        final finder = find.byKey(ValueKey(key));
        await tester.ensureVisible(finder);
        await tester.pumpAndSettle();
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      Future<void> show(WidgetTester tester, String key, double at) async {
        await Scrollable.ensureVisible(
          tester.element(find.byKey(ValueKey(key))),
          alignment: at,
        );
        await tester.pumpAndSettle();
      }

      void golden(String name, Future<void> Function(WidgetTester) arrange) {
        testWidgets('$name $tag $language', (tester) async {
          await arrange(tester);
          await expectLater(
            find.byType(MaterialApp),
            matchesGoldenFile('goldens/${name}_$tag$suffix.png'),
          );
          await disposeApp(tester);
        }, tags: ['golden']);
      }

      golden('no_limits_warning', (tester) async {
        final fixture = noLimitsProfile(money: null);
        await pump(
          tester,
          noLimitsGateway(fixture),
          '/chat?open=settings:p-butler',
        );
        await show(tester, 'budget-tokens-switch', 0.5);
        await tap(tester, 'budget-tokens-switch');
      });

      golden('no_limits_form', (tester) async {
        final fixture = noLimitsProfile(money: null, tokens: null);
        await pump(
          tester,
          noLimitsGateway(fixture),
          '/chat?open=settings:p-butler',
        );
        await show(tester, 'budget-note', 0.6);
      });

      golden('no_limits_profile', (tester) async {
        final fixture = noLimitsProfile(money: null, tokens: null);
        await pump(
          tester,
          noLimitsGateway(fixture),
          '/chat?open=pot:p-butler&side=profile',
        );
        await show(tester, 'may-do-budget', 0.5);
      });

      ConversationFixture conversation() {
        final fixture = ConversationFixture();
        fixture.pots[0]['budgetLeft'] = {'moneyMicros': null, 'tokens': null};
        fixture.budget = {...fixture.budget, 'state': 'pending'};
        return fixture;
      }

      FakeGateway conversationGateway(ConversationFixture fixture) {
        final gateway = noLimitsGateway(fixture);
        gateway.json['GET /api/pots/p-butler'] = (_) => {
          'pot': fullPotJson(
            fixture.pots.first,
            moneyMicros: null,
            tokens: null,
          ),
        };
        return gateway;
      }

      golden('no_limits_conversation', (tester) async {
        await pump(
          tester,
          conversationGateway(conversation()),
          '/chat?open=t-butler',
        );
        await show(tester, 'card-budget-b1', 0.5);
      });

      golden('no_limits_budget_sheet', (tester) async {
        await pump(
          tester,
          conversationGateway(conversation()),
          '/chat?open=t-butler',
        );
        unawaited(
          showBudgetRequestSheet(
            tester.element(find.byKey(const ValueKey('card-budget-b1'))),
            'b1',
          ),
        );
        await tester.pumpAndSettle();
      });

      golden('no_limits_settings', (tester) async {
        final fixture = PotsSettingsFixture();
        fixture.pots.first['permissions'] = {
          ...fixture.pots.first['permissions']! as Map<String, Object?>,
          'budgetMoneyMonthMicros': null,
          'budgetTokensDay': null,
        };
        await pump(tester, noLimitsGateway(fixture), '/settings/pots');
        await show(tester, 'pots-row-p-butler', 0.4);
      });

      golden('no_limits_mention', (tester) async {
        final fixture = GroupFixture();
        fixture.pots[0]['budgetLeft'] = {'moneyMicros': null, 'tokens': null};
        final gateway = noLimitsGateway(fixture);
        gateway.json['GET /api/pots/p-butler'] = (_) => {
          'pot': fullPotJson(
            fixture.pots.first,
            moneyMicros: null,
            tokens: null,
          ),
        };
        await pump(tester, gateway, '/chat?open=t-mobile');
        await tap(tester, 'group-mention');
      });
    }
  }
}
