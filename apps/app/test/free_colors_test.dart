import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/chat/any_color.dart';
import 'package:pirc_app/src/chat/pot_draft.dart';
import 'package:pirc_app/src/chat/pot_form.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/chat_fixtures.dart';
import 'support/fonts.dart';
import 'support/harness.dart';
import 'support/me_fixtures.dart';
import 'support/work_fixtures.dart';

/// Any colour for the user, a group and a pot (P100).

const _own = Color(0xFF12AB9F);
const _settings = '/chat?open=settings:p-butler';

Future<ProviderContainer> _open(
  WidgetTester tester,
  FakeGateway gateway,
  String location, {
  bool customColors = true,
  double width = 375,
  double height = 1400,
  Saved? saved,
}) {
  gateway.capabilities = capabilitiesJson(customColors: customColors);
  ((gateway.capabilities['features'] as Map)['pots'] as Map)['version'] = 2;
  return pumpApp(
    tester,
    gateway: gateway,
    width: width,
    height: height,
    location: location,
    saved: saved,
    overrides: [clockProvider.overrideWithValue(() => fixedNow)],
    reduceMotion: true,
  );
}

Future<void> _tap(WidgetTester tester, String key) async {
  final finder = find.byKey(ValueKey(key));
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

/// Picks [_own] by its code, pasted without `#` and in small letters.
Future<void> _pick(WidgetTester tester, String swatch) async {
  await _tap(tester, swatch);
  await tester.enterText(find.byKey(const ValueKey('color-code')), '12ab9f');
  await tester.pumpAndSettle();
  await _tap(tester, 'color-done');
}

AvatarSwatch _swatch(WidgetTester tester, String key) =>
    tester.widget<AvatarSwatch>(find.byKey(ValueKey(key)));

void main() {
  group('the user', () {
    appTest('takes any colour, sent with the nearest given one', (
      tester,
    ) async {
      final fixture = MeFixture();
      await _open(tester, fixture.install(), '/me');
      await _tap(tester, 'me-edit');
      await _pick(tester, 'swatch-any');
      expect(_swatch(tester, 'swatch-any').selected, isTrue);
      for (var color = 1; color <= 5; color++) {
        expect(_swatch(tester, 'swatch-$color').selected, isFalse);
      }
      expect(
        tester
            .widget<Avatar>(
              find.descendant(
                of: find.byKey(const ValueKey('me-edit-avatar')),
                matching: find.byType(Avatar),
              ),
            )
            .customColor,
        _own,
      );
      await _tap(tester, 'me-edit-save');
      final patch = fixture.patches.single;
      expect(patch['avatarCustomColor'], '#12AB9F');
      expect(patch['avatarColor'], inInclusiveRange(1, 5));
      expect(
        tester
            .widgetList<Avatar>(find.byType(Avatar))
            .map((avatar) => avatar.customColor),
        contains(_own),
        reason: 'the page shows it',
      );

      // A given colour alone takes it away again.
      await _tap(tester, 'me-edit');
      await _tap(tester, 'swatch-3');
      await _tap(tester, 'me-edit-save');
      expect(fixture.patches.last, {'revision': 3, 'avatarColor': 3});
    });

    appTest('leaves the picker without a change', (tester) async {
      final fixture = MeFixture();
      await _open(tester, fixture.install(), '/me');
      await _tap(tester, 'me-edit');
      await _tap(tester, 'swatch-any');
      await _tap(tester, 'color-cancel');
      expect(_swatch(tester, 'swatch-any').selected, isFalse);
      await _tap(tester, 'me-edit-save');
      expect(fixture.patches, isEmpty);
    });

    appTest('of an older Gateway has the given colours only', (tester) async {
      await _open(tester, MeFixture().install(), '/me', customColors: false);
      await _tap(tester, 'me-edit');
      expect(find.byKey(const ValueKey('swatch-5')), findsOneWidget);
      expect(find.byKey(const ValueKey('swatch-any')), findsNothing);
    });
  });

  group('a group', () {
    appTest('takes any colour', (tester) async {
      final fixture = GroupFixture();
      await _open(
        tester,
        fixture.install(),
        '/chat?open=t-mobile&side=group-info',
      );
      await _tap(tester, 'group-edit-look');
      await _pick(tester, 'swatch-any');
      await _tap(tester, 'group-edit-save');
      final patch = fixture.patches.single;
      expect(patch['avatarCustomColor'], '#12AB9F');
      expect(patch['avatarColor'], inInclusiveRange(1, 5));
    });

    appTest('is made with any colour', (tester) async {
      final fixture = GroupFixture();
      await _open(tester, fixture.install(), '/chat?open=new-group');
      await _pick(tester, 'swatch-any');
      await tester.enterText(
        find.byKey(const ValueKey('group-name')),
        'Painters',
      );
      await _tap(tester, 'member-p-butler');
      await _tap(tester, 'member-p-tester');
      await _tap(tester, 'host-p-butler');
      await _tap(tester, 'group-create');
      final made = fixture.creates.single;
      expect(made['avatarCustomColor'], '#12AB9F');
      expect(made['avatarColor'], inInclusiveRange(1, 5));
    });
  });

  group('a pot', () {
    for (final (mode, swatch, appearance) in [
      ('creature', 1, {'kind': 'creature', 'swatch': 1, 'shape': 'cloud'}),
      ('color', 2, {'kind': 'color', 'swatch': 2}),
    ]) {
      appTest('of the kind $mode takes any colour and gives it back', (
        tester,
      ) async {
        final fixture = PotProfileFixture();
        final gateway = fixture.install();
        (fixture.pot['profile'] as Map)['appearance'] = appearance;
        await _open(tester, gateway, _settings);
        await _tap(tester, 'pot-edit-look');
        await _pick(tester, 'pot-look-any-color');
        final shown = tester.widget<PircPotAvatar>(
          find.byKey(const ValueKey('pot-look-preview')),
        );
        expect(shown.color, _own);
        await _tap(tester, 'pot-look-done');
        await _tap(tester, 'save-look');
        final sent =
            (fixture.patches.single['profile'] as Map)['appearance'] as Map;
        expect(sent['kind'], mode);
        expect(sent['customColor'], '#12AB9F');
        expect(sent['swatch'], inInclusiveRange(1, mode == 'color' ? 5 : 8));

        await _tap(tester, 'pot-edit-look');
        await _tap(
          tester,
          mode == 'color'
              ? 'pot-look-solid-color-$swatch'
              : 'pot-look-color-$swatch',
        );
        await _tap(tester, 'pot-look-done');
        await _tap(tester, 'save-look');
        final again =
            (fixture.patches.last['profile'] as Map)['appearance'] as Map;
        expect(again, appearance);
      });
    }

    test('keeps its colour when the shape changes or the look is read', () {
      const appearance = PotAppearance.color(2, customColor: '#12AB9F');
      expect(potLookFromAppearance(appearance)!.appearance, appearance);
      expect(potOwnColor(appearance), _own);
      expect(potOwnColor(const PotAppearance.color(2)), isNull);
      expect(
        potOwnColor(const PotAppearance.color(2, customColor: 'blue')),
        isNull,
        reason: 'an unknown code shows the given colour',
      );
    });

    appTest('of an older Gateway has the given colours only', (tester) async {
      final fixture = PotProfileFixture();
      final gateway = fixture.install();
      (fixture.pot['profile'] as Map)['appearance'] = {
        'kind': 'creature',
        'swatch': 1,
        'shape': 'cloud',
      };
      await _open(tester, gateway, _settings, customColors: false);
      await _tap(tester, 'pot-edit-look');
      expect(find.byKey(const ValueKey('pot-look-color-8')), findsOneWidget);
      expect(find.byKey(const ValueKey('pot-look-any-color')), findsNothing);
    });
  });

  group('golden images', () {
    for (final (language, suffix) in [('en', ''), ('zh-TW', '_zh')]) {
      for (final mode in [ThemeMode.light, ThemeMode.dark]) {
        Saved saved() => Saved(
          prefs: {
            PrefKeys.gatewayUrl: 'https://gateway.test/',
            PrefKeys.language: language,
            PrefKeys.appearance: mode.name,
          },
        );
        for (final width in goldenWidths) {
          final name = '${width.toInt()}_${mode.name}$suffix';
          appTest('color_picker_$name', (tester) async {
            await tester.runAsync(
              () => loadGoldenFonts(textFont: cjkGoldenFont),
            );
            await _open(
              tester,
              MeFixture().install(),
              '/me',
              width: width,
              height: goldenHeight(width),
              saved: saved(),
            );
            await _tap(tester, 'me-edit');
            await _tap(tester, 'swatch-any');
            await expectLater(
              find.byType(MaterialApp),
              matchesGoldenFile('goldens/color_picker_$name.png'),
            );
          }, tags: ['golden']);
        }

        appTest('pot_own_color_${mode.name}$suffix', (tester) async {
          await tester.runAsync(() => loadGoldenFonts(textFont: cjkGoldenFont));
          final fixture = PotProfileFixture();
          final gateway = fixture.install();
          (fixture.pot['profile'] as Map)['appearance'] = {
            'kind': 'creature',
            'swatch': 2,
            'customColor': '#12AB9F',
            'shape': 'cloud',
          };
          await _open(tester, gateway, _settings, height: 812, saved: saved());
          await _tap(tester, 'pot-edit-look');
          await expectLater(
            find.byType(MaterialApp),
            matchesGoldenFile(
              'goldens/pot_own_color_375_${mode.name}$suffix.png',
            ),
          );
        }, tags: ['golden']);
      }
    }
  });
}
