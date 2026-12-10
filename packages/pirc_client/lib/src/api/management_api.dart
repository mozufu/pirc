import 'package:meta/meta.dart';

import '../api_client.dart';
import '../json.dart';

/// What a bound management grant approves: one stored object, named by its
/// kind and digest, with the summary the Gateway wrote from it. The summary
/// is untrusted display text: show it as plain text only.
@immutable
class ManagementBinding {
  const ManagementBinding({
    required this.kind,
    required this.digest,
    required this.summary,
  });

  /// Null when the binding is missing a part, so a half-known binding is never
  /// shown as an approval.
  static ManagementBinding? fromJson(Object? json) {
    final kind = str(field(json, 'kind'));
    final digest = str(field(json, 'digest'));
    final summary = str(field(json, 'summary'));
    if (kind == null || digest == null || summary == null) return null;
    return ManagementBinding(kind: kind, digest: digest, summary: summary);
  }

  /// `update_plan` or `export_selection`.
  final String kind;

  /// The SHA-256 of the object's canonical form, lower-case hex. A claim
  /// names it.
  final String digest;
  final String summary;
}

/// A native management request as the Gateway shows it
/// (`/api/native-management/requests/{id}`).
@immutable
class ManagementRequest {
  const ManagementRequest({
    required this.id,
    required this.status,
    required this.expiresAt,
    required this.serverNow,
    required this.deviceName,
    required this.capabilities,
    this.pairingIdleDays,
    this.pairingMaxDays,
    this.binding,
    this.verificationPath,
  });

  factory ManagementRequest.fromJson(Object? json) => ManagementRequest(
    id: text(field(json, 'id')) ?? '',
    status: str(field(json, 'status')) ?? 'pending',
    expiresAt: number(field(json, 'expiresAt')) ?? 0,
    serverNow: number(field(json, 'serverNow')) ?? 0,
    deviceName: str(field(json, 'deviceName')) ?? '',
    capabilities: [
      for (final c in array(field(json, 'capabilities')) ?? const [])
        if (c is String) c,
    ],
    pairingIdleDays: number(field(field(json, 'pairing'), 'idleDays')),
    pairingMaxDays: number(field(field(json, 'pairing'), 'maxDays')),
    binding: ManagementBinding.fromJson(field(json, 'binding')),
    verificationPath: str(field(json, 'verificationPath')),
  );

  final String id;

  /// pending, approved, denied, claimed, used, revoked or expired.
  final String status;
  final int expiresAt;
  final int serverNow;
  final String deviceName;

  /// `providers`, `devices:read`, `devices:revoke`, `devices:pair`, and for a
  /// bound grant `updates:apply` or `exports:create`.
  final List<String> capabilities;

  /// The object a bound grant is for; null for an ordinary grant.
  final ManagementBinding? binding;

  /// The lifetime of a device this grant could pair (`devices:pair`).
  final int? pairingIdleDays;
  final int? pairingMaxDays;

  /// Where a browser approves it (`/?nativeManagement=<id>`); only in the
  /// create reply.
  final String? verificationPath;
}

/// A claimed grant: sent as `x-pirc-management`, kept in memory only.
@immutable
class ManagementGrantToken {
  const ManagementGrantToken({
    required this.token,
    required this.expiresAt,
    required this.serverNow,
    required this.capabilities,
    this.binding,
  });

  factory ManagementGrantToken.fromJson(Object? json) => ManagementGrantToken(
    token: str(field(json, 'token')) ?? '',
    expiresAt: number(field(json, 'expiresAt')) ?? 0,
    serverNow: number(field(json, 'serverNow')) ?? 0,
    capabilities: [
      for (final c in array(field(json, 'capabilities')) ?? const [])
        if (c is String) c,
    ],
    binding: ManagementBinding.fromJson(field(json, 'binding')),
  );

  final String token;
  final int expiresAt;
  final int serverNow;
  final List<String> capabilities;

  /// The object the grant is bound to; null for an ordinary grant.
  final ManagementBinding? binding;
}

/// `/api/native-management/requests`: a paired app asks, a browser approves,
/// the app claims the grant with its verifier.
class ManagementApi {
  const ManagementApi(this.api);
  final ApiClient api;

  static const _base = '/api/native-management/requests';
  static String _path(String id, [String action = '']) =>
      '$_base/${Uri.encodeComponent(id)}${action.isEmpty ? '' : '/$action'}';

  /// [challenge] is the hex SHA-256 of the verifier; at most two
  /// capabilities.
  Future<ManagementRequest> create({
    required String challenge,
    required List<String> capabilities,
    bool replace = false,
  }) async => ManagementRequest.fromJson(
    await api.post(_base, {
      'challenge': challenge,
      'capabilities': capabilities,
      if (replace) 'replace': true,
    }),
  );

  Future<ManagementRequest> view(String id) async =>
      ManagementRequest.fromJson(await api.get(_path(id)));

