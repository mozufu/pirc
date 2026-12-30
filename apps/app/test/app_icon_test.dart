import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/platform/app_icon.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_ui/pirc_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/harness.dart';

Future<ProviderContainer> _container([
  Map<String, Object> prefs = const {},
]) async {
  SharedPreferences.setMockInitialValues(prefs);
  final preferences = await SharedPreferences.getInstance();
  final container = ProviderContainer(
    overrides: [sharedPreferencesProvider.overrideWithValue(preferences)],
  );
  addTearDown(container.dispose);
  return container;
}

Saved _following() => Saved(
  prefs: {
    PrefKeys.gatewayUrl: 'https://gateway.test/',
    PrefKeys.appIconFollow: true,
  },
);

Finder get _followSwitch => find.descendant(
  of: find.byKey(const ValueKey('app-icon-follow')),
  matching: find.byType(PircSwitch),
);

Future<void> _scrollTo(WidgetTester tester, Finder finder) async {
  await tester.scrollUntilVisible(finder, 200);
  await tester.pumpAndSettle();
}

Future<void> _toggleFollow(WidgetTester tester) async {
  await _scrollTo(tester, find.byKey(const ValueKey('app-icon-follow')));
  await tester.tapAt(tester.getCenter(_followSwitch));
  await tester.pumpAndSettle();
}

Future<void> _choose(WidgetTester tester, AppIconVariant variant) async {
  final row = find.byKey(ValueKey('app-icon-${variant.name}'));
  await _scrollTo(tester, row);
  await tester.tap(row);
  await tester.pumpAndSettle();
}

