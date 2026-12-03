import 'package:meta/meta.dart';

import '../api_client.dart';
import '../json.dart';
import 'pots_api.dart';

/// The model that writes the digest through which pots read web pages: one
/// for all pots (`/api/pots/settings/reader-model`), with its own revision.
@immutable
class ReaderModelSetting {
  const ReaderModelSetting({
    this.readerModel,
    this.effective,
    required this.revision,
  });

  factory ReaderModelSetting.fromJson(Object? json) => ReaderModelSetting(
    readerModel: _choice(field(json, 'readerModel')),
    effective: _choice(field(json, 'effective')),
    revision: number(field(json, 'revision')) ?? 0,
  );

  static PotModelChoice? _choice(Object? json) =>
      json is Map ? PotModelChoice.fromJson(json) : null;

  /// The model the owner chose; null uses the default.
  final PotModelChoice? readerModel;

  /// The model reads use now: the chosen one, else the default (the
  /// cheapest configured model). Null when no model is usable.
  final PotModelChoice? effective;

  final int revision;
}

class ReaderModelApi {
  const ReaderModelApi(this.api);

  static const path = '/api/pots/settings/reader-model';

  final ApiClient api;

  Future<ReaderModelSetting> get() async =>
      ReaderModelSetting.fromJson(await api.get(path));

  /// Chooses [model], or the default when it is null. A stale [revision] is
  /// answered 409 `revision_conflict`; a model that is not configured, 400
  /// `unknown_model`.
  Future<ReaderModelSetting> set(
    PotModelChoice? model, {
    required int revision,
  }) async => ReaderModelSetting.fromJson(
    await api.put(path, {'readerModel': model?.toJson(), 'revision': revision}),
  );
}
