import 'package:pirc_client/pirc_client.dart';

import 'harness.dart';
import 'work_fixtures.dart';

const gib = 1024 * 1024 * 1024;

/// The Gateway's and the hosts' part of Settings → Files: three files of Chat
/// and one of Work on `laptop`; `studio` is away.
class FakeFilesPage {
  FakeFilesPage(this.gateway) {
    gateway.json['GET /api/nodes'] = (_) => {
      'nodes': [
        {'id': 'laptop', 'online': true},
        {'id': 'studio', 'online': false},
      ],
    };
    gateway.json['GET /api/chat-files/space'] = (_) => space();
    gateway.json['PUT /api/chat-files'] = (request) {
      maxBytes = (request.json! as Map)['maxBytes'] as int;
      return space();
    };
    gateway.json['GET /api/chat-files'] = (request) {
      asked.add(request.query);
      if (request.query['after'] != null) return {'files': later};
      return {
        'files': _matching(files, request.query),
        if (later.isNotEmpty) 'next': '1.f-plan',
        'chats': [
          {'threadId': 't-butler', 'files': 2, 'bytes': 3200000},
          {'threadId': 't-mobile', 'files': 1, 'bytes': 1900000},
        ],
      };
    };
    gateway.routes.add((request) {
      if (request.path == '/api/nodes/laptop/files') {
        asked.add(request.query);
        return hostRefusal ??
            reply(200, {'files': _matching(hosted, request.query)});
      }
      final match = RegExp(
        r'^/api/chat-files/(f-[a-z]+)$',
      ).firstMatch(request.path);
      if (match == null) return null;
      deleted.add(match[1]!);
      if (refusal case final refused?) return refused;
      files = [
        for (final file in files)
          if (file['id'] != match[1]) file,
      ];
      return reply(204, null);
    });
  }

  final FakeGateway gateway;
  final asked = <Map<String, String>>[];
  final deleted = <String>[];
  ApiResponse? refusal;
  ApiResponse? hostRefusal;

  int usedBytes = gib + gib ~/ 5;
  int maxBytes = 5 * gib;
  int trashBytes = 0;

  Map<String, Object?> space() => {
    'usedBytes': usedBytes,
    'maxBytes': maxBytes,
    'trashBytes': trashBytes,
    'level': usedBytes * 100 >= maxBytes * 95
        ? 95
        : usedBytes * 100 >= maxBytes * 80
        ? 80
        : 0,
  };

  static List<Map<String, Object?>> _matching(
    List<Map<String, Object?>> files,
    Map<String, String> query,
  ) => [
    for (final file in files)
      if ('${file['name']}'.toLowerCase().contains(
            (query['search'] ?? '').toLowerCase(),
          ) &&
          (query['in'] == null || query['in'] == file['threadId']) &&
          (query['kind'] == null ||
              '${file['mimeType']}'.startsWith('${query['kind']}/')))
        file,
  ];

  List<Map<String, Object?>> files = [
    {
      'id': 'f-photo',
      'name': 'harbour at night.png',
      'mimeType': 'image/png',
      'byteSize': 2400000,
      'width': 1200,
      'height': 800,
      'createdAt': at(9, 12),
      'threadId': 't-butler',
      'messageId': 'm2',
    },
    {
      'id': 'f-release',
      'name': 'release checklist for the next version, final.pdf',
      'mimeType': 'application/pdf',
      'byteSize': 1900000,
      'createdAt': at(8, 40),
      'threadId': 't-mobile',
      'messageId': 'g1',
    },
    {
      'id': 'f-plan',
      'name': 'plan.zip',
      'mimeType': 'application/zip',
      'byteSize': 800000,
      'createdAt': at(8, 5),
      'threadId': 't-butler',
      'messageId': 'm-old',
    },
  ];
  List<Map<String, Object?>> later = [];
  List<Map<String, Object?>> hosted = [
    {
      'id': 'upload-1',
      'name': 'measurements.csv',
      'mimeType': 'text/csv',
      'byteSize': 52000,
      'createdAt': at(7, 30),
      'sessionId': 's-parser',
      'sessionName': 'Fix the parser',
    },
  ];
}
