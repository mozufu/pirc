import 'package:meta/meta.dart';

import '../api_client.dart';
import '../json.dart';
import 'management_api.dart';

/// What the owner chooses when consenting (plans/updates.md step 6 item 2).
enum UpdateChoice {
  now('now'),
  whenIdle('when_idle');

  const UpdateChoice(this.wire);
  final String wire;

  static UpdateChoice? fromWire(String? wire) => switch (wire) {
    'now' => now,
    'when_idle' => whenIdle,
    _ => null,
  };
}

/// What happens when draining takes longer than its limit.
@immutable
sealed class UpdateOverrun {
  const UpdateOverrun();

  /// Wait up to [extraMinutes] more (1 to [maxExtraMinutes]).
  const factory UpdateOverrun.wait(int extraMinutes) = UpdateOverrunWait;

  /// Stop each run at its next tool boundary.
  const factory UpdateOverrun.toolBoundary() = UpdateOverrunToolBoundary;

  /// Cancel the update; nothing changes.
  const factory UpdateOverrun.cancel() = UpdateOverrunCancel;

  static const maxExtraMinutes = 120;

  static UpdateOverrun? fromJson(Object? json) =>
      switch (str(field(json, 'kind'))) {
        'wait' => switch (number(field(json, 'extraMinutes'))) {
          final minutes? => UpdateOverrun.wait(minutes),
          null => null,
        },
        'tool_boundary' => const UpdateOverrun.toolBoundary(),
        'cancel' => const UpdateOverrun.cancel(),
        _ => null,
      };

  Map<String, Object?> toJson();
}

class UpdateOverrunWait extends UpdateOverrun {
  const UpdateOverrunWait(this.extraMinutes);
  final int extraMinutes;

  @override
  Map<String, Object?> toJson() => {
    'kind': 'wait',
    'extraMinutes': extraMinutes,
  };

  @override
  bool operator ==(Object other) =>
      other is UpdateOverrunWait && other.extraMinutes == extraMinutes;

  @override
  int get hashCode => extraMinutes.hashCode;
}

class UpdateOverrunToolBoundary extends UpdateOverrun {
  const UpdateOverrunToolBoundary();

  @override
  Map<String, Object?> toJson() => {'kind': 'tool_boundary'};

  @override
  bool operator ==(Object other) => other is UpdateOverrunToolBoundary;

  @override
  int get hashCode => 1;
}

class UpdateOverrunCancel extends UpdateOverrun {
  const UpdateOverrunCancel();

  @override
  Map<String, Object?> toJson() => {'kind': 'cancel'};

  @override
  bool operator ==(Object other) => other is UpdateOverrunCancel;

  @override
  int get hashCode => 2;
}

/// One component a plan replaces.
@immutable
class UpdatePlanChange {
  const UpdatePlanChange({
    required this.component,
    required this.from,
    required this.to,
  });

  final String component;
  final String from;
  final String to;
}

/// The fixed fields the owner approves (`pirc_update_plan::Plan`). The
/// digest is the Gateway's; the app never computes it.
@immutable
class UpdatePlan {
  const UpdatePlan({
    required this.id,
    required this.action,
    required this.consent,
    required this.fromVersion,
    required this.toVersion,
    this.installKind = '',
    this.serviceRoles = const [],
    this.releaseTag,
    this.publishedAt,
    this.changes = const [],
  });

  factory UpdatePlan.fromJson(Object? json) => UpdatePlan(
    id: str(field(json, 'id')) ?? '',
    action: str(field(json, 'action')) ?? '',
    consent: str(field(json, 'consent')) ?? '',
    fromVersion: str(field(json, 'fromVersion')) ?? '',
    toVersion: str(field(json, 'toVersion')) ?? '',
    installKind: str(field(field(json, 'install'), 'kind')) ?? '',
    serviceRoles: [
      for (final s
          in array(field(field(json, 'install'), 'services')) ?? const [])
        ?str(field(s, 'role')),
    ],
    releaseTag: str(field(field(json, 'release'), 'tag')),
    publishedAt: _time(field(field(json, 'release'), 'publishedAt')),
    changes: [
      for (final c in array(field(json, 'changes')) ?? const [])
        UpdatePlanChange(
          component: str(field(c, 'component')) ?? '',
          from: str(field(c, 'from')) ?? '',
          to: str(field(c, 'to')) ?? '',
        ),
    ],
  );

