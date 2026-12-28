import 'package:meta/meta.dart';

import '../api_client.dart';
import '../json.dart';

/// A workspace as a node registered it (`GET /api/nodes`).
@immutable
class NodeWorkspace {
  const NodeWorkspace({
    required this.id,
    required this.displayName,
    this.mode,
    this.available = true,
  });

  factory NodeWorkspace.fromJson(Object? json) => NodeWorkspace(
    id: text(field(json, 'id')) ?? '',
    displayName: str(field(json, 'displayName')) ?? '',
    mode: str(field(json, 'mode')),
    available: field(json, 'available') != false,
  );

  /// The node's own id (without the `<nodeId>:` prefix).
  final String id;
  final String displayName;
  final String? mode;

  /// False when the Gateway does not know its mode.
  final bool available;
}

/// A node (host) as `GET /api/nodes` lists it: one that is connected, or, when
/// asked with `includeOffline` of a Gateway that announces
/// `features.offlineNodes`, one that registered since the Gateway started and
/// is not connected now ([online] is false). An
/// offline node lists no [modes], [workspaces] or [connectedAt]. Anything that
/// sends work to a node checks [online] first.
@immutable
class NodeInfo {
  const NodeInfo({
    required this.id,
    this.role,
    this.online = true,
    this.machine,
    this.modes = const [],
    this.workspaces = const [],
    this.connectedAt,
    this.lastSeenAt,
    this.duplicateRefused = false,
  });

  factory NodeInfo.fromJson(Object? json) => NodeInfo(
    id: text(field(json, 'id')) ?? '',
    role: str(field(json, 'role')),
    // A Gateway before offline nodes lists connected nodes only, and says
    // nothing: a node is online unless it says so.
    online: field(json, 'online') != false,
    machine: str(field(json, 'machine')),
    modes: [
      for (final mode in array(field(json, 'modes')) ?? const [])
        if (mode is String) mode,
    ],
    workspaces: [
      for (final workspace in array(field(json, 'workspaces')) ?? const [])
        NodeWorkspace.fromJson(workspace),
    ],
    connectedAt: number(field(json, 'connectedAt')),
    lastSeenAt: number(field(json, 'lastSeenAt')),
    duplicateRefused: field(json, 'duplicateRefused') == true,
  );

  final String id;
  final String? role;

  /// Connected now. False only for a node an offline-listing Gateway names
  /// after it disconnected; true when the Gateway does not say.
  final bool online;

  /// An opaque hash of the machine the node runs on (P77): two nodes with the
  /// same one share a machine. Null when the node did not say.
  final String? machine;
  final List<String> modes;
  final List<NodeWorkspace> workspaces;
  final int? connectedAt;
  final int? lastSeenAt;

  /// Another machine lately tried to connect with this node's identity and
  /// the Gateway refused it. False from a Gateway before it did.
  final bool duplicateRefused;
}

/// A workspace (project) the user can see (`GET /api/workspaces`).
@immutable
class WorkspaceInfo {
  const WorkspaceInfo({
    required this.id,
    required this.hostId,
    required this.displayName,
    this.mode,
    this.kind,
    this.available = true,
    this.deleting = false,
  });

  factory WorkspaceInfo.fromJson(Object? json) => WorkspaceInfo(
    id: text(field(json, 'id')) ?? '',
    hostId: str(field(json, 'hostId')) ?? '',
    displayName: str(field(json, 'displayName')) ?? '',
    mode: str(field(json, 'mode')),
    kind: str(field(json, 'kind')),
    available: field(json, 'available') != false,
    deleting: field(json, 'deleting') == true,
  );

  /// `<nodeId>:<local id>`.
  final String id;
  final String hostId;
  final String displayName;
  final String? mode;

  /// `chat` or `directory`, when the Gateway knows the mode.
  final String? kind;
  final bool available;

  /// Its deletion has not finished; only its owner sees it.
  final bool deleting;

