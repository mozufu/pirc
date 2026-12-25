import 'harness.dart';

/// A Gateway with Antigravity conversations: the switch at [enabled] and the
/// state of each node in [states] (`GET /api/antigravity/nodes/{id}`). A
/// state may be an [apiError] or a whole answer instead of a name. The switch
/// keeps what is put.
void installAntigravity(
  FakeGateway gateway, {
  bool enabled = true,
  int noticeVersion = 1,
  Map<String, Object> states = const {},
}) {
  gateway.capabilities = capabilitiesJson(antigravity: true);
  var on = enabled;
  Map<String, Object?> current() => {
    'enabled': on,
    'noticeVersion': noticeVersion,
  };
  gateway.json['GET /api/antigravity'] = (_) => current();
  gateway.json['PUT /api/antigravity'] = (request) {
    on = (request.json! as Map)['enabled'] as bool;
    return current();
  };
  for (final MapEntry(key: id, value: state) in states.entries) {
    gateway.json['GET /api/antigravity/nodes/$id'] = (_) =>
        state is String ? {'nodeId': id, 'state': state} : state;
  }
}

/// A node that is not signed in, with the command that signs in there.
Map<String, Object?> signedOutNode(String id, {String? account = 'ana'}) => {
  'nodeId': id,
  'state': 'not_signed_in',
  'version': '1.6.4',
  'signInCommand':
      'env PIRC_STATE_DIR=/var/lib/pirc-node /usr/bin/pirc-node antigravity '
      'login',
  'account': ?account,
};
