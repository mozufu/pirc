// A credential store that fails for a while keeps the pairing, and one that
// lost the token says so.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/connection.dart';
import 'package:pirc_app/src/connection/storage.dart';

import 'support/harness.dart';

class _Keystore implements SilentSecretStore {
  _Keystore({String? token = 'device-token', this.lost = false})
    : inner = MemorySecretStore({deviceTokenKey: ?token});

  final MemorySecretStore inner;
  bool lost;
  bool failing = false;
  int reads = 0;

  @override
  Future<bool> wasLost() async => lost;

  @override
  Future<String?> read(String key) async {
    reads++;
    if (failing) throw PlatformException(code: 'CREDENTIALS');
    return inner.read(key);
  }

  @override
  Future<void> write(String key, String value) => inner.write(key, value);

  @override
  Future<void> delete(String key) async =>
      throw StateError('the token must be kept');
}

void main() {
  appTest('a token that cannot be read is read again until it can', (
    tester,
  ) async {
    final store = _Keystore()..failing = true;
    final container = await pumpApp(
      tester,
      gateway: FakeGateway(),
      platformSecrets: true,
      overrides: [secretStoreProvider.overrideWithValue(store)],
    );
    ConnectionPhase phase() => container.read(connectionProvider).phase;
    expect(phase(), ConnectionPhase.tokenUnreadable);
    final first = store.reads;
    await tester.pump(const Duration(seconds: 90));
    expect(store.reads, greaterThan(first));
    expect(phase(), ConnectionPhase.tokenUnreadable);

    store.failing = false;
    await tester.pump(const Duration(seconds: 90));
    await tester.pumpAndSettle();
    expect(phase(), ConnectionPhase.online);
  });

  appTest('a return to the app reads the token at once', (tester) async {
    final store = _Keystore()..failing = true;
    final container = await pumpApp(
      tester,
      gateway: FakeGateway(),
      platformSecrets: true,
      overrides: [secretStoreProvider.overrideWithValue(store)],
    );
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(seconds: 30));
    }
    store.failing = false;
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pumpAndSettle();
    expect(container.read(connectionProvider).phase, ConnectionPhase.online);
  });

  appTest('a token given up as unreadable is said on the pairing page', (
    tester,
  ) async {
    final store = _Keystore(token: null, lost: true);
    final container = await pumpApp(
      tester,
      gateway: FakeGateway(),
      platformSecrets: true,
      // The welcome of a first run would hide the reason.
      saved: Saved(prefs: {PrefKeys.gatewayUrl: 'https://gateway.test/'}),
      overrides: [secretStoreProvider.overrideWithValue(store)],
    );
    expect(container.read(connectionProvider).pairingUnreadable, isTrue);
    expect(find.byKey(const Key('pairing-unreadable')), findsOneWidget);
    expect(
      find.text(
        'This device can no longer read its saved sign-in. Pair again; your '
        'settings are kept.',
      ),
      findsOneWidget,
    );
  });
}