void main() {
  group('the icon to show', () {
    test('follows the app brightness while follow is on', () {
      for (final choice in AppIconVariant.values) {
        expect(
          effectiveAppIcon(
            follow: true,
            choice: choice,
            brightness: Brightness.light,
          ),
          AppIconVariant.light,
        );
        expect(
          effectiveAppIcon(
            follow: true,
            choice: choice,
            brightness: Brightness.dark,
          ),
          AppIconVariant.dark,
        );
      }
    });

    test('is the manual choice while follow is off', () {
      for (final brightness in Brightness.values) {
        for (final choice in AppIconVariant.values) {
          expect(
            effectiveAppIcon(
              follow: false,
              choice: choice,
              brightness: brightness,
            ),
            choice,
          );
        }
      }
    });

    test(
      'the Appearance setting decides the brightness, System follows the platform',
      () {
        for (final platform in Brightness.values) {
          expect(
            effectiveBrightness(ThemeMode.light, platform),
            Brightness.light,
          );
          expect(
            effectiveBrightness(ThemeMode.dark, platform),
            Brightness.dark,
          );
          expect(effectiveBrightness(ThemeMode.system, platform), platform);
        }
      },
    );

    test('follow, appearance and platform brightness together', () {
      // (appearance, platform) -> the icon with follow on.
      const expected = {
        (ThemeMode.system, Brightness.light): AppIconVariant.light,
        (ThemeMode.system, Brightness.dark): AppIconVariant.dark,
        (ThemeMode.light, Brightness.light): AppIconVariant.light,
        (ThemeMode.light, Brightness.dark): AppIconVariant.light,
        (ThemeMode.dark, Brightness.light): AppIconVariant.dark,
        (ThemeMode.dark, Brightness.dark): AppIconVariant.dark,
      };
      for (final MapEntry(key: (mode, platform), value: icon)
          in expected.entries) {
        expect(
          effectiveAppIcon(
            follow: true,
            choice: AppIconVariant.dark,
            brightness: effectiveBrightness(mode, platform),
          ),
          icon,
          reason: '$mode on a $platform platform',
        );
      }
    });
  });

  group('the preferences', () {
    test(
      'default to not following, with the dark icon as the choice',
      () async {
        final container = await _container();
        expect(container.read(appIconFollowProvider), isFalse);
        expect(container.read(appIconChoiceProvider), AppIconVariant.dark);
      },
    );

    test('keep a stored choice to follow', () async {
      final container = await _container({PrefKeys.appIconFollow: true});
      expect(container.read(appIconFollowProvider), isTrue);
    });

    test('are written and read back', () async {
      final container = await _container();
      container.read(appIconFollowProvider.notifier).select(false);
      container
          .read(appIconChoiceProvider.notifier)
          .select(AppIconVariant.light);
      final prefs = container.read(sharedPreferencesProvider);
      expect(prefs.getBool(PrefKeys.appIconFollow), isFalse);
      expect(prefs.getString(PrefKeys.appIconChoice), 'light');

      final again = await _container({
        PrefKeys.appIconFollow: false,
        PrefKeys.appIconChoice: 'light',
      });
      expect(again.read(appIconFollowProvider), isFalse);
      expect(again.read(appIconChoiceProvider), AppIconVariant.light);
    });

    test(
      'fall back to the defaults when the stored values are wrong',
      () async {
        final container = await _container({
          PrefKeys.appIconFollow: 'yes',
          PrefKeys.appIconChoice: 'sepia',
        });
        expect(container.read(appIconFollowProvider), isFalse);
        expect(container.read(appIconChoiceProvider), AppIconVariant.dark);
        final other = await _container({
          PrefKeys.appIconFollow: 1,
          PrefKeys.appIconChoice: 3,
        });
        expect(other.read(appIconFollowProvider), isFalse);
        expect(other.read(appIconChoiceProvider), AppIconVariant.dark);
      },
    );
  });

  group('the platform', () {
    tearDown(() => debugDefaultTargetPlatformOverride = null);

    test('Android and macOS can switch; no other platform can', () async {
      final container = await _container();
      for (final platform in TargetPlatform.values) {
        debugDefaultTargetPlatformOverride = platform;
        final switching =
            platform == TargetPlatform.android ||
            platform == TargetPlatform.macOS;
        final fresh = ProviderContainer();
        addTearDown(fresh.dispose);
        expect(
          fresh.read(appIconPlatformProvider),
          switching ? isA<ChannelAppIconPlatform>() : isNull,
          reason: '$platform',
        );
      }
      expect(container, isNotNull);
    });

    testWidgets('the channel sends the variant by name', (tester) async {
      final calls = <MethodCall>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        ChannelAppIconPlatform.channel,
        (call) async {
          calls.add(call);
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          ChannelAppIconPlatform.channel,
          null,
        ),
      );
      await ChannelAppIconPlatform().select(AppIconVariant.light);
      await ChannelAppIconPlatform().select(AppIconVariant.dark);
      expect([for (final call in calls) call.method], ['select', 'select']);
      expect(
        [for (final call in calls) call.arguments],
        [
          {'variant': 'light'},
          {'variant': 'dark'},
        ],
      );
    });
  });

  group('the app', () {
    appTest('has no icon group where the platform cannot switch', (
      tester,
    ) async {
      await pumpApp(
        tester,
        gateway: FakeGateway(),
        location: '/settings/general',
      );
      expect(find.text('Appearance'), findsOneWidget);
      expect(find.text('App icon'), findsNothing);
      expect(find.byKey(const ValueKey('app-icon-follow')), findsNothing);
    });

    appTest('shows the group on a platform that can switch', (tester) async {
      await pumpApp(
        tester,
        gateway: FakeGateway(),
        location: '/settings/general',
        appIcon: FakeAppIconPlatform(),
      );
      await _scrollTo(tester, find.byKey(const ValueKey('app-icon-follow')));
      expect(find.text('App icon'), findsOneWidget);
      expect(find.text('Follow light and dark'), findsOneWidget);
      // Not following: the choice is offered, with the dark icon.
      expect(find.byKey(const ValueKey('app-icon-dark')), findsOneWidget);
      expect(find.byKey(const ValueKey('app-icon-light')), findsOneWidget);
      expect(
        tester.getSemantics(find.byKey(const ValueKey('app-icon-follow'))),
        isSemantics(
          label: 'Follow light and dark',
          hasToggledState: true,
          isToggled: false,
          isEnabled: true,
          hasEnabledState: true,
          isFocusable: true,
          hasTapAction: true,
        ),
      );
    });

    appTest('keeps the dark icon on a light look until the user chooses', (
      tester,
    ) async {
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      final platform = FakeAppIconPlatform();
      await pumpApp(
        tester,
        gateway: FakeGateway(),
        location: '/settings/general',
        appIcon: platform,
      );
      // Sent once, so an install that had the light icon by the old default
      // goes back to the dark one.
      expect(platform.selected, [AppIconVariant.dark]);
    });

    appTest('asks for the icon at start and when the appearance changes', (
      tester,
    ) async {
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      final platform = FakeAppIconPlatform();
      final container = await pumpApp(
        tester,
        gateway: FakeGateway(),
        saved: _following(),
        location: '/settings/general',
        appIcon: platform,
      );
      expect(platform.selected, [AppIconVariant.dark]);

      container.read(themeModeProvider.notifier).select(ThemeMode.light);
      await tester.pumpAndSettle();
      expect(platform.selected, [AppIconVariant.dark, AppIconVariant.light]);

      // The platform's own brightness no longer matters.
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
      await tester.pumpAndSettle();
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
      await tester.pumpAndSettle();
      expect(platform.selected, hasLength(2));

      container.read(themeModeProvider.notifier).select(ThemeMode.system);
      await tester.pumpAndSettle();
      expect(platform.selected.last, AppIconVariant.dark);
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
      await tester.pumpAndSettle();
      expect(platform.selected.last, AppIconVariant.light);
      expect(platform.selected, hasLength(4));
    });

    appTest('applies the stored manual choice at start', (tester) async {
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      final platform = FakeAppIconPlatform();
      await pumpApp(
        tester,
        gateway: FakeGateway(),
        saved: Saved(
          prefs: {
            PrefKeys.gatewayUrl: 'https://gateway.test/',
            PrefKeys.appIconFollow: false,
            PrefKeys.appIconChoice: 'light',
          },
        ),
        location: '/settings/general',
        appIcon: platform,
      );
      expect(platform.selected, [AppIconVariant.light]);
      await _scrollTo(tester, find.byKey(const ValueKey('app-icon-light')));
      expect(find.byKey(const ValueKey('app-icon-dark')), findsOneWidget);
      final light = tester.widget<GroupedRow>(
        find.byKey(const ValueKey('app-icon-light')),
      );
      expect(light.selected, isTrue);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('app-icon-light')),
          matching: find.byIcon(LucideIcons.check),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('app-icon-dark')),
          matching: find.byIcon(LucideIcons.check),
        ),
        findsNothing,
      );
    });

    appTest(
      'turning follow off keeps the icon on screen, and the choice is made once',
      (tester) async {
        tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
        addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
        final platform = FakeAppIconPlatform();
        final container = await pumpApp(
          tester,
          gateway: FakeGateway(),
          saved: _following(),
          location: '/settings/general',
          appIcon: platform,
        );
        expect(platform.selected, [AppIconVariant.dark]);

        await _toggleFollow(tester);
        expect(container.read(appIconFollowProvider), isFalse);
        // The dark icon was showing and stays; nothing is sent again.
        expect(container.read(appIconChoiceProvider), AppIconVariant.dark);
        expect(platform.selected, [AppIconVariant.dark]);
        expect(find.text('Dark'), findsWidgets);
        expect(find.byType(Image), findsNWidgets(2));

        await _choose(tester, AppIconVariant.light);
        expect(platform.selected, [AppIconVariant.dark, AppIconVariant.light]);
        expect(container.read(appIconChoiceProvider), AppIconVariant.light);
        final prefs = container.read(sharedPreferencesProvider);
        expect(prefs.getBool(PrefKeys.appIconFollow), isFalse);
        expect(prefs.getString(PrefKeys.appIconChoice), 'light');

        // The same row again changes nothing.
        await _choose(tester, AppIconVariant.light);
        expect(platform.selected, hasLength(2));

        // The Appearance setting no longer moves the icon.
        container.read(themeModeProvider.notifier).select(ThemeMode.dark);
        await tester.pumpAndSettle();
        expect(platform.selected, hasLength(2));

        await _choose(tester, AppIconVariant.dark);
        expect(platform.selected.last, AppIconVariant.dark);
        expect(platform.selected, hasLength(3));

        // Following again hides the choice and returns to the app's look.
        await _toggleFollow(tester);
        expect(container.read(appIconFollowProvider), isTrue);
        expect(find.byKey(const ValueKey('app-icon-light')), findsNothing);
        expect(platform.selected, hasLength(3));
        container.read(themeModeProvider.notifier).select(ThemeMode.light);
        await tester.pumpAndSettle();
        expect(platform.selected.last, AppIconVariant.light);
      },
    );

    appTest('a failing platform does not disturb the settings', (tester) async {
      final platform = FakeAppIconPlatform(fails: true);
      final container = await pumpApp(
        tester,
        gateway: FakeGateway(),
        location: '/settings/general',
        appIcon: platform,
      );
      await _choose(tester, AppIconVariant.light);
      expect(container.read(appIconChoiceProvider), AppIconVariant.light);
      expect(tester.takeException(), isNull);
    });

    appTest('says on Android that a launcher may lose or move the icon', (
      tester,
    ) async {
      const warning = 'Some home screens can lose or move the icon';
      await pumpApp(
        tester,
        gateway: FakeGateway(),
        location: '/settings/general',
        appIcon: FakeAppIconPlatform(),
      );
      await _scrollTo(tester, find.byKey(const ValueKey('app-icon-follow')));
      expect(find.textContaining(warning), findsOneWidget);
    });
  });
}
