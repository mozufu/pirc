import 'package:pirc_client/pirc_client.dart';

import 'first_send.dart';
import 'harness.dart';
import 'work_fixtures.dart';

const standaloneId = 'laptop:standalone-work';

Map<String, Object?> standaloneJson(String node) => {
  'id': '$node:standalone-work',
  'hostId': node,
  'displayName': 'Standalone',
  'standalone': true,
};

/// Hosts `laptop` (with the project "pirc") and `studio`, both with
/// standalone Work, and conversations in all of it.
class StandaloneFixture {
  StandaloneFixture({Map<String, Object?>? capabilities})
    : gateway = FakeGateway(
        capabilities: capabilities ?? capabilitiesJson(hostFolders: true),
      ) {
    submissions = FakeSubmissions(gateway);
    gateway.json['GET /api/nodes'] = (_) => {
      'nodes': [
        for (final id in online)
          {
            'id': id,
            'role': 'node',
            'modes': ['directory'],
            'workspaces': <Object?>[],
          },
      ],
    };
    gateway.json['GET /api/workspaces'] = (_) => {'workspaces': workspaces};
    gateway.json['GET /api/sessions'] = (_) => {'sessions': sessions};
    for (final id in ['laptop', 'studio']) {
      gateway.json['GET /api/nodes/$id/standalone-work'] = (_) => _place(id);
      gateway.json['PUT /api/nodes/$id/standalone-work'] = (request) {
        final path = (request.json! as Map)['path'] as String?;
        if (refusal case final refused?) return refused;
        path == null ? places.remove(id) : places[id] = path;
        return _place(id);
      };
    }
  }

  final FakeGateway gateway;
  late final FakeSubmissions submissions;
  List<String> online = ['laptop', 'studio'];

  List<Map<String, Object?>> workspaces = [
    standaloneJson('laptop'),
    {'id': 'laptop:pirc', 'hostId': 'laptop', 'displayName': 'pirc'},
    standaloneJson('studio'),
  ];

  List<Map<String, Object?>> sessions = [
    sessionJson(
      's-poem',
      'A poem about rain',
      workspace: 'studio:standalone-work',
      node: 'studio',
      updatedAt: at(8),
    ),
    sessionJson(
      's-fix',
      'Fix the login keyboard',
      workspace: 'laptop:pirc',
      node: 'laptop',
      updatedAt: at(10),
    ),
    sessionJson(
      's-rename',
      'Rename the holiday photos',
      workspace: standaloneId,
      node: 'laptop',
      updatedAt: at(7),
    ),
  ];

  /// The place somebody chose, by host.
  final places = <String, String>{};

  /// Hosts whose chosen place is not there.
  final missing = <String>{};
  ApiResponse? refusal;

  Map<String, Object?> _place(String id) => {
    'display': places[id] ?? '~/pirc/work',
    'usual': !places.containsKey(id),
    'usualDisplay': '~/pirc/work',
    'missing': missing.contains(id),
  };

  /// Where the prepared messages went, in order.
  List<Object?> get sentTo => [
    for (final request in gateway.sent(
      'POST',
      '/api/conversation-submissions/prepare',
    ))
      ((request.json! as Map)['submission']! as Map)['workspaceId'],
  ];
}
