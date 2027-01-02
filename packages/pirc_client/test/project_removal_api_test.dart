import 'package:pirc_client/pirc_client.dart';
import 'package:test/test.dart';

import 'support/fakes.dart';

void main() {
  test('removing a project says whether its host is waited for', () async {
    for (final (status, body, waiting) in <(int, Object?, bool)>[
      (204, null, false),
      (202, {'waiting': true}, true),
    ]) {
      final transport = FakeTransport(onSend: (_) async => reply(status, body));
      final answer = await DirectoryApi(
        ApiClient(transport),
      ).removeWorkspace('laptop:a b');
      expect(answer, waiting);
      expect(transport.requests.single.method, 'DELETE');
      expect(transport.requests.single.path, '/api/workspaces/laptop%3Aa%20b');
    }
  });

  test('a host says how many removed projects it still has', () {
    expect(
      NodeInfo.fromJson({'id': 'a', 'waitingRemovals': 2}).waitingRemovals,
      2,
    );
    expect(NodeInfo.fromJson({'id': 'a'}).waitingRemovals, 0);
  });

  test('only features.workspaceRemoval says that a place is freed', () {
    bool of(Object? feature) => Capabilities.fromJson({
      'apiVersion': 2,
      'features': {'workspaceRemoval': ?feature},
    }).freesRemovedProjects;
    expect(of({'supported': true, 'enabled': true, 'version': 1}), isTrue);
    for (final feature in <Object?>[
      null,
      {'supported': true, 'enabled': true},
      {'supported': true, 'enabled': false, 'version': 1},
    ]) {
      expect(of(feature), isFalse, reason: '$feature');
    }
  });
}
