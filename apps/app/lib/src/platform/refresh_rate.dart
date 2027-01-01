import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../preferences.dart';

/// How often the screen is drawn: as the system likes, 60 times a second, or
/// as often as the display can.
enum RefreshRate {
  system,
  sixty,
  highest;

  /// The rate named [name], or null.
  static RefreshRate? named(Object? name) =>
      values.where((rate) => rate.name == name).firstOrNull;
}

/// Asks the system for a refresh rate, through the
/// `org.mozufu.pirc/refreshrate` channel. It may show another one.
abstract interface class RefreshRatePlatform {
  Future<void> select(RefreshRate rate);
}

class ChannelRefreshRatePlatform implements RefreshRatePlatform {
  static const channel = MethodChannel('org.mozufu.pirc/refreshrate');

  @override
  Future<void> select(RefreshRate rate) =>
      channel.invokeMethod<void>('select', {'rate': rate.name});
}

/// For tests: the rates asked for, in order.
class FakeRefreshRatePlatform implements RefreshRatePlatform {
  final selected = <RefreshRate>[];

  @override
  Future<void> select(RefreshRate rate) async => selected.add(rate);
}

/// Android only; null elsewhere, and Settings does not offer the choice.
final refreshRatePlatformProvider = Provider<RefreshRatePlatform?>(
  (ref) => !kIsWeb && defaultTargetPlatform == TargetPlatform.android
      ? ChannelRefreshRatePlatform()
      : null,
);

/// Asks for the chosen rate at start and each time it changes: the system
/// forgets it when the app closes.
class RefreshRateSync extends ConsumerStatefulWidget {
  const RefreshRateSync({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<RefreshRateSync> createState() => _RefreshRateSyncState();
}

class _RefreshRateSyncState extends ConsumerState<RefreshRateSync> {
  // What a new window has without being asked.
  RefreshRate _sent = RefreshRate.system;

  @override
  Widget build(BuildContext context) {
    final platform = ref.watch(refreshRatePlatformProvider);
    final rate = ref.watch(refreshRateProvider);
    if (platform != null && rate != _sent) {
      _sent = rate;
      // Without an answer the rate stays as it was.
      unawaited(platform.select(rate).catchError((Object _) {}));
    }
    return widget.child;
  }
}
