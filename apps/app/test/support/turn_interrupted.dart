// A work conversation whose latest reply was cut off, for the widget and
// golden tests of asking for it again.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_client/pirc_client.dart';

import 'harness.dart';
import 'session_fixture.dart';

const commandsPath = '/api/sessions/s2/commands';

/// Opens a conversation that ends with a reply of [text] that failed with
/// [error]; [later] are the history entries after it.
Future<FakeGateway> openInterrupted(
  WidgetTester tester, {
  String error = streamInterruptedError,
  String text = 'The first half of the answer',
  List<Map<String, Object?>> later = const [],
  double width = 1300,
  double height = 900,
  String language = 'en',
  ThemeMode mode = ThemeMode.light,
}) async {
  final session = FixtureSession('joined-mid-stream.json');
  (session.snapshot['history']! as List).addAll([
    {
      'role': 'assistant',
      'content': [
        {'type': 'text', 'text': text},
      ],
      'stopReason': 'error',
      'errorMessage': error,
      'timestamp': 1600,
    },
    ...later,
  ]);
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
  session.snapshot['run'] = {'id': 'r1', 'status': 'failed'};
  final gateway = session.install();
  session.gateway = gateway;
  gateway.json['GET /api/models'] = (_) => {'models': <Object?>[]};
  gateway.json['POST $commandsPath'] = (request) => reply(202, {
    'command': {
      'id': (request.json! as Map)['commandId'],
      'sessionId': 's2',
      'status': 'accepted',
    },
  });
  final container = await pumpApp(
    tester,
    gateway: gateway,
    width: width,
    height: height,
    location: '/work?open=s2',
    reduceMotion: true,
    saved: Saved(
      prefs: {
        PrefKeys.gatewayUrl: 'https://gateway.test/',
        PrefKeys.language: language,
      },
    ),
  );
  if (mode != ThemeMode.light) {
    container.read(themeModeProvider.notifier).select(mode);
  }
  await tester.pumpAndSettle();
  return gateway;
}
