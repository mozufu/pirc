import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/cache/snapshot_reads.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_client/pirc_client.dart';

import 'support/harness.dart';
import 'support/saved_visits.dart';
import 'support/work_fixtures.dart';

/// "This is a shared computer, do not keep data on this device" (Web only):
/// offered where the user signs in and in the account settings; on, the saved
/// answers stay in memory for the session and nothing of whose they are is
/// kept.
final _tile = find.byKey(const ValueKey('shared-computer'));

class _SignedOut extends FakeGateway {
  @override
  Future<ApiResponse> answer(ApiRequest request) async {
    requests.add(request);
    return apiError(401, 'unauthenticated');
  }
}

void main() {
  appTest('the Web sign-in page offers the choice, and it is remembered', (
    tester,
  ) async {
    final container = await pumpApp(tester, gateway: _SignedOut(), web: true);
    expect(find.text('Sign in again'), findsOneWidget);
    expect(_tile, findsOneWidget);
    expect(
      find.text('This is a shared computer, do not keep data on this device'),
      findsOneWidget,
    );
    expect(container.read(sharedComputerProvider), isFalse);

    await tester.tap(_tile);
    await tester.pumpAndSettle();
    expect(container.read(sharedComputerProvider), isTrue);
    expect(
      container
          .read(sharedPreferencesProvider)
          .getBool(PrefKeys.sharedComputer),
      isTrue,
    );
  });

  appTest('the account settings change it later, and it forgets whose lists '
      'were saved', (tester) async {
    final work = WorkFixture();
    final last = await firstVisit(tester, work.install(), '/work');
    expect(last.saved.prefs.containsKey(snapshotIdentityKey), isTrue);

    final container = await pumpApp(
      tester,
      gateway: work.install(),
      saved: last.saved,
      web: true,
      location: '/settings/account',
      overrides: [
        persistentSnapshotBackendProvider.overrideWithValue(last.backend),
      ],
    );
    expect(_tile, findsOneWidget);
    expect(await last.backend.list(), isNotEmpty);

    await tester.tap(_tile);
    await tester.pumpAndSettle();
    expect(container.read(sharedComputerProvider), isTrue);
    final prefs = container.read(sharedPreferencesProvider);
    expect(prefs.containsKey(snapshotIdentityKey), isFalse);
    // What the device held is deleted, and nothing new is written to it.
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    expect(await last.backend.list(), isEmpty);

    // Turning it off again keeps from then on.
    await tester.tap(_tile);
    await tester.pumpAndSettle();
    expect(container.read(sharedComputerProvider), isFalse);
    expect(prefs.getBool(PrefKeys.sharedComputer), isFalse);
  });

  appTest('a native build has no such choice and always keeps', (tester) async {
    final container = await pumpApp(
      tester,
      gateway: FakeGateway(),
      location: '/settings/account',
    );
    expect(_tile, findsNothing);
    container.read(sharedComputerProvider.notifier).select(true);
    expect(container.read(sharedComputerProvider), isFalse);
  });
}
