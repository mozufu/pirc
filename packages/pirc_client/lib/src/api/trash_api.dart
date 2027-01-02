import 'package:meta/meta.dart';

import '../api_client.dart';
import '../json.dart';
import 'pots_api.dart' show PotAppearance;

/// What the trash holds: Work conversations, pots and groups.
enum TrashKind {
  work,
  pot,
  group;

  static TrashKind? of(Object? value) =>
      TrashKind.values.where((kind) => kind.name == value).firstOrNull;
}

/// Something the user deleted that can still be brought back, or whose final
/// removal is not done yet ([removing]).
@immutable
class TrashItem {
  const TrashItem({
    required this.kind,
    required this.id,
    required this.name,
    required this.deletedAt,
    required this.removeAt,
    this.removing = false,
    this.waitingForHost = false,
    this.problem,
    this.nodeId,
    this.project,
    this.standalone = false,
    this.removeFolder = false,
    this.appearance,
  });

  /// Null for a kind this app does not know.
  static TrashItem? fromJson(Object? json) {
    final kind = TrashKind.of(field(json, 'kind'));
    final id = str(field(json, 'id'));
    if (kind == null || id == null) return null;
    return TrashItem(
      kind: kind,
      id: id,
      name: str(field(json, 'name')) ?? '',
      deletedAt: number(field(json, 'deletedAt')) ?? 0,
      removeAt: number(field(json, 'removeAt')) ?? 0,
      removing: field(json, 'removing') == true,
      waitingForHost: field(json, 'waitingForHost') == true,
      problem: str(field(json, 'problem')),
      nodeId: str(field(json, 'nodeId')),
      project: str(field(json, 'project')),
      standalone: field(json, 'standalone') == true,
      removeFolder: field(json, 'removeFolder') == true,
      appearance: PotAppearance.fromJson(field(json, 'appearance')),
    );
  }

  final TrashKind kind;
  final String id;
  final String name;

  /// Epoch ms; [removeAt] is when it is removed for good.
  final int deletedAt;
  final int removeAt;

  /// Its final removal was asked for or is due: it cannot be brought back.
  final bool removing;

  /// [removing], and the host that holds its files is not connected.
  final bool waitingForHost;

  /// Why its host did not remove it: the host's own code, such as
  /// [folderKept].
  final String? problem;

  /// The host of Work.
  final String? nodeId;

  /// The project of Work that has one.
  final String? project;

  /// Work without a project, and whether its folder goes with it.
  final bool standalone;
  final bool removeFolder;

  /// How a pot looked.
  final PotAppearance? appearance;

  /// The [problem] of a folder its host could not remove.
  static const folderKept = 'work_folder_kept';
}

@immutable
class Trash {
  const Trash({required this.keepDays, required this.items});

  factory Trash.fromJson(Object? json) => Trash(
    keepDays: number(field(json, 'keepDays')) ?? 30,
    items: [
      for (final item in array(field(json, 'items')) ?? const [])
        ?TrashItem.fromJson(item),
    ],
  );

  /// How long something stays before it is removed for good.
  final int keepDays;

  /// Newest first.
  final List<TrashItem> items;
}

/// `/api/trash` (P86), of a Gateway with `features.trash`.
class TrashApi {
  const TrashApi(this.api);
  final ApiClient api;

  static String _path(TrashItem item) =>
      '/api/trash/${item.kind.name}/${Uri.encodeComponent(item.id)}';

  Future<Trash> list() async => Trash.fromJson(await api.get('/api/trash'));

  /// Brings it back; returns its name, which gets a number when another took
  /// it meanwhile.
  Future<String> restore(TrashItem item) async =>
      str(
        field(
          field(await api.post('${_path(item)}/restore'), 'restored'),
          'name',
        ),
      ) ??
      item.name;

  /// Removes it for good; false when that waits for its host.
  /// [removeFolder] changes what was chosen for the folder of Work without a
  /// project.
  Future<bool> remove(TrashItem item, {bool? removeFolder}) async =>
      field(
        await api.delete(
          _path(item),
          query: {
            'folder': ?switch (removeFolder) {
              true => 'remove',
              false => 'keep',
              null => null,
            },
          },
        ),
        'removed',
      ) ==
      true;

  /// Removes everything for good; returns how many wait for their host.
  Future<int> empty() async =>
      number(field(await api.delete('/api/trash'), 'waiting')) ?? 0;
}
