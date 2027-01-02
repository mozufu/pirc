import 'package:pirc_client/pirc_client.dart';

import 'harness.dart';

/// A host `laptop` whose folders are [tree]: a path below the home folder
/// (empty for the home folder) and the names in it. [page] names are in one
/// answer.
class FakeHostFolders {
  FakeHostFolders(
    FakeGateway gateway, {
    Map<String, List<String>>? tree,
    this.page = 200,
  }) : tree =
           tree ??
           {
             '': ['code', 'Documents', 'notes'],
             'code': ['app', 'website'],
             'code/app': <String>[],
             'code/website': <String>[],
             'Documents': <String>[],
             'notes': <String>[],
           } {
    gateway.json['GET /api/nodes/laptop/folders'] = _list;
    gateway.json['POST /api/nodes/laptop/folders'] = _create;
  }

  static const home = '/home/me';

  final Map<String, List<String>> tree;
  final int page;

  /// Names that are listed only when hidden ones are asked for.
  final hidden = {'.config'};

  static String _inside(String path) => switch (path) {
    '~' || home => '',
    _ when path.startsWith('~/') => path.substring(2),
    _ when path.startsWith('$home/') => path.substring(home.length + 1),
    _ => '?',
  };

  Map<String, Object?> _place(String inside) => {
    'path': inside.isEmpty ? home : '$home/$inside',
    'display': inside.isEmpty ? '~' : '~/$inside',
    if (inside.isNotEmpty)
      'parent': inside.contains('/')
          ? '$home/${inside.substring(0, inside.lastIndexOf('/'))}'
          : home,
    'takesProject': inside.isNotEmpty,
  };

  Object? _list(ApiRequest request) {
    final query = request.query;
    final inside = _inside(query['path'] ?? '~');
    final names = tree[inside];
    if (names == null) {
      return apiError(404, 'folder_not_found', 'The folder does not exist');
    }
    final search = (query['search'] ?? '').toLowerCase();
    var shown = [
      for (final name in names)
        if (name.toLowerCase().contains(search) &&
            (query['hidden'] == '1' || !hidden.contains(name)))
          name,
    ];
    if (query['after'] case final after?) {
      shown = shown.sublist(shown.indexOf(after) + 1);
    }
    final more = shown.length > page;
    shown = shown.take(page).toList();
    return {
      ..._place(inside),
      'folders': [
        for (final name in shown) {'name': name},
      ],
      if (more) 'next': shown.last,
    };
  }

  Object? _create(ApiRequest request) {
    final body = request.json! as Map;
    final parent = _inside('${body['parent']}');
    final name = '${body['name']}';
    if (tree[parent]!.contains(name)) {
      return apiError(
        409,
        'folder_exists',
        'There is already a file or folder with this name',
      );
    }
    final inside = parent.isEmpty ? name : '$parent/$name';
    tree[parent] = [...tree[parent]!, name];
    tree[inside] = [];
    return reply(201, {..._place(inside), 'folders': <Object?>[]});
  }
}
