import 'dart:convert';

import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/platform/web_push.dart';
import 'package:pirc_client/pirc_client.dart';

import 'harness.dart';

/// The push routes of a Gateway with its own list of targets.
class PushGateway {
  PushGateway({List<Map<String, Object?>>? targets}) {
    this.targets.addAll(targets ?? const []);
    gateway.json['GET /api/push'] = (_) =>
        refuseList ?? {'publicKey': publicKey, 'subscriptions': this.targets};
    gateway.routes.add(_route);
    gateway.json['POST /api/push/test'] = (_) => {'delivered': 1};
  }

  final gateway = FakeGateway();
  final targets = <Map<String, Object?>>[];

  /// The endpoint behind each target's ID, which the list does not show.
  final endpoints = <String, String>{};

  String publicKey = 'BKey';

  /// What `GET /api/push` answers instead of the list.
  ApiResponse? refuseList;

  /// What a `POST` or `DELETE` of a subscription throws or answers instead.
  Object? postFails;
  Object? deleteFails;

  var _made = 0;

  ApiResponse? _route(ApiRequest request) {
    final body = request.json is Map ? request.json! as Map : const {};
    switch ((request.method, request.path)) {
      case ('POST', '/api/push/subscriptions'):
        final failure = postFails;
        if (failure is ApiResponse) return failure;
        if (failure != null) throw failure;
        final endpoint = body['endpoint'] as String;
        var id = endpoints.entries
            .where((entry) => entry.value == endpoint)
            .map((entry) => entry.key)
            .firstOrNull;
        if (id == null) {
          id = 'push-${++_made}';
          endpoints[id] = endpoint;
          targets.add(webTarget(id, name: body['name'] as String));
        }
        return reply(201, {
          'subscription': targets.firstWhere((t) => t['id'] == id),
        });
      case ('DELETE', '/api/push/subscriptions'):
        final failure = deleteFails;
        if (failure is ApiResponse) return failure;
        if (failure != null) throw failure;
        final id =
            body['id'] ??
            endpoints.entries
                .where((entry) => entry.value == body['endpoint'])
                .map((entry) => entry.key)
                .firstOrNull;
        targets.removeWhere((t) => t['id'] == id);
        endpoints.remove(id);
        return reply(204);
      case ('PATCH', final path)
          when path.startsWith('/api/push/subscriptions/'):
        final id = path.split('/').last;
        final at = targets.indexWhere((t) => t['id'] == id);
        if (at < 0) return apiError(404, 'not_found');
        targets[at] = {
          ...targets[at],
          for (final MapEntry(:key, :value) in body.entries)
            if (key != 'revision' && key != 'levels') '$key': value,
          'levels': {
            ...targets[at]['levels']! as Map,
            ...body['levels'] as Map? ?? const {},
          },
          'revision': (targets[at]['revision'] as int) + 1,
        };
        return reply(200, {'subscription': targets[at]});
    }
    return null;
  }

  /// The bodies of the requests that removed a subscription.
  List<Object?> get removals => [
    for (final request in gateway.sent('DELETE', '/api/push/subscriptions'))
      request.json,
  ];

  List<Map> get posts => [
    for (final request in gateway.sent('POST', '/api/push/subscriptions'))
      request.json! as Map,
  ];
}

Map<String, Object?> webTarget(
  String id, {
  String name = 'Firefox · Linux',
  String kind = 'web',
  String timeZone = 'UTC',
  int? lastSuccessAt,
}) => {
  'id': id,
  'kind': kind,
  'name': name,
  'host': 'push.example.test',
  'createdAt': 1,
  'lastSuccessAt': lastSuccessAt,
  'failing': false,
  'levels': {
    'needs_you': 'immediate',
    'done': 'digest',
    'progress': 'off',
    'calendar': 'immediate',
  },
  'quietHours': null,
  'timeZone': timeZone,
  'lockScreen': 'title',
  'digestAt': '18:00',
  'revision': 1,
};

/// The preferences of a browser that turned push on, as [account].
Saved subscribed({
  String account = 'ana',
  String? id = 'push-this',
  String? endpoint = 'https://push.example.test/first',
  bool shared = false,
}) => Saved(
  prefs: {
    PrefKeys.webPush: jsonEncode({
      'account': account,
      'id': ?id,
      'endpoint': ?endpoint,
    }),
    if (shared) PrefKeys.sharedComputer: true,
  },
);

/// The subscription a browser holds after [subscribed].
WebPushSubscription held({
  String endpoint = 'https://push.example.test/first',
  String serverKey = 'BKey',
}) => WebPushSubscription(
  endpoint: endpoint,
  p256dh: 'p256dh',
  auth: 'auth',
  serverKey: serverKey,
);
