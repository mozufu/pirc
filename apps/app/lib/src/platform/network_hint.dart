import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'network_hint_native.dart'
    if (dart.library.js_interop) 'network_hint_web.dart';

/// What the device says about its network: a hint only. The system may report
/// a network that reaches nothing, or none while one still works, so this
/// chooses the words of a message ("No internet connection" against "Not
/// connected to the Gateway") and never blocks an attempt to connect or send.
abstract interface class NetworkHint {
  /// The state now: false when the device reports no network.
  Future<bool> current();

  /// Every change of that state.
  Stream<bool> get changes;
}

/// The platform's hint; tests replace it with a fake.
final networkHintProvider = Provider<NetworkHint>(
  (ref) => platformNetworkHint(),
);

/// Whether the device reports a network. True until it says otherwise and
/// where it cannot say.
final deviceOnlineProvider = NotifierProvider<DeviceOnline, bool>(
  DeviceOnline.new,
);

class DeviceOnline extends Notifier<bool> {
  @override
  bool build() {
    final hint = ref.watch(networkHintProvider);
    final subscription = hint.changes.listen((online) => state = online);
    ref.onDispose(subscription.cancel);
    unawaited(
      hint.current().then<void>((online) {
        if (ref.mounted) state = online;
      }, onError: (Object _) {}),
    );
    return true;
  }
}

/// Why the app is not connected, in the words the connection status and a
/// message that was not sent share.
enum OfflineReason {
  /// The device reports no network.
  noInternet,

  /// The device has a network, but the Gateway is not answering.
  gatewayUnreachable,
}

final offlineReasonProvider = Provider<OfflineReason>(
  (ref) => ref.watch(deviceOnlineProvider)
      ? OfflineReason.gatewayUnreachable
      : OfflineReason.noInternet,
);