  final String id;

  /// `update` or `rollback`.
  final String action;

  /// `bound_grant` (through the Gateway) or `owner_cli` (run by hand).
  final String consent;
  final String fromVersion;
  final String toVersion;

  /// `compose` or `native`.
  final String installKind;

  /// A native plan's services on the Gateway's host, by role (`gateway`,
  /// `chat`, `node`); empty for Compose.
  final List<String> serviceRoles;

  /// The chat node on the Gateway's host is updated with it.
  bool get updatesChatNode =>
      installKind == 'compose' || serviceRoles.contains('chat');
  final String? releaseTag;
  final DateTime? publishedAt;
  final List<UpdatePlanChange> changes;

  bool get boundGrant => consent == 'bound_grant';
}

/// The consent the updater recorded.
@immutable
class UpdateConsentRecord {
  const UpdateConsentRecord({
    required this.choice,
    required this.overrun,
    this.deadline,
    this.at,
  });

  static UpdateConsentRecord? fromJson(Object? json) {
    final choice = UpdateChoice.fromWire(str(field(json, 'choice')));
    final overrun = UpdateOverrun.fromJson(field(json, 'overrun'));
    if (choice == null || overrun == null) return null;
    return UpdateConsentRecord(
      choice: choice,
      overrun: overrun,
      deadline: _time(field(json, 'deadline')),
      at: _time(field(json, 'at')),
    );
  }

  final UpdateChoice choice;
  final UpdateOverrun overrun;

  /// When the plan expires unless draining has started.
  final DateTime? deadline;
  final DateTime? at;
}

/// A plan as the Gateway shows it, with its state.
@immutable
class UpdatePlanView {
  const UpdatePlanView({
    required this.plan,
    required this.digest,
    required this.state,
    required this.summary,
    this.updatedAt,
    this.note = '',
    this.waitingUntil,
    this.expiresAt,
    this.consent,
    this.drainSince,
    this.drainLimit,
    this.drainUntil,
  });

  factory UpdatePlanView.fromJson(Object? json) => UpdatePlanView(
    plan: UpdatePlan.fromJson(field(json, 'plan')),
    digest: str(field(json, 'digest')) ?? '',
    state: str(field(json, 'state')) ?? '',
    summary: str(field(json, 'summary')) ?? '',
    updatedAt: _time(field(json, 'updatedAt')),
    note: str(field(json, 'note')) ?? '',
    waitingUntil: _time(field(json, 'waitingUntil')),
    expiresAt: _time(field(json, 'expiresAt')),
    consent: UpdateConsentRecord.fromJson(field(json, 'consent')),
    drainSince: _time(field(field(json, 'drain'), 'since')),
    drainLimit: _time(field(field(json, 'drain'), 'limit')),
    drainUntil: _time(field(field(json, 'drain'), 'until')),
  );

  final UpdatePlan plan;
  final String digest;

  /// One of step 6's states (`preparing`, `ready`, `consented`,
  /// `waiting_idle`, `draining`, …, `done`, `aborted`, `expired`,
  /// `rolling_back`, `rolled_back`, `recovery_required`).
  final String state;

  /// The text the approval screen shows, written by the Gateway.
  final String summary;
  final DateTime? updatedAt;

  /// Why the plan ended, or what it waits for.
  final String note;

  /// The end of the release's waiting period (P54): before it only
  /// **Update now** is possible.
  final DateTime? waitingUntil;

