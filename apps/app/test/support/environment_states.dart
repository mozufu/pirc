import 'package:pirc_client/pirc_client.dart';

import 'harness.dart';
import 'session_fixture.dart';

const allSwitchActions = [
  'Continue anyway',
  'Renew permission',
  'Cancel the switch',
];

const _base = '/api/sessions/s2';

Map<String, Object?> _item(
  String kind,
  String reason, {
  bool acknowledgeable = true,
}) => {'kind': kind, 'reason': reason, 'acknowledgeable': acknowledgeable};

/// Every state of the switch banner, as the Gateway describes it, with the
/// sentence (English and Chinese) and the actions it shows.
enum SwitchScene {
  stopping(
    'Stopping work on the current host',
    '正在停止目前主機上的工作',
    actions: {'Cancel the switch'},
  ),
  acknowledge(
    'Continuing confirms all 3 items:',
    '繼續代表你確認以下全部 3 個項目：',
    actions: {'Continue anyway', 'Cancel the switch'},
  ),
  blocked(
    'Something from the old environment is still running. The switch cannot '
        'continue until it stops.',
    '舊環境仍有工作在執行。要等它停止，切換才能繼續。',
    actions: {'Cancel the switch'},
  ),
  authority(
    'The permission to switch expired. Renew it to continue.',
    null,
    actions: {'Renew permission', 'Cancel the switch'},
  ),
  uncertain(
    'Not sure the last step arrived. Waiting for the host.',
    null,
    actions: {'Cancel the switch'},
  ),
  review(
    'The switch did not start because what you reviewed has changed. Cancel '
        'it, then preview again.',
    '你確認過的內容已經改變，所以切換沒有開始。請取消後重新預覽。',
    actions: {'Cancel the switch'},
  ),
  offline(
    'The current host is offline. Nothing starts on the new host before it '
    'confirms.',
    null,
    actions: {'Cancel the switch'},
  ),
  cancelling('Cancelling, waiting for laptop.', '正在取消，等待 laptop。'),
  switched('Old access could not be proven removed.', '無法證明舊的存取權已移除。'),
  cancelled('The switch was cancelled; the work stays where it was.', null);

  const SwitchScene(this.english, this.chinese, {this.actions = const {}});
  final String english;
  final String? chinese;
  final Set<String> actions;

  String get state => switch (this) {
    stopping || review || offline => 'accepted',
    uncertain => 'outcome_unknown',
    switched => 'installed',
    cancelled => 'released',
    _ => 'node_fenced',
  };

  Map<String, Object?> get status {
    final revocation = switch (this) {
      acknowledge || switched => {
        'status': 'unproven',
        'digest': 'd1',
        'itemsTotal': 3,
        'items': [
          _item('browser', 'observer_lost'),
          _item('host_command', 'observer_lost'),
          _item('host_terminal', 'host_effects_may_survive'),
        ],
      },
      blocked => {
        'status': 'blocked',
        'items': [_item('terminal', 'unresolved', acknowledgeable: false)],
      },
      _ => null,
    };
    return {
      'transition': {'operationId': 'op1', 'sessionId': 's2', 'state': state},
      'progress': switch (this) {
        stopping => {'state': 'stopping'},
        review => {'stage': 'review_required'},
        _ => {'revocation': ?revocation},
      },
      if (this == authority) 'authority': {'reauthorizationRequired': true},
      if (this == cancelling) 'cancellation': {'requestedAt': 1},
      if (this == cancelling || this == offline)
        'reconciliationState': 'node_unavailable',
    };
  }
}

/// s2 with a switch in [scene]. [lease] is who holds control (this device
/// takes a free lease).
({FakeGateway gateway, Map<String, Object?> Function() environment})
switchGateway(SwitchScene scene, {Map<String, Object?>? capabilities}) {
  final session = FixtureSession('joined-mid-stream.json');
  final gateway = session.install(
    capabilities == null ? null : FakeGateway(capabilities: capabilities),
  );
  session.gateway = gateway;
  Map<String, Object?> environment() => {
    'binding': {
      'version': 1,
      'membership': {'revision': 3, 'legacyWorkspaceId': 'laptop:pirc'},
      'execution': {
        'generation': 7,
        'workspaceId': 'laptop:pirc',
        'nodeId': 'laptop',
        'modeId': 'default',
      },
    },
    'activeTransition': {'operationId': 'op1', 'state': scene.state},
  };
  gateway.json['GET $_base/environment'] = (_) => environment();
  gateway.routes.add(
    (ApiRequest r) => r.path.startsWith('$_base/environment-transitions/')
        ? reply(200, scene.status)
        : null,
  );
  return (gateway: gateway, environment: environment);
}