  /// The node that hosts it: the part before the first `:`.
  String get nodeId {
    final colon = id.indexOf(':');
    return colon < 0 ? hostId : id.substring(0, colon);
  }
}

/// Nodes and workspaces (projects).
class DirectoryApi {
  const DirectoryApi(this.api);
  final ApiClient api;

  /// The connected nodes. With [includeOffline], also the ones that went
  /// offline since the Gateway started (`online == false`, after the
  /// connected ones): ask only of a Gateway whose `features.offlineNodes` is
  /// there ([Capabilities.listsOfflineNodes]); an older Gateway ignores the
  /// parameter, and a newer one refuses a value other than the one sent.
  Future<List<NodeInfo>> nodes({bool includeOffline = false}) async => [
    for (final node
        in array(
              field(
                await api.get(
                  '/api/nodes',
                  query: {if (includeOffline) 'includeOffline': '1'},
                ),
                'nodes',
              ),
            ) ??
            const [])
      NodeInfo.fromJson(node),
  ];

  /// The node bound to host pots (`GET /api/assistant/node`): its ID, null
  /// when none is bound, and whether it is connected.
  Future<({String? nodeId, bool online})> chatNode() async {
    final reply = await api.get('/api/assistant/node');
    return (
      nodeId: str(field(reply, 'nodeId')),
      online: field(reply, 'online') == true,
    );
  }

  /// Unbinds the chat node, so that another can register. The Gateway takes
  /// this from a browser only, and answers 409 when [nodeId] is not bound.
  Future<void> releaseChatNode(String nodeId) async {
    await api.post('/api/assistant/node/release', {'nodeId': nodeId});
  }

  Future<List<WorkspaceInfo>> workspaces() async => [
    for (final workspace
        in array(field(await api.get('/api/workspaces'), 'workspaces')) ??
            const [])
      WorkspaceInfo.fromJson(workspace),
  ];

  static String _ws(String id) => '/api/workspaces/${Uri.encodeComponent(id)}';

  /// Creates a project on [nodeId]: a folder at [path] (absolute or `~/…`,
  /// which must exist), or a per-session mode without one.
  Future<WorkspaceInfo> createWorkspace({
    required String nodeId,
    required String displayName,
    String? path,
    String? mode,
  }) async => WorkspaceInfo.fromJson(
    field(
      await api.post('/api/workspaces', {
        'nodeId': nodeId,
        'displayName': displayName,
        'path': ?path,
        'mode': ?mode,
      }),
      'workspace',
    ),
  );

  /// Removes a project from the lists; the host keeps its folder and
  /// history. Fails with `node_offline` while its host is offline.
  Future<void> removeWorkspace(String id) => api.delete(_ws(id));

  /// `{version, memory_search, remote_recall, schedules, web_search}`.
  Future<Map<String, Object?>> capabilities(String id) async =>
      object(field(await api.get('${_ws(id)}/capabilities'), 'capabilities')) ??
      const {};

  Future<Map<String, Object?>> setCapabilities(
    String id,
    Map<String, Object?> changes,
  ) async =>
      object(
        field(
          await api.patch('${_ws(id)}/capabilities', {'capabilities': changes}),
          'capabilities',
        ),
      ) ??
      const {};

  /// The project config summary (`hooks`, `env`, `allowedPaths`,
  /// `defaultModel`, `hash`, `trusted`, `empty`, or `error`).
  Future<Map<String, Object?>> projectConfig(String id) async =>
      object(field(await api.get('${_ws(id)}/project-config'), 'project')) ??
      const {};

  /// Trusts the config shown with [hash], or withdraws trust. A changed
  /// config answers 409: show it again before trusting.
  Future<Map<String, Object?>> trustProject(String id, {String? hash}) async =>
      object(
        field(
          await api.post(
            '${_ws(id)}/project-trust',
            hash == null ? {'trusted': false} : {'trusted': true, 'hash': hash},
          ),
          'project',
        ),
      ) ??
      const {};
}
