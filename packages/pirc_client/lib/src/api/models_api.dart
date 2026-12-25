import 'package:meta/meta.dart';

import '../api_client.dart';
import '../json.dart';
import 'antigravity_api.dart';
import 'claude_code_api.dart';

/// A model the Gateway serves (`GET /api/models`).
@immutable
class ModelInfo {
  const ModelInfo({
    required this.provider,
    required this.id,
    required this.name,
    this.reasoning = false,
    this.contextWindow,
    this.thinkingLevels = const [],
  });

  factory ModelInfo.fromJson(Object? json) => ModelInfo(
    provider: str(field(json, 'provider')) ?? '',
    id: text(field(json, 'id')) ?? '',
    name: str(field(json, 'name')) ?? text(field(json, 'id')) ?? '',
    reasoning: field(json, 'reasoning') == true,
    contextWindow: number(field(json, 'contextWindow')),
    thinkingLevels: [
      for (final level in array(field(json, 'thinkingLevels')) ?? const [])
        ?str(level),
    ],
  );

  final String provider;
  final String id;
  final String name;

  /// Whether the model has thinking levels; without it the row is disabled.
  final bool reasoning;
  final int? contextWindow;

  /// The levels it accepts, from `minimal`, `low`, `medium`, `high`,
  /// `xhigh` and `max`; empty without thinking.
  ///
  /// Provisional: the Gateway adds it in M7 step 0.
  final List<String> thinkingLevels;
}

/// The Gateway's default model.
@immutable
class DefaultModel {
  const DefaultModel({required this.provider, required this.id, this.thinking});

  factory DefaultModel.fromJson(Object? json) => DefaultModel(
    provider: str(field(json, 'provider')) ?? '',
    id: text(field(json, 'id')) ?? '',
    thinking: str(field(json, 'thinking')),
  );

  final String provider;
  final String id;
  final String? thinking;
}

/// The models and the default one.
@immutable
class ModelCatalog {
  const ModelCatalog({this.models = const [], this.defaultModel});

  factory ModelCatalog.fromJson(Object? json) => ModelCatalog(
    models: [
      for (final model in array(field(json, 'models')) ?? const [])
        ModelInfo.fromJson(model),
    ],
    defaultModel: field(json, 'defaultModel') is Map
        ? DefaultModel.fromJson(field(json, 'defaultModel'))
        : null,
  );

  final List<ModelInfo> models;

  /// Null when none is set (provisional, step 0).
  final DefaultModel? defaultModel;
}

/// The provider ID of the Claude subscription sign-in pirc no longer offers.
/// Sessions, pots and settings saved before its removal can still name it.
const removedSignInProvider = 'oauth:anthropic';

/// Why a model that a session, a pot or a setting names cannot be used.
enum ModelGone {
  /// It belongs to the removed Claude subscription sign-in.
  signInRemoved,

  /// The Gateway serves its provider, and not this model.
  dropped,

  /// The Gateway serves nothing of its provider: an account that is signed out
  /// or a provider that is no longer set up. A client cannot tell them apart.
  providerOff,
}

/// Why [model] of [provider] is not among [served], the models the Gateway
/// serves. Null when it is among them, for `claude-code/default` and
/// `antigravity/default`, which no catalog lists, and when nothing can be said: [served] is null until the
/// catalog has been read. A Gateway whose models file defines
/// a provider under the removed sign-in's ID still serves it.
ModelGone? modelGone(
  String? provider,
  String? model,
  Iterable<ModelInfo>? served,
) {
  if (served == null ||
      provider == null ||
      provider.isEmpty ||
      model == null ||
      model.isEmpty ||
      isClaudeCode(provider, model) ||
      isAntigravity(provider, model)) {
    return null;
  }
  var providerServed = false;
  for (final info in served) {
    if (info.provider != provider) continue;
    if (info.id == model) return null;
    providerServed = true;
  }
  if (providerServed) return ModelGone.dropped;
  return provider == removedSignInProvider
      ? ModelGone.signInRemoved
      : ModelGone.providerOff;
}

class ModelsApi {
  const ModelsApi(this.api);
  final ApiClient api;

  Future<List<ModelInfo>> list() async => (await catalog()).models;

  /// The models with the Gateway's default model.
  Future<ModelCatalog> catalog() async =>
      ModelCatalog.fromJson(await api.get('/api/models'));
}
