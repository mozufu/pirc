import 'package:pirc_client/pirc_client.dart';

import 'harness.dart';
import 'standalone_work.dart';

/// The project "pirc" on the host `laptop`, and a Gateway that frees the
/// places of removed projects. [answer] is what it says to the removal.
class RemovalFixture extends StandaloneFixture {
  RemovalFixture({bool frees = true, this.lists = true})
    : super(
        capabilities: capabilitiesJson(
          hostFolders: true,
          offlineNodes: lists,
          workspaceRemoval: frees,
        ),
      ) {
    gateway.json['GET /api/nodes'] = (_) => {
      'nodes': [
        for (final id in ['laptop', 'studio'])
          {
            'id': id,
            'role': 'node',
            'online': online.contains(id),
            if (online.contains(id)) 'modes': ['directory'],
            if (waiting case final count when count > 0 && id == 'laptop')
              'waitingRemovals': count,
          },
      ],
    };
    gateway.json['GET /api/workspaces/laptop%3Apirc/capabilities'] = (_) => {
      'capabilities': {'version': 1},
    };
    gateway.json[removal] = (_) {
      final said = answer();
      if (said is! ApiResponse || said.status < 300) {
        workspaces.removeWhere((it) => it['id'] == 'laptop:pirc');
        sessions.removeWhere((it) => it['workspaceId'] == 'laptop:pirc');
      }
      return said;
    };
  }

  static const removal = 'DELETE /api/workspaces/laptop%3Apirc';
  final bool lists;
  int waiting = 0;
  Object? Function() answer = () => reply(204);

  /// The host is away: the Gateway hides the project and remembers.
  void away() {
    online = ['studio'];
    answer = () {
      waiting = 1;
      return reply(202, {'waiting': true});
    };
  }

  int get asked =>
      gateway.sent('DELETE', '/api/workspaces/laptop%3Apirc').length;
}