  /// When the plan expires in its current state.
  final DateTime? expiresAt;
  final UpdateConsentRecord? consent;
  final DateTime? drainSince;
  final DateTime? drainLimit;
  final DateTime? drainUntil;

  static const _ended = {'done', 'aborted', 'expired', 'rolled_back'};

  /// The plan ended; another can be prepared.
  bool get ended => _ended.contains(state);

  /// The owner can still cancel it (before the services are switched).
  bool get cancellable =>
      plan.boundGrant &&
      const {
        'preparing',
        'ready',
        'consented',
        'waiting_idle',
        'draining',
        'backing_up',
      }.contains(state);

  /// It expired before it started: the owner can approve the same plan
  /// again without preparing it (P37), within a day.
  bool get renewable => plan.boundGrant && state == 'expired';

  /// The hours the release waits (P28): from its publication to
  /// [waitingUntil], as the updater counted them; null when the plan lacks
  /// either time.
  int? get waitHours {
    final published = plan.publishedAt;
    final until = waitingUntil;
    if (published == null || until == null) return null;
    return (until.difference(published).inMinutes / 60).round();
  }

  /// Inside the release's waiting period at [now].
  bool inWaitingPeriod(DateTime now) =>
      waitingUntil == null || now.isBefore(waitingUntil!);
}

/// One node host of a plan.
@immutable
class UpdateHost {
  const UpdateHost({
    required this.node,
    required this.state,
    this.held = false,
    this.error,
  });

  factory UpdateHost.fromJson(Object? json) => UpdateHost(
    node: str(field(json, 'node')) ?? '',
    state: str(field(json, 'state')) ?? '',
    held: field(json, 'held') == true,
    error: str(field(json, 'error')),
  );

  final String node;

  /// `updating`, `updated`, `waiting`, `away`, `restoring`, `failed` or
  /// `rolled_back`.
  final String state;

  /// It takes no work until it confirms the rollback.
  final bool held;
  final String? error;
}

/// `GET /api/updates/plan`.
@immutable
class UpdatePlanStatus {
  const UpdatePlanStatus({
    required this.available,
    this.reason,
    this.draining = false,
    this.updaterVersion,
    this.active,
    this.last,
    this.hosts = const [],
    this.waitingFor = const [],
    this.notBackedUp = const [],
  });

  factory UpdatePlanStatus.fromJson(Object? json) => UpdatePlanStatus(
    available: field(json, 'available') == true,
    reason: str(field(json, 'reason')),
    draining: field(json, 'draining') == true,
    updaterVersion: str(field(json, 'updaterVersion')),
    active: switch (field(json, 'active')) {
      final Map<Object?, Object?> plan => UpdatePlanView.fromJson(plan),
      _ => null,
    },
    last: switch (field(json, 'last')) {
      final Map<Object?, Object?> plan => UpdatePlanView.fromJson(plan),
      _ => null,
    },
    hosts: switch (field(json, 'hosts')) {
      final List<Object?> hosts => [
        for (final host in hosts) UpdateHost.fromJson(host),
      ],
      _ => const [],
    },
    waitingFor: _names(field(json, 'waitingFor')),
    notBackedUp: _names(field(json, 'notBackedUp')),
  );

  static List<String> _names(Object? json) => switch (json) {
    final List<Object?> names => [...names.whereType<String>()],
    _ => const [],
  };

  /// The node hosts of the plan and how far each got.
  final List<UpdateHost> hosts;

  /// The hosts an approved plan waits for before it starts.
  final List<String> waitingFor;

  /// The services on the Gateway host that no backup holds.
  final List<String> notBackedUp;

  /// An updater answers.
  final bool available;

  /// Why not: `no_updater` or `unreachable`.
  final String? reason;

  /// The Gateway's drain fence is up: it starts no run.
  final bool draining;
  final String? updaterVersion;
  final UpdatePlanView? active;
  final UpdatePlanView? last;
}

