import 'package:meta/meta.dart';

import '../api_client.dart';
import '../json.dart';

/// The model reference that chooses Claude Code for a new Work conversation,
/// as `pirc_protocol::claude_code` has it. It is never in the model catalog.
const claudeCodeProvider = 'claude-code';
const claudeCodeModel = 'default';

/// The program's name, the same in every language.
const claudeCodeName = 'Claude Code';

/// Whether a model reference chooses Claude Code.
bool isClaudeCode(String? provider, String? model) =>
    provider == claudeCodeProvider && model == claudeCodeModel;

/// Whether a node can run Claude Code.
enum ClaudeCodeState {
  /// The node does not answer the status route.
  nodeTooOld('node_too_old'),

  /// Not on this platform or sandbox.
  unsupported('unsupported'),
  notInstalled('not_installed'),
  tooOld('too_old'),
  notSignedIn('not_signed_in'),
  ready('ready');

  const ClaudeCodeState(this.wire);

  /// The name the Gateway uses.
  final String wire;

  /// The state named [wire], or null for one this app does not know.
  static ClaudeCodeState? fromWire(String? wire) {
    for (final state in values) {
      if (state.wire == wire) return state;
    }
    return null;
  }
}

/// The node state behind a 409 `claude_code_node_unready`, told by the
/// Gateway's fixed message; null for any other text.
ClaudeCodeState? claudeCodeStateOfRefusal(String message) => switch (message) {
  'Update this node to run Claude Code' => ClaudeCodeState.nodeTooOld,
  'Claude Code conversations are not supported on this node yet' =>
    ClaudeCodeState.unsupported,
  'Install Claude Code on this node' => ClaudeCodeState.notInstalled,
  'Update Claude Code on this node' => ClaudeCodeState.tooOld,
  'Sign in to Claude Code on this node' => ClaudeCodeState.notSignedIn,
  _ => null,
};

/// A node's answer (`GET /api/claude-code/nodes/{nodeId}`).
@immutable
class ClaudeCodeStatus {
  const ClaudeCodeStatus(this.state, {this.version});

  factory ClaudeCodeStatus.fromJson(Object? json) => ClaudeCodeStatus(
    ClaudeCodeState.fromWire(str(field(json, 'state'))),
    version: str(field(json, 'version')),
  );

  /// Null for a state this app does not know.
  final ClaudeCodeState? state;

  /// The installed version, when the program answered with one.
  final String? version;

  bool get ready => state == ClaudeCodeState.ready;
}

/// `/api/claude-code`: the owner's switch and each node's state. Only a
/// Gateway with `features.claudeCode` has it.
class ClaudeCodeApi {
  const ClaudeCodeApi(this.api);
  final ApiClient api;

  static const _path = '/api/claude-code';

  /// Whether "Run Claude Code" is on.
  Future<bool> enabled() async =>
      field(await api.get(_path), 'enabled') == true;

  /// Switches it and returns what the Gateway saved. A paired app needs the
  /// `providers` management grant.
  Future<bool> setEnabled(bool enabled) async =>
      field(await api.put(_path, {'enabled': enabled}), 'enabled') == true;

  /// Asks a node. Every call runs the program on the node: never poll.
  Future<ClaudeCodeStatus> node(String nodeId) async =>
      ClaudeCodeStatus.fromJson(
        await api.get('$_path/nodes/${Uri.encodeComponent(nodeId)}'),
      );
}
