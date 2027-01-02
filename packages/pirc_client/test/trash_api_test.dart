import 'package:pirc_client/pirc_client.dart';
import 'package:test/test.dart';

import 'support/fakes.dart';

(ApiClient, FakeTransport) _answering(Object? json) {
  final transport = FakeTransport(onSend: (_) async => reply(200, json));
  return (ApiClient(transport), transport);
}

void main() {
  const pot = TrashItem(
    kind: TrashKind.pot,
    id: 'p/1',
    name: 'Scout',
    deletedAt: 1,
    removeAt: 2,
  );

  test(
    'reads what is in the trash and leaves out what it does not know',
    () async {
      final (api, transport) = _answering({
        'keepDays': 30,
        'items': [
          {
            'kind': 'work',
            'id': 's1',
            'name': 'Photos',
            'deletedAt': 5,
            'removeAt': 9,
            'removing': true,
            'waitingForHost': true,
            'problem': 'work_folder_kept',
            'nodeId': 'laptop',
            'standalone': true,
            'removeFolder': true,
          },
          {
            'kind': 'pot',
            'id': 'p1',
            'name': 'Scout',
            'appearance': {'kind': 'creature', 'swatch': 4, 'shape': 'ghost'},
          },
          {'kind': 'calendar', 'id': 'c1', 'name': 'Later'},
        ],
      });
      final trash = await TrashApi(api).list();
      expect(transport.requests.single.path, '/api/trash');
      expect(trash.keepDays, 30);
      expect([for (final item in trash.items) item.id], ['s1', 'p1']);
      final [work, scout] = trash.items;
      expect((work.removing, work.waitingForHost), (true, true));
      expect((work.standalone, work.removeFolder), (true, true));
      expect((work.nodeId, work.problem), ('laptop', TrashItem.folderKept));
      expect((work.deletedAt, work.removeAt), (5, 9));
      expect(scout.appearance?.swatch, 4);
      expect(scout.removing, isFalse);
    },
  );

  test('brings back under the name the Gateway gives', () async {
    final (api, transport) = _answering({
      'restored': {'kind': 'pot', 'id': 'p/1', 'name': 'Scout 2'},
    });
    expect(await TrashApi(api).restore(pot), 'Scout 2');
    final request = transport.requests.single;
    expect(
      (request.method, request.path),
      ('POST', '/api/trash/pot/p%2F1/restore'),
    );
  });

  test('removes one or all, and says whether that waits for a host', () async {
    final (api, transport) = _answering({'removed': false, 'waiting': 2});
    expect(await TrashApi(api).remove(pot), isFalse);
    expect(await TrashApi(api).remove(pot, removeFolder: true), isFalse);
    expect(await TrashApi(api).remove(pot, removeFolder: false), isFalse);
    expect(await TrashApi(api).empty(), 2);
    expect(
      [
        for (final r in transport.requests)
          (r.method, r.path, r.query['folder']),
      ],
      [
        ('DELETE', '/api/trash/pot/p%2F1', null),
        ('DELETE', '/api/trash/pot/p%2F1', 'remove'),
        ('DELETE', '/api/trash/pot/p%2F1', 'keep'),
        ('DELETE', '/api/trash', null),
      ],
    );
  });

  test('a Gateway keeps a trash only when it says so', () {
    Capabilities said(Object? feature) => Capabilities.fromJson({
      'apiVersion': 2,
      'features': {'trash': ?feature},
    });
    expect(said(null).keepsTrash, isFalse);
    expect(
      said({'supported': true, 'enabled': true, 'version': 1}).keepsTrash,
      isTrue,
    );
    expect(
      said({'supported': true, 'enabled': false, 'version': 1}).keepsTrash,
      isFalse,
    );
  });
}
