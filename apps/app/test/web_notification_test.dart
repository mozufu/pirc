// What the Web build does with its service worker's messages: a clicked
// notification's target is routed as an Android tap is, and the worker is told
// the language the app shows.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/platform/shell_worker.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_app/src/router.dart';

import 'support/harness.dart';

void main() {
  appTest('routes a target the worker posts', (tester) async {
    final worker = FakeShellWorker();
    final container = await pumpApp(
      tester,
      gateway: FakeGateway(),
      web: true,
      overrides: [shellWorkerProvider.overrideWithValue(worker)],
    );
    String location() => container
        .read(routerProvider)
        .routeInformationProvider
        .value
        .uri
        .toString();

    worker.open(jsonEncode({'type': 'settings'}));
    await tester.pumpAndSettle();
    expect(location(), '/settings/notifications');

    // Anything that is not a target of this app moves nothing.
    for (final other in [
      '{"type":"app"}',
      '{"location":"/pair"}',
      'nonsense',
    ]) {
      worker.open(other);
      await tester.pumpAndSettle();
      expect(location(), '/settings/notifications', reason: other);
    }
  });

  appTest('tells the worker the language, at start and when it changes', (
    tester,
  ) async {
    final worker = FakeShellWorker();
    final container = await pumpApp(
      tester,
      gateway: FakeGateway(),
      saved: Saved(
        prefs: {
          PrefKeys.gatewayUrl: 'https://gateway.test/',
          PrefKeys.language: 'zh-TW',
        },
      ),
      web: true,
      overrides: [shellWorkerProvider.overrideWithValue(worker)],
    );
    expect(worker.languages, ['zh-TW']);
    container.read(languageProvider.notifier).select('en');
    await tester.pumpAndSettle();
    expect(worker.languages, ['zh-TW', 'en']);
    expect(find.byType(MaterialApp), findsOneWidget);
  });
}
