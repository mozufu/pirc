import 'package:meta/meta.dart';

import '../api_client.dart';
import '../json.dart';

/// The model reference that chooses Antigravity for a new Work conversation,
/// as `pirc_protocol::antigravity` has it. It is never in the model catalog.
const antigravityProvider = 'antigravity';
const antigravityModel = 'default';

/// The program's name, the same in every language.
const antigravityName = 'Antigravity';

/// The version of the notice this app shows before it switches Antigravity
/// on. It changes with the notice's text, as the Gateway's does.
const antigravityNoticeVersion = 1;

/// Whether a model reference chooses Antigravity.
bool isAntigravity(String? provider, String? model) =>
    provider == antigravityProvider && model == antigravityModel;

/// Whether a node can run Antigravity.
enum AntigravityState {
  /// The node does not answer the status route.
  nodeTooOld('node_too_old'),

  /// Not on this platform or sandbox.
  unsupported('unsupported'),
  notInstalled('not_installed'),
  tooOld('too_old'),
  notSignedIn('not_signed_in'),

  /// The program could not say, for one when Google cannot be reached.
  couldNotCheck('could_not_check'),
  ready('ready');

  const AntigravityState(this.wire);

  /// The name the Gateway uses.
  final String wire;

  /// The state named [wire], or null for one this app does not know.
  static AntigravityState? fromWire(String? wire) {
    for (final state in values) {
      if (state.wire == wire) return state;
    }
    return null;
  }
}

/// The node state behind a 409 `antigravity_node_unready`, told by the
/// Gateway's fixed message; null for any other text.
AntigravityState? antigravityStateOfRefusal(String message) =>
    switch (message) {
      'Update this node to run Antigravity' => AntigravityState.nodeTooOld,
      'Antigravity conversations are not supported on this node yet' =>
        AntigravityState.unsupported,
      'Install the Antigravity CLI on this node' =>
        AntigravityState.notInstalled,
      'Update the Antigravity CLI on this node' => AntigravityState.tooOld,
      'Sign in to Antigravity on this node' => AntigravityState.notSignedIn,
      'Antigravity could not be checked on this node' =>
        AntigravityState.couldNotCheck,
      _ => null,
    };

/// A node's answer (`GET /api/antigravity/nodes/{nodeId}`).
@immutable
class AntigravityStatus {
  const AntigravityStatus(
    this.state, {
    this.version,
    this.signInCommand,
    this.account,
  });

  factory AntigravityStatus.fromJson(Object? json) => AntigravityStatus(
    AntigravityState.fromWire(str(field(json, 'state'))),
    version: str(field(json, 'version')),
    signInCommand: str(field(json, 'signInCommand')),
    account: str(field(json, 'account')),
  );

  /// Null for a state this app does not know.
  final AntigravityState? state;

  /// The installed version, when the program answered with one.
  final String? version;

  /// What signs in on this node, in a terminal of [account].
  final String? signInCommand;
  final String? account;

  bool get ready => state == AntigravityState.ready;
}

/// The owner's switch, and the version of the notice the Gateway asks to be
/// accepted before it goes on.
@immutable
class AntigravitySwitch {
  const AntigravitySwitch({required this.enabled, this.noticeVersion});

  factory AntigravitySwitch.fromJson(Object? json) {
    final notice = field(json, 'noticeVersion');
    return AntigravitySwitch(
      enabled: field(json, 'enabled') == true,
      noticeVersion: notice is int ? notice : null,
    );
  }

  final bool enabled;
  final int? noticeVersion;
}

/// `/api/antigravity`: the owner's switch and each node's state. Only a
/// Gateway with `features.antigravity` has it.
class AntigravityApi {
  const AntigravityApi(this.api);
  final ApiClient api;

  static const _path = '/api/antigravity';

  /// "Run Antigravity" as the Gateway has it.
  Future<AntigravitySwitch> current() async =>
      AntigravitySwitch.fromJson(await api.get(_path));

  /// Switches it on, saying which notice the user accepted
  /// ([antigravityNoticeVersion]), or off. A paired app needs the
  /// `providers` management grant.
  Future<AntigravitySwitch> setEnabled(bool enabled) async =>
      AntigravitySwitch.fromJson(
        await api.put(_path, {
          'enabled': enabled,
          if (enabled) 'noticeVersion': antigravityNoticeVersion,
        }),
      );

  /// Asks a node. Every call runs the program on the node, which asks Google
  /// about its sign-in: never poll.
  Future<AntigravityStatus> node(String nodeId) async =>
      AntigravityStatus.fromJson(
        await api.get('$_path/nodes/${Uri.encodeComponent(nodeId)}'),
      );
}
