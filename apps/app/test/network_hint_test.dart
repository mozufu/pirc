import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/platform/network_hint.dart';

import 'support/harness.dart';

/// The device's network report only picks the words of a message: it is read
/// at start, followed while it changes, and says "online" where it cannot say.
void main() {
  ProviderContainer containerWith(NetworkHint hint) {
    final container = ProviderContainer(
      overrides: [networkHintProvider.overrideWithValue(hint)],
    );
    addTearDown(container.dispose);
    return container;
  }

  test('is online until the device says otherwise', () async {
    final hint = FakeNetworkHint(online: false);
    final container = containerWith(hint);
    expect(container.read(deviceOnlineProvider), isTrue);
    await Future<void>.delayed(Duration.zero);
    expect(container.read(deviceOnlineProvider), isFalse);
    expect(container.read(offlineReasonProvider), OfflineReason.noInternet);
  });

  test('follows the changes in both directions', () async {
    final hint = FakeNetworkHint();
    final container = containerWith(hint);
    container.listen(deviceOnlineProvider, (_, _) {});
    await Future<void>.delayed(Duration.zero);
    expect(
      container.read(offlineReasonProvider),
      OfflineReason.gatewayUnreachable,
    );
    hint.set(false);
    await Future<void>.delayed(Duration.zero);
    expect(container.read(offlineReasonProvider), OfflineReason.noInternet);
    hint.set(true);
    await Future<void>.delayed(Duration.zero);
    expect(
      container.read(offlineReasonProvider),
      OfflineReason.gatewayUnreachable,
    );
  });

  test('a hint that fails leaves the device online', () async {
    final container = containerWith(_BrokenHint());
    container.listen(deviceOnlineProvider, (_, _) {});
    await Future<void>.delayed(Duration.zero);
    expect(container.read(deviceOnlineProvider), isTrue);
  });
}

class _BrokenHint implements NetworkHint {
  @override
  Future<bool> current() async => throw StateError('no plugin');

  @override
  Stream<bool> get changes => const Stream.empty();
}
