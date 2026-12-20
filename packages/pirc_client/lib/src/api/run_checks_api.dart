import '../api_client.dart';
import '../json.dart';
import '../models/run_checks.dart';

/// Verification checks (P79): an account's declared checks for a project, the rounds of a
/// run, and checking again. Needs `features.runChecks` of
/// `GET /api/capabilities` ([Capabilities.supportsRunChecks]); a Gateway
/// without it answers these routes 404.
class RunChecksApi {
  const RunChecksApi(this.api);
  final ApiClient api;

  static String _id(String id) => Uri.encodeComponent(id);

  /// The checks the account declares for a project (none, with revision 0, until it
  /// declares some).
  Future<ChecksSettings> settings(String workspaceId) async =>
      ChecksSettings.fromJson(
        await api.get('/api/workspaces/${_id(workspaceId)}/checks'),
      );

  /// Replace the account's declared checks for a project. [revision] is the one read with
  /// them: a newer one on the Gateway refuses the save (409 `stale_checks`).
  /// [timeoutSeconds] is each check's limit; omitted, the default. An empty
  /// list clears the declaration. Refused with 400 when a bound is not met
  /// ([CheckLimits]).
  Future<ChecksSettings> updateSettings(
    String workspaceId, {
    required List<CheckSpec> checks,
    int? timeoutSeconds,
    int? revision,
  }) async => ChecksSettings.fromJson(
    await api.put('/api/workspaces/${_id(workspaceId)}/checks', {
      'checks': [for (final check in checks) check.toJson()],
      'timeoutSeconds': ?timeoutSeconds,
      'revision': ?revision,
    }),
  );

  /// The rounds of [runId] (the run of the session's newest round when
  /// omitted), newest first, with each check's output tail.
  Future<CheckRounds> rounds(String sessionId, {String? runId}) async =>
      CheckRounds.fromJson(
        await api.get(
          '/api/sessions/${_id(sessionId)}/checks',
          query: {'runId': ?runId},
        ),
      );

  /// Check again for the session's latest run, which must have succeeded:
  /// no new agent run. [runId] is the run the screen shows; another latest
  /// run is refused (409). The round it starts is [CheckOutcome.checking];
  /// one that ended at once (the node is offline) carries its reason. Refused
  /// with 409 `no_checks_configured`, `run_not_succeeded`, `checks_unavailable`
  /// (the host has no checks) and `checks_running`.
  Future<CheckRound> checkAgain(String sessionId, {String? runId}) async =>
      CheckRound.fromJson(
        field(
          await api.post('/api/sessions/${_id(sessionId)}/checks', {
            'runId': ?runId,
          }),
          'round',
        ),
      );
}
