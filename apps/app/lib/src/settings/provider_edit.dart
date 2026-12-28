// What the app sends to the Gateway about a provider it saved.
import 'dart:math' as math;

/// How a dialog that saves a provider closed, when it was not simply cancelled.
enum ProviderDialogOutcome {
  saved,

  /// The request was sent and no answer came back.
  unknown,
}

/// The most models the Gateway takes for one provider.
const maxProviderModels = 200;

/// The model fields of the providers list that an edit accepts.
const _editableModelFields = [
  'id',
  'name',
  'contextWindow',
  'maxTokens',
  'reasoning',
  'input',
  'cost',
];

/// [m], a model as discovery or the providers list gives it, with the fields an
/// edit accepts.
Map<String, Object?> editableModel(Map m) => {
  for (final field in _editableModelFields) field: ?m[field],
};

/// What the Gateway gives a model that states no limits.
const _defaultContextWindow = 200000;
const _defaultMaxTokens = 32000;

/// The largest output limit a provider accepts.
const _largestMaxTokens = 10000000;

/// A discovered model as a provider first saves it. A session sets the output
/// limit aside from the context window, and some models list one as large as
/// the window, which would leave no room for the request.
Map<String, Object?> newModel(Map m) {
  final model = editableModel(m);
  final window =
      (model['contextWindow'] as num?)?.toInt() ?? _defaultContextWindow;
  final output = (model['maxTokens'] as num?)?.toInt() ?? _defaultMaxTokens;
  if (output > window ~/ 2 || output > _largestMaxTokens) {
    model['maxTokens'] = math.max(1, math.min(_defaultMaxTokens, window ~/ 4));
  }
  return model;
}

/// The connection of [p], a row of the providers list.
Map<String, Object?> listedConnection(Map p) => {
  'api': p['api'],
  'baseUrl': p['baseUrl'],
  'preset': ?p['preset'],
  // The list says false for a provider saved without it.
  if (p['opencodeGo'] == true) 'opencodeGo': true,
  if (p['noEndEvent'] == true) 'noEndEvent': true,
};

/// The edit of [p], a row of the providers list, with [models] in place of its
/// own, or [apiKey] in place of the saved key. An edit states the whole
/// provider, so the rest goes back as listed; the list's other fields, which
/// the Gateway derives, are refused. Without a key the saved one stays.
Map<String, Object?> providerEdit(
  Map p, {
  List<Map<String, Object?>>? models,
  String? apiKey,
}) => {
  ...listedConnection(p),
  'models':
      models ??
      [for (final m in (p['models'] as List).cast<Map>()) editableModel(m)],
  'apiKey': ?apiKey,
};

/// The provider [id] in [snapshot], if this app may still change it: null when
/// it is gone, is a signed-in account or has moved to `models.json`.
Map? editableProvider(Map<String, Object?> snapshot, String id) {
  for (final p in (snapshot['providers'] as List? ?? const []).cast<Map>()) {
    if ('${p['id']}' != id) continue;
    return p['readOnly'] == true || p['source'] == 'oauth' ? null : p;
  }
  return null;
}
