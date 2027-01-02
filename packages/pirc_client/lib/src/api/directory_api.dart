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
    this.waitingRemovals = 0,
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
    waitingRemovals: number(field(json, 'waitingRemovals')) ?? 0,
  );

  final String id;
  final String? role;

  /// Whether a folder on it can become a project: it accepts the mode of
  /// projects. Of a Gateway that names no modes, every node but the chat one.
  bool get takesProjects =>
      modes.isEmpty ? role != 'chat' : modes.contains('directory');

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

  /// How many projects the user removed that it still has to put away.
  final int waitingRemovals;
}

/// Where a host makes the folders of Work without a project.
@immutable
class WorkPlace {
  const WorkPlace({
    required this.display,
    required this.usualDisplay,
    this.usual = true,
    this.missing = false,
  });

  factory WorkPlace.fromJson(Object? json) => WorkPlace(
    display: str(field(json, 'display')) ?? '',
    usualDisplay: str(field(json, 'usualDisplay')) ?? '',
    usual: field(json, 'usual') != false,
    missing: field(json, 'missing') == true,
  );

  /// The folder, with `~` for the home folder.
  final String display;

  /// The one it is in when nobody chose another.
  final String usualDisplay;
  final bool usual;

  /// The chosen folder is not there, a disk that is not connected say: no
  /// new conversation starts until it is.
  final bool missing;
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
    this.standalone = false,
  });

  factory WorkspaceInfo.fromJson(Object? json) => WorkspaceInfo(
    id: text(field(json, 'id')) ?? '',
    hostId: str(field(json, 'hostId')) ?? '',
    displayName: str(field(json, 'displayName')) ?? '',
    mode: str(field(json, 'mode')),
    kind: str(field(json, 'kind')),
    available: field(json, 'available') != false,
    deleting: field(json, 'deleting') == true,
    standalone: field(json, 'standalone') == true,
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

  /// Work without a project on its node (`features.standaloneWork`, P90):
  /// each conversation in it has a folder of its own.
  final bool standalone;

  /// The node that hosts it: the part before the first `:`.
  String get nodeId {
    final colon = id.indexOf(':');
    return colon < 0 ? hostId : id.substring(0, colon);
  }
}

/// A folder of a host and the folders in it
/// (`GET /api/nodes/{nodeId}/folders`, P90).
@immutable
class HostFolder {
  const HostFolder({
    required this.path,
    required this.display,
    this.parent,
    this.takesProject = false,
    this.folders = const [],
    this.next,
    this.cut = false,
  });

  factory HostFolder.fromJson(Object? json) => HostFolder(
    path: str(field(json, 'path')) ?? '',
    display: str(field(json, 'display')) ?? str(field(json, 'path')) ?? '',
    parent: str(field(json, 'parent')),
    takesProject: field(json, 'takesProject') == true,
    folders: [
      for (final folder in array(field(json, 'folders')) ?? const [])
        ?str(field(folder, 'name')),
    ],
    next: str(field(json, 'next')),
    cut: field(json, 'cut') == true,
  );

  /// The absolute path, which names the folder in the next request.
  final String path;

  /// The path to show, with `~` for the home folder.
  final String display;

  /// The folder around it; null at the home folder, the highest one shown.
  final String? parent;

  /// Whether a project can be in this folder.
  final bool takesProject;

  /// The names of the folders in it, in the host's order. Files are not
  /// listed.
  final List<String> folders;

  /// The name after which the next page starts, when there is one.
  final String? next;

  /// The folder has more entries than the host looks through.
  final bool cut;

  /// The path of [name] in this folder.
  String child(String name) =>
      path.endsWith('/') ? '$path$name' : '$path/$name';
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

  static String _folders(String nodeId) =>
      '/api/nodes/${Uri.encodeComponent(nodeId)}/folders';

  /// The folders in [path] on a host, its home folder without one. Only for a
  /// Gateway with `features.hostFolders` ([Capabilities.showsHostFolders]); an
  /// older node behind it fails with `folders_unsupported`.
  Future<HostFolder> folders(
    String nodeId, {
    String? path,
    String search = '',
    bool hidden = false,
    String? after,
  }) async => HostFolder.fromJson(
    await api.get(
      _folders(nodeId),
      query: {
        'path': ?path,
        if (search.isNotEmpty) 'search': search,
        if (hidden) 'hidden': '1',
        'after': ?after,
      },
    ),
  );

  /// Makes the folder [name] in [parent] and answers it, still empty.
  Future<HostFolder> createFolder(
    String nodeId, {
    required String parent,
    required String name,
  }) async => HostFolder.fromJson(
    await api.post(_folders(nodeId), {'parent': parent, 'name': name}),
  );

  static String _place(String nodeId) =>
      '/api/nodes/${Uri.encodeComponent(nodeId)}/standalone-work';

  /// Where [nodeId] makes the folders of Work without a project. Only for a
  /// Gateway with `features.standaloneWork`; an older node behind it fails
  /// with `standalone_work_unsupported`.
  Future<WorkPlace> workPlace(String nodeId) async =>
      WorkPlace.fromJson(await api.get(_place(nodeId)));

  /// Makes new ones in [path], or in the usual place with null. Folders that
  /// exist stay where they are.
  Future<WorkPlace> setWorkPlace(String nodeId, String? path) async =>
      WorkPlace.fromJson(await api.put(_place(nodeId), {'path': path}));

  /// Creates a project on [nodeId]: a folder at [path] (absolute or `~/…`,
  /// which must exist), one the host makes itself ([createFolder], with
  /// `features.hostFolders`), or a per-session mode without one.
  Future<WorkspaceInfo> createWorkspace({
    required String nodeId,
    required String displayName,
    String? path,
    bool createFolder = false,
    String? mode,
  }) async => WorkspaceInfo.fromJson(
    field(
      await api.post('/api/workspaces', {
        'nodeId': nodeId,
        'displayName': displayName,
        'path': ?path,
        if (createFolder) 'createFolder': true,
        'mode': ?mode,
      }),
      'workspace',
    ),
  );

  /// Removes a project from the lists and frees its place on the host, which
  /// keeps its folder and history. Whether the host is away and does its part
  /// when it is back; a Gateway before [Capabilities.freesRemovedProjects]
  /// fails with `node_offline` then, and only hides the project.
  Future<bool> removeWorkspace(String id) async =>
      field(await api.delete(_ws(id)), 'waiting') == true;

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
