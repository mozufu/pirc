import '../api_client.dart';
import '../json.dart';

/// `/api/memory`: the user's memory. Only the agent writes entries; the user
/// approves or rejects proposals, forgets and restores.
class MemoryApi {
  const MemoryApi(this.api);
  final ApiClient api;

  static String _id(String id) => Uri.encodeComponent(id);

  /// `{usage, user, notes, removed, proposals, sessions}`.
  Future<Map<String, Object?>> view() async =>
      object(await api.get('/api/memory')) ?? const {};

  Future<Map<String, Object?>> approve(
    String id, {
    int? targetRevision,
  }) async =>
      object(
        await api.post('/api/memory/proposals/${_id(id)}/approve', {
          'targetRevision': ?targetRevision,
        }),
      ) ??
      const {};

  Future<Map<String, Object?>> reject(String id) async =>
      object(await api.post('/api/memory/proposals/${_id(id)}/reject')) ??
      const {};

  /// Wipes the entry and keeps the same text from coming back.
  Future<Map<String, Object?>> forget(String id) async =>
      object(await api.post('/api/memory/entries/${_id(id)}/forget')) ??
      const {};

  Future<Map<String, Object?>> restore(String id, {int? revision}) async =>
      object(
        await api.post('/api/memory/entries/${_id(id)}/restore', {
          'revision': ?revision,
        }),
      ) ??
      const {};

  static String _project(String node, String key) =>
      '/api/memory/projects/${_id(node)}/${_id(key)}';

  /// The repositories holding the user's notes:
  /// `{projects: [{nodeId, ledgerKey, name, notes, online}]}`. Only where
  /// the Gateway has the `projectMemory` feature.
  Future<Map<String, Object?>> projects() async =>
      object(await api.get('/api/memory/projects')) ?? const {};

  /// `{state, notes, total, omitted, cursor, skipped}`; pass the `cursor` of
  /// one page to read the next.
  Future<Map<String, Object?>> project(
    String node,
    String key, {
    Map<Object?, Object?>? cursor,
  }) async {
    final query = cursor == null
        ? ''
        : '?fingerprint=${_id('${cursor['fingerprint']}')}'
              '&offset=${cursor['offset']}';
    return object(await api.get('${_project(node, key)}$query')) ?? const {};
  }

  Future<void> forgetProjectNote(String node, String key, String id) =>
      api.post('${_project(node, key)}/forget', {'id': id});

  Future<void> clearProject(String node, String key) =>
      api.post('${_project(node, key)}/clear');

  /// Start again a project whose Node is behind the Gateway, [from] `node` or
  /// `gateway`.
  Future<void> restoreProject(String node, String key, String from) =>
      api.post('${_project(node, key)}/restore', {'from': from});
}
