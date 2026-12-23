import 'harness.dart';
import 'session_fixture.dart';

/// A Gateway with Claude Code conversations: the switch at [enabled] and the
/// state of each node in [states] (`GET /api/claude-code/nodes/{id}`). A
/// state may be an [apiError] instead of a name. The switch keeps what is put.
void installClaudeCode(
  FakeGateway gateway, {
  bool enabled = true,
  Map<String, Object> states = const {},
}) {
  gateway.capabilities = capabilitiesJson(claudeCode: true);
  var on = enabled;
  gateway.json['GET /api/claude-code'] = (_) => {'enabled': on};
  gateway.json['PUT /api/claude-code'] = (request) {
    on = (request.json! as Map)['enabled'] as bool;
    return {'enabled': on};
  };
  for (final MapEntry(key: id, value: state) in states.entries) {
    gateway.json['GET /api/claude-code/nodes/$id'] = (_) =>
        state is String ? {'nodeId': id, 'state': state} : state;
  }
}

/// A conversation that runs Claude Code on the node `laptop`, from the
/// mid-stream timeline fixture: its recorded model, no thinking and "Ask".
class ClaudeCodeConversation {
  ClaudeCodeConversation({
    bool running = false,
    String approvalMode = 'read-only',
    Map<String, Object?> model = const {
      'provider': 'claude-code',
      'id': 'default',
    },
  }) {
    final snapshot = session.snapshot;
    (snapshot['session']! as Map)
      ..['nodeId'] = 'laptop'
      ..['binding'] = _binding;
    snapshot['agent'] = {
      'model': model,
      'thinkingLevel': 'off',
      'approvalMode': approvalMode,
      'defaultApprovalMode': 'read-only',
    };
    if (running) snapshot['run'] = {'id': 'r1', 'status': 'running'};
    gateway = session.install();
    gateway.json['GET /api/models'] = (_) => {'models': <Object?>[]};
    gateway.json['POST /api/sessions/${session.id}/commands'] = (request) =>
        reply(202, {
          'command': {
            'id': (request.json! as Map)['commandId'],
            'sessionId': session.id,
            'status': 'accepted',
          },
        });
  }

  static const _binding = {
    'version': 1,
    'membership': {'revision': 3, 'legacyWorkspaceId': 'm3air:notes'},
    'execution': {
      'generation': 7,
      'workspaceId': 'm3air:notes',
      'nodeId': null,
      'modeId': 'default',
    },
  };

  final session = FixtureSession('joined-mid-stream.json');
  late final FakeGateway gateway;

  /// The `payload` of every command sent.
  List<Map> get payloads => [
    for (final request in gateway.sent(
      'POST',
      '/api/sessions/${session.id}/commands',
    ))
      (request.json! as Map)['payload'] as Map,
  ];
}
