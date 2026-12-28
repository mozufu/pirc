// The Checkpoints panel open on one run, for its tests and golden images.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_client/pirc_client.dart';

import 'harness.dart';
import 'session_fixture.dart';

const checkpointsBase = '/api/sessions/s2';

Map<String, Object?> recordedWrite(String id, String path, {Map? before}) => {
  'id': id,
  'path': path,
  'tool': 'write',
  'state': 'observed',
  'before': before ?? {'kind': 'absent'},
  'after': {'kind': 'file'},
};

final shellAndTwoEdits = [
  {
    'id': 'shell',
    'path': '',
    'tool': 'bash',
    'state': 'uncovered',
    'before': {'kind': 'excluded', 'reason': 'non_direct_tool_or_writer'},
  },
  recordedWrite('first', 'main.txt'),
  recordedWrite('second', 'main.txt'),
  recordedWrite(
    'full',
    'big.bin',
    before: {'kind': 'excluded', 'reason': 'store_full'},
  ),
];

Map<String, Object?> preparedCopy(String id, {String state = 'ready'}) => {
  'id': id,
  'captureId': 'cap1',
  'state': state,
  'revision': 4,
  'manifest': {
    'paths': [
      {'path': 'main.txt', 'status': 'inverse_reviewed_observation'},
      {'path': 'other.txt', 'status': 'conflict'},
    ],
    'exclusions': {'run.log': 'git_ignored_or_unlisted'},
  },
  'continuation': null,
};

/// The panel open on its one run. [jobs] is what the list holds, and
/// [answer] replies to the posts.
Future<FixtureSession> openCheckpoints(
  WidgetTester tester, {
  List<Map<String, Object?>>? operations,
  List<Map<String, Object?>> jobs = const [],
  ApiResponse? Function(ApiRequest request)? answer,
  double width = 1300,
  double height = 900,
  Saved? saved,
}) async {
  final s = FixtureSession('joined-mid-stream.json');
  final gateway = s.install();
  gateway.capabilities = {
    ...capabilitiesJson(),
    'features': {
      ...capabilitiesJson()['features']! as Map,
      'checkpointRelease': {'supported': true, 'enabled': true, 'version': 1},
    },
  };
  gateway.routes.add((request) {
    if (request.path == '$checkpointsBase/checkpoints') {
      return reply(200, {
        'enabled': true,
        'captures': [
          {
            'id': 'cap1',
            'coverage':
                'observational: main-agent direct file tools only; shell, children',
            'created': 1,
            'operations': operations ?? [recordedWrite('op1', 'main.txt')],
          },
        ],
        'jobs': jobs,
      });
    }
    return request.path.startsWith('$checkpointsBase/checkpoints/')
        ? answer?.call(request)
        : null;
  });
  await pumpApp(
    tester,
    gateway: gateway,
    saved: saved,
    width: width,
    height: height,
    location: '/work?open=s2&side=panel:checkpoints',
    reduceMotion: true,
  );
  await tester.tap(find.byType(ListTile).first);
  await tester.pumpAndSettle();
  return s..gateway = gateway;
}
