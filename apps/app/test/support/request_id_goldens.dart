import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_client/pirc_client.dart';

import 'fonts.dart';
import 'harness.dart';
import 'pot_domains_fixtures.dart';
import 'session_fixture.dart';

/// The screens whose failure shows a request ID.
enum ErrorScreen { list, composer, settings }

/// A fixed ID, so that the images do not change from run to run. The fake
/// Gateway stands in for the transport, so the error carries it unchanged.
const _id = 'k3f9x2m7q1ab';

Never _failed(ApiRequest request) => throw const ApiError(
  500,
  'internal',
  'The request failed.',
  requestId: _id,
);

void requestIdGolden(
  String name, {
  required ErrorScreen screen,
  required double width,
  bool dark = false,
  String language = 'en',
  double textScale = 1,
}) {
  appTest(name.replaceAll('_', ' '), (tester) async {
    await tester.runAsync(
      () => language == 'en'
          ? loadGoldenFonts()
          : loadGoldenFonts(textFont: cjkGoldenFont),
    );
    tester.platformDispatcher.platformBrightnessTestValue = dark
        ? Brightness.dark
        : Brightness.light;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    var gateway = FakeGateway();
    switch (screen) {
      case ErrorScreen.list:
        gateway.json['GET /api/sessions'] = _failed;
      case ErrorScreen.composer:
        final session = FixtureSession('joined-mid-stream.json');
        (session.snapshot['session']! as Map)['binding'] = {
          'version': 1,
          'membership': {'revision': 3, 'legacyWorkspaceId': 'm3air:notes'},
          'execution': {
            'generation': 7,
            'workspaceId': 'm3air:notes',
            'nodeId': null,
            'modeId': 'default',
          },
        };
        session.lease = null;
        session.install(gateway);
        gateway.json['POST /api/sessions/s2/commands'] = _failed;
      case ErrorScreen.settings:
        gateway = PotDomainsFixture().install();
        gateway.json['GET /api/pots/settings/command-domains'] = _failed;
    }
    await pumpApp(
      tester,
      gateway: gateway,
      saved: Saved(
        prefs: {
          PrefKeys.gatewayUrl: 'https://gateway.test/',
          PrefKeys.language: language,
        },
      ),
      width: width,
      height: goldenHeight(width),
      location: switch (screen) {
        ErrorScreen.list => '/work',
        ErrorScreen.composer => '/work?open=s2',
        ErrorScreen.settings => '/settings/pots/domains',
      },
      reduceMotion: true,
    );
    await tester.pumpAndSettle();
    if (screen == ErrorScreen.composer) {
      await tester.enterText(find.byKey(const Key('composer-field')), 'hello');
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip(language == 'en' ? 'Send' : '送出').last);
      await tester.pumpAndSettle();
    }
    expect(find.textContaining(_id), findsOneWidget);
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/$name.png'),
    );
    await disposeApp(tester);
  });
}
