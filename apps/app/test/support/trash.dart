import 'package:pirc_client/pirc_client.dart';

import 'harness.dart';
import 'work_fixtures.dart';

/// Has [gateway] say that it keeps a trash, besides what it says already.
void withTrash(FakeGateway gateway) {
  gateway.capabilities = {
    ...gateway.capabilities,
    'features': {
      ...gateway.capabilities['features']! as Map,
      'trash': {'supported': true, 'enabled': true, 'version': 1},
    },
  };
}

/// The trash of a Gateway: Work in a project and without one, a pot, a group,
/// and Work whose final removal waits for its host or was refused there.
class FakeTrash {
  FakeTrash(this.gateway) {
    withTrash(gateway);
    gateway.json['GET /api/trash'] = (_) => {'keepDays': 30, 'items': items};
    gateway.json['DELETE /api/trash'] = (_) {
      final left = items.where((item) => item['removing'] == true).toList();
      items = left;
      return {'waiting': left.length};
    };
    gateway.routes.add((request) {
      final match = RegExp(
        r'^/api/trash/(\w+)/([^/]+?)(/restore)?$',
      ).firstMatch(request.path);
      if (match == null) return null;
      changes.add(
        '${request.method} ${request.path}'
        '${request.query.isEmpty ? '' : '?folder=${request.query['folder']}'}',
      );
      if (refusal case final refused?) return refused;
      final item = items.firstWhere(
        (item) => item['kind'] == match[1] && item['id'] == match[2],
      );
      items = [...items]..remove(item);
      return reply(
        200,
        match[3] == null
            ? {'removed': true}
            : {
                'restored': {
                  'kind': match[1],
                  'id': match[2],
                  'name': restoredAs ?? item['name'],
                },
              },
      );
    });
  }

  final FakeGateway gateway;

  /// What was asked for, in order.
  final changes = <String>[];
  ApiResponse? refusal;

  /// The name something gets back when its own was taken.
  String? restoredAs;

  static Map<String, Object?> item(
    String kind,
    String id,
    String name, {
    int daysLeft = 30,
    Map<String, Object?> more = const {},
  }) => {
    'kind': kind,
    'id': id,
    'name': name,
    'deletedAt': fixedNow
        .subtract(Duration(days: 30 - daysLeft))
        .millisecondsSinceEpoch,
    'removeAt': fixedNow.add(Duration(days: daysLeft)).millisecondsSinceEpoch,
    'removing': false,
    'waitingForHost': false,
    ...more,
  };

  List<Map<String, Object?>> items = [
    item(
      'work',
      's-parser',
      'Try the new parser',
      more: {'nodeId': 'laptop', 'project': 'pirc'},
    ),
    item(
      'pot',
      'p-scout',
      'Scout',
      daysLeft: 24,
      more: {
        'appearance': {'kind': 'creature', 'swatch': 4, 'shape': 'ghost'},
      },
    ),
    item(
      'work',
      's-photos',
      'Rename the holiday photos',
      daysLeft: 12,
      more: {'nodeId': 'studio', 'standalone': true, 'removeFolder': true},
    ),
    item('group', 't-trip', 'Trip to Kyoto', daysLeft: 3),
    item(
      'work',
      's-away',
      'Compare the two backups',
      daysLeft: 0,
      more: {
        'nodeId': 'studio',
        'project': 'backups',
        'removing': true,
        'waitingForHost': true,
      },
    ),
    item(
      'work',
      's-kept',
      'Draw the floor plan',
      daysLeft: 0,
      more: {
        'nodeId': 'laptop',
        'standalone': true,
        'removeFolder': true,
        'removing': true,
        'problem': 'work_folder_kept',
      },
    ),
  ];
}
