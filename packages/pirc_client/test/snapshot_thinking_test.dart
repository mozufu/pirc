import 'package:pirc_client/pirc_client.dart';
import 'package:test/test.dart';

SessionState _state(String level) => snapshotState({
  'session': {'id': 's', 'nodeId': 'n', 'workspaceId': 'w'},
  'agent': {'thinkingLevel': level},
});

void main() {
  test('a snapshot keeps every thinking level, max included', () {
    for (final level in [
      'off',
      'minimal',
      'low',
      'medium',
      'high',
      'xhigh',
      'max',
    ]) {
      expect(_state(level).thinkingLevel, level);
    }
    expect(_state('loud').thinkingLevel, isNull);
  });
}
