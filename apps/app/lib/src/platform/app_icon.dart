import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../preferences.dart';

/// The two app icons (`docs/design/brand/app-icon-{dark,light}.svg`). Dark is
/// the icon every build installs with.
enum AppIconVariant {
  dark,
  light;

  /// The variant named [name], or null.
  static AppIconVariant? named(Object? name) {
    for (final variant in values) {
      if (variant.name == name) return variant;
    }
    return null;
  }
}

/// Switches the launcher or Dock icon of the running app, through the
/// `org.mozufu.pirc/appicon` channel. Android moves the choice to the launcher
/// once the app has left the screen (a launcher may close the task of an app
/// whose icon changes under it); macOS swaps the Dock icon at once and goes
/// back to the bundle icon when the app quits.
abstract interface class AppIconPlatform {
  Future<void> select(AppIconVariant variant);
}

class ChannelAppIconPlatform implements AppIconPlatform {
  static const channel = MethodChannel('org.mozufu.pirc/appicon');

  @override
  Future<void> select(AppIconVariant variant) =>
      channel.invokeMethod<void>('select', {'variant': variant.name});
}

/// For tests: the variants asked for, in order.
class FakeAppIconPlatform implements AppIconPlatform {
  FakeAppIconPlatform({this.fails = false});

  bool fails;
  final selected = <AppIconVariant>[];

  @override
  Future<void> select(AppIconVariant variant) async {
    selected.add(variant);
    if (fails) throw PlatformException(code: 'FAILED');
  }
}

/// The icon switching of this platform: Android and macOS. Elsewhere (Web, where an
/// installed icon cannot change, and anything else) it is null: the app keeps its
/// dark icon and Settings does not offer the choice.
final appIconPlatformProvider = Provider<AppIconPlatform?>(
  (ref) =>
      !kIsWeb &&
          (defaultTargetPlatform == TargetPlatform.android ||
              defaultTargetPlatform == TargetPlatform.macOS)
      ? ChannelAppIconPlatform()
      : null,
);

/// The brightness the app shows for the Appearance setting [mode] while the
/// platform is [platform] (what `MaterialApp` resolves).
Brightness effectiveBrightness(ThemeMode mode, Brightness platform) =>
    switch (mode) {
      ThemeMode.light => Brightness.light,
      ThemeMode.dark => Brightness.dark,
      ThemeMode.system => platform,
    };

/// The icon to show: [choice] when [follow] is off, otherwise the light icon
/// while the app looks light and the dark icon while it looks dark.
AppIconVariant effectiveAppIcon({
  required bool follow,
  required AppIconVariant choice,
  required Brightness brightness,
}) {
  if (!follow) return choice;
  return brightness == Brightness.light
      ? AppIconVariant.light
      : AppIconVariant.dark;
}

/// Keeps the platform's icon equal to [effectiveAppIcon]: it asks once at
/// start and again each time the answer changes (the setting, the Appearance
/// setting or the system brightness). Where the platform cannot switch, it
/// only builds [child].
class AppIconSync extends ConsumerStatefulWidget {
  const AppIconSync({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<AppIconSync> createState() => _AppIconSyncState();
}

class _AppIconSyncState extends ConsumerState<AppIconSync> {
  AppIconPlatform? _platform;
  AppIconVariant? _sent;

  @override
  Widget build(BuildContext context) {
    final platform = ref.watch(appIconPlatformProvider);
    final follow = ref.watch(appIconFollowProvider);
    final choice = ref.watch(appIconChoiceProvider);
    final mode = ref.watch(themeModeProvider);
    final brightness = MediaQuery.platformBrightnessOf(context);
    if (platform != null) {
      final variant = effectiveAppIcon(
        follow: follow,
        choice: choice,
        brightness: effectiveBrightness(mode, brightness),
      );
      if (!identical(platform, _platform) || variant != _sent) {
        _platform = platform;
        _sent = variant;
        // A failed switch leaves the icon as it was; the next change asks again.
        unawaited(platform.select(variant).catchError((Object _) {}));
      }
    }
    return widget.child;
  }
}
