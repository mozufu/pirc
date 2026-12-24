import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/preferences.dart';

import 'fonts.dart';
import 'harness.dart';

/// A credential store whose reads fail.
class UnreadableSecretStore implements SecretStore {
  @override
  Future<String?> read(String key) async => throw Exception('refused');

  @override
  Future<void> write(String key, String value) async =>
      throw StateError('the token must be kept');

  @override
  Future<void> delete(String key) async =>
      throw StateError('the token must be kept');
}

/// The page shown while the saved sign-in cannot be read. There is no design
/// mock: it is the app's blocking page (`BlockingPage`), as the signed-out
/// and upgrade pages are. [again] is after Try again failed too.
void tokenUnreadableGolden({
  required double width,
  required ThemeMode mode,
  required String language,
  TargetPlatform platform = TargetPlatform.macOS,
  bool again = false,
}) {
  final name =
      'token_unreadable_'
      '${platform == TargetPlatform.macOS ? 'mac' : 'android'}'
      '${again ? '_again' : ''}_${width.toInt()}_${mode.name}'
      '${language == 'en' ? '' : '_zh'}';
  appTest(name.replaceAll('_', ' '), (tester) async {
    await tester.runAsync(
      () => language == 'en'
          ? loadGoldenFonts()
          : loadGoldenFonts(textFont: cjkGoldenFont),
    );
    final container = await pumpApp(
      tester,
      gateway: FakeGateway(),
      width: width,
      height: goldenHeight(width),
      saved: Saved(
        prefs: {
          PrefKeys.gatewayUrl: 'https://gateway.test/',
          PrefKeys.language: language,
        },
      ),
      platformSecrets: true,
      overrides: [
        secretStoreProvider.overrideWithValue(UnreadableSecretStore()),
      ],
      reduceMotion: true,
    );
    container.read(themeModeProvider.notifier).select(mode);
    await tester.pumpAndSettle();
    if (again) {
      await tester.tap(find.byKey(const Key('token-unreadable-retry')));
      await tester.pumpAndSettle();
    }
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/$name.png'),
    );
  }, variant: TargetPlatformVariant.only(platform));
}