/// `/api/updates/plan` (plans/updates.md step 6a): the coordinator prepares
/// the plan, a browser approves a grant bound to its digest (6b), and the
/// app passes the owner's choice with the claimed grant.
class UpdatePlanApi {
  const UpdatePlanApi(this.api);
  final ApiClient api;

  static const _base = '/api/updates/plan';

  Future<UpdatePlanStatus> read() async =>
      UpdatePlanStatus.fromJson(await api.get(_base));

  /// Asks the updater to prepare [version]; the plan comes back
  /// `preparing`.
  Future<UpdatePlanView> prepare(String version) async =>
      UpdatePlanView.fromJson(
        field(await api.post(_base, {'version': version}), 'plan'),
      );

  /// Opens the management request bound to the ready plan; a browser
  /// approves it, and the app claims it with the plan's digest.
  Future<ManagementRequest> approval({
    required String planId,
    required String digest,
    required String challenge,
    bool replace = false,
  }) async => ManagementRequest.fromJson(
    await api.post('$_base/approval', {
      'planId': planId,
      'digest': digest,
      'challenge': challenge,
      if (replace) 'replace': true,
    }),
  );

  /// Spends the claimed [grant] on the ready plan and passes the choice.
  /// [deadline] is only for [UpdateChoice.whenIdle].
  Future<UpdatePlanView> consent({
    required String planId,
    required String digest,
    required String grant,
    required UpdateChoice choice,
    required UpdateOverrun overrun,
    DateTime? deadline,
  }) async {
    if (choice == UpdateChoice.now && deadline != null) {
      throw ArgumentError.value(deadline, 'deadline', 'only for when idle');
    }
    return UpdatePlanView.fromJson(
      field(
        await api.post('$_base/consent', {
          'planId': planId,
          'digest': digest,
          'grant': grant,
          'choice': choice.wire,
          if (deadline != null) 'deadline': formatPlanTime(deadline),
          'overrun': overrun.toJson(),
        }),
        'plan',
      ),
    );
  }

  /// The owner's consent from the browser itself, for an owner with no
  /// paired device (P37): no grant; the request repeats the plan's
  /// [confirmVersion], which the Web app asks the owner to confirm.
  Future<UpdatePlanView> browserConsent({
    required String planId,
    required String digest,
    required String confirmVersion,
    required UpdateChoice choice,
    required UpdateOverrun overrun,
    DateTime? deadline,
  }) async {
    if (choice == UpdateChoice.now && deadline != null) {
      throw ArgumentError.value(deadline, 'deadline', 'only for when idle');
    }
    return UpdatePlanView.fromJson(
      field(
        await api.post('$_base/browser-consent', {
          'planId': planId,
          'digest': digest,
          'confirmVersion': confirmVersion,
          'choice': choice.wire,
          if (deadline != null) 'deadline': formatPlanTime(deadline),
          'overrun': overrun.toJson(),
        }),
        'plan',
      ),
    );
  }

  /// Makes the last plan, which expired before it started, `ready` again
  /// for a new approval (P37); nothing is downloaded.
  Future<UpdatePlanView> renew({
    required String planId,
    required String digest,
  }) async => UpdatePlanView.fromJson(
    field(
      await api.post('$_base/renew', {'planId': planId, 'digest': digest}),
      'plan',
    ),
  );

  /// **Not now**, or a cancel before backing up.
  Future<UpdatePlanView> cancel(String planId) async => UpdatePlanView.fromJson(
    field(await api.post('$_base/cancel', {'planId': planId}), 'plan'),
  );
}

/// A time as the updater writes it: UTC, whole seconds, `Z`.
String formatPlanTime(DateTime time) {
  final utc = time.toUtc();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${utc.year.toString().padLeft(4, '0')}-${two(utc.month)}-'
      '${two(utc.day)}T${two(utc.hour)}:${two(utc.minute)}:'
      '${two(utc.second)}Z';
}

DateTime? _time(Object? value) => switch (str(value)) {
  final text? => DateTime.tryParse(text)?.toUtc(),
  null => null,
};