  /// A bound request is claimed with the digest it showed
  /// ([ManagementRequest.binding]); an ordinary one without.
  Future<ManagementGrantToken> claim(
    String id,
    String verifier, {
    String? digest,
  }) async => ManagementGrantToken.fromJson(
    await api.post(_path(id, 'claim'), {
      'verifier': verifier,
      if (digest != null) 'digest': digest,
    }),
  );

  Future<ManagementRequest> cancel(String id) async =>
      ManagementRequest.fromJson(await api.delete(_path(id)));

  /// Browser only (the approval screen).
  Future<ManagementRequest> approve(String id) async =>
      ManagementRequest.fromJson(await api.post(_path(id, 'approve')));

  /// Browser only (the approval screen).
  Future<ManagementRequest> deny(String id) async =>
      ManagementRequest.fromJson(await api.post(_path(id, 'deny')));
}

/// A paired device (`GET /api/devices`).
@immutable
class DeviceSummary {
  const DeviceSummary({
    required this.id,
    required this.name,
    this.createdAt = 0,
    this.lastUsedAt = 0,
    this.expiresAt = 0,
    this.idleExpiresAt = 0,
    this.maxAgeMs = 0,
  });

  factory DeviceSummary.fromJson(Object? json) => DeviceSummary(
    id: text(field(json, 'id')) ?? '',
    name: str(field(json, 'name')) ?? '',
    createdAt: number(field(json, 'createdAt')) ?? 0,
    lastUsedAt: number(field(json, 'lastUsedAt')) ?? 0,
    expiresAt: number(field(json, 'expiresAt')) ?? 0,
    idleExpiresAt: number(field(json, 'idleExpiresAt')) ?? 0,
    maxAgeMs: number(field(json, 'maxAgeMs')) ?? 0,
  );

  final String id;
  final String name;
  final int createdAt;
  final int lastUsedAt;

  /// In `GET /api/devices`, when the token dies if it is not used again (the
  /// earlier of the two windows). In `GET /api/device` and the pairing and
  /// rotation replies, the end of the maximum window.
  final int expiresAt;

  /// The end of the idle window; 0 when the Gateway did not send it.
  final int idleExpiresAt;

  /// The length of the maximum window (`GET /api/device` and the pairing and
  /// rotation replies); 0 when the Gateway did not send it.
  final int maxAgeMs;

  /// When the token dies without another use: the earlier of the idle and
  /// the maximum window.
  int get effectiveExpiresAt => idleExpiresAt > 0 && idleExpiresAt < expiresAt
      ? idleExpiresAt
      : expiresAt;
}

/// A revoked device that a node has not yet ended the terminals of and
/// released the control of (`pendingRevocations` in `GET /api/devices`): the
/// node is offline or slow; the Gateway asks again.
@immutable
class PendingRevocation {
  const PendingRevocation({
    required this.deviceId,
    required this.nodeId,
    required this.since,
    this.label,
  });

  factory PendingRevocation.fromJson(Object? json) => PendingRevocation(
    deviceId: text(field(json, 'deviceId')) ?? '',
    label: str(field(json, 'label')),
    nodeId: text(field(json, 'nodeId')) ?? '',
    since: number(field(json, 'since')) ?? 0,
  );

  final String deviceId;

  /// The name the device had; absent when the Gateway no longer knows it.
  final String? label;
  final String nodeId;

  /// When the device was revoked (epoch milliseconds).
  final int since;
}

/// What `GET /api/devices` answers: the paired devices and the revocations
/// still waiting for a node.
@immutable
class DevicesOverview {
  const DevicesOverview({
    required this.devices,
    this.pendingRevocations = const [],
  });

  factory DevicesOverview.fromJson(Object? json) => DevicesOverview(
    devices: [
      for (final d in array(field(json, 'devices')) ?? const [])
        DeviceSummary.fromJson(d),
    ],
    // A Gateway that predates the field has none pending.
    pendingRevocations: [
      for (final p in array(field(json, 'pendingRevocations')) ?? const [])
        PendingRevocation.fromJson(p),
    ],
  );

  final List<DeviceSummary> devices;
  final List<PendingRevocation> pendingRevocations;
}

/// `/api/devices`; a paired app needs the management grant for each call.
class DevicesApi {
  const DevicesApi(this.api);
  final ApiClient api;

  Future<DevicesOverview> overview() async =>
      DevicesOverview.fromJson(await api.get('/api/devices'));

  Future<List<DeviceSummary>> list() async => (await overview()).devices;

  /// Pairs a new device; the token is shown once.
  Future<(DeviceSummary, String)> pair(String name) async {
    final reply = await api.post('/api/devices', {'name': name});
    return (
      DeviceSummary.fromJson(field(reply, 'device')),
      str(field(reply, 'token')) ?? '',
    );
  }

  Future<void> revoke(String id) =>
      api.delete('/api/devices/${Uri.encodeComponent(id)}');
}
