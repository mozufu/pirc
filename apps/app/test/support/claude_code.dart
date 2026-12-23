import 'harness.dart';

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
