import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/connection.dart';
import 'package:pirc_app/src/platform/credentials.dart';
import 'package:pirc_app/src/router.dart';

import 'support/harness.dart';

/// The channel of the macOS secret store (`flutter_secure_storage`).
const _keychain = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');

/// The secret store's channel on this platform, holding [token]. While
/// [refuses], a read fails as a denied keychain prompt or a failing Keystore
/// does.
class _SecretChannel {
  _SecretChannel(this.tester) {
    final messenger = tester.binding.defaultBinaryMessenger;
    final channel = defaultTargetPlatform == TargetPlatform.macOS
        ? _keychain
        : ChannelCredentials.channel;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      switch (call.method) {
        case 'read':
          if (refuses) {
            throw PlatformException(code: 'CREDENTIALS', message: 'refused');
          }
          return token;
        case 'write' || 'save' || 'delete' || 'deleteAll':
          changes.add(call.method);
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  }

  final WidgetTester tester;
  String? token = 'device-token';
  bool refuses = true;
  final calls = <String>[];

  /// Every call that would change the saved token.
  final changes = <String>[];
}

const _title = 'pirc could not read its sign-in';
const _again = 'It still could not be read.';

Finder get _retry => find.byKey(const Key('token-unreadable-retry'));

String _location(ProviderContainer container) =>
    container.read(routerProvider).routeInformationProvider.value.uri.path;

const _platforms = TargetPlatformVariant({
  TargetPlatform.macOS,
  TargetPlatform.android,
});

void main() {
  appTest(
    'a failed read keeps the token and offers only to read again',
    (tester) async {
      final secrets = _SecretChannel(tester);
      final gateway = FakeGateway();
      final container = await pumpApp(
        tester,
        gateway: gateway,
        platformSecrets: true,
      );

      expect(
        container.read(connectionProvider).phase,
        ConnectionPhase.tokenUnreadable,
      );
      expect(_location(container), tokenUnreadablePath);
      expect(find.text(_title), findsOneWidget);
      final mac = defaultTargetPlatform == TargetPlatform.macOS;
      expect(
        find.textContaining("your Mac's login keychain"),
        mac ? findsOneWidget : findsNothing,
      );
      expect(
        find.textContaining("this device's secure storage"),
        mac ? findsNothing : findsOneWidget,
      );
      // Neither the welcome nor pairing, and nothing sent or changed.
      expect(find.byKey(const Key('pairing-mode-toggle')), findsNothing);
      expect(gateway.requests, isEmpty);
      expect(secrets.changes, isEmpty);
      expect(secrets.calls, ['read']);

      // Refused again: the page stays and says so.
      expect(find.text(_again), findsNothing);
      await tester.tap(_retry);
      await tester.pumpAndSettle();
      expect(find.text(_title), findsOneWidget);
      expect(find.text(_again), findsOneWidget);
      expect(secrets.calls, ['read', 'read']);
      expect(secrets.changes, isEmpty);

      // Allowed: the app opens with the token it had.
      secrets.refuses = false;
      await tester.tap(_retry);
      await tester.pumpAndSettle();
      expect(container.read(connectionProvider).phase, ConnectionPhase.online);
      expect(find.text(_title), findsNothing);
      expect(_location(container), '/chat');
      expect(await gateway.tokens.last!.read(), 'device-token');
      expect(secrets.changes, isEmpty);
    },
    variant: _platforms,
  );

  appTest('a refused token that cannot be read again is kept', (tester) async {
    final secrets = _SecretChannel(tester)..refuses = false;
    final gateway = FakeGateway();
    // The Gateway refuses the token, and the store fails just before the
    // app compares it with the saved one.
    var first = true;
    gateway.json['GET /api/sessions'] = (_) {
      if (first) secrets.refuses = true;
      first = false;
      return apiError(401, 'pairing_required');
    };
    final container = await pumpApp(
      tester,
      gateway: gateway,
      platformSecrets: true,
      location: '/work',
    );

    expect(
      container.read(connectionProvider).phase,
      ConnectionPhase.tokenUnreadable,
    );
    expect(find.text(_title), findsOneWidget);
    expect(secrets.changes, isEmpty);

    // Readable again: the same refusal ends the pairing, as it does.
    secrets.refuses = false;
    await tester.tap(_retry);
    await tester.pumpAndSettle();
    expect(container.read(connectionProvider).phase, ConnectionPhase.unpaired);
    expect(secrets.changes, ['delete']);
  }, variant: _platforms);

  appTest('a device that never paired does not ask the store', (tester) async {
    final secrets = _SecretChannel(tester);
    final container = await pumpApp(
      tester,
      gateway: FakeGateway(),
      platformSecrets: true,
      saved: Saved.unpaired(),
    );

    expect(container.read(connectionProvider).phase, ConnectionPhase.unpaired);
    expect(_location(container), '/pair');
    expect(secrets.calls, isEmpty);
  });

  appTest(
    'a rotated token is not saved when the old one cannot be read',
    (tester) async {
      final secrets = _SecretChannel(tester)..refuses = false;
      final container = await pumpApp(
        tester,
        gateway: FakeGateway(),
        platformSecrets: true,
      );
      secrets.refuses = true;

      bool? replaced;
      unawaited(
        container
            .read(connectionProvider.notifier)
            .replaceToken('rotated-token', previous: 'device-token')
            .then((value) => replaced = value),
      );
      await tester.pump(const Duration(minutes: 2));

      // The Keystore is asked again later; the keychain is not.
      final silent = defaultTargetPlatform == TargetPlatform.android;
      expect(replaced, silent ? null : false);
      expect(secrets.changes, isEmpty);
      expect(
        await container.read(connectionProvider.notifier).currentToken(),
        'device-token',
      );

      secrets.refuses = false;
      await tester.pump(const Duration(minutes: 2));
      expect(replaced, silent);
      expect(secrets.changes, silent ? ['save'] : isEmpty);
    },
    variant: _platforms,
  );
}
