import 'dart:math' as math;

import 'package:meta/meta.dart';

import '../api_client.dart';
import '../json.dart';

/// The language the user chose for what pots and agents write to them.
enum ReplyLanguage {
  /// The one the app is shown in ([ReplyPreference.appLanguage]).
  app('app'),
  traditionalChinese('zh-Hant'),
  english('en');

  const ReplyLanguage(this.wire);

  /// The name the Gateway uses.
  final String wire;

  /// The language named [wire], or null for one this app does not know.
  static ReplyLanguage? fromWire(String? wire) {
    for (final language in values) {
      if (language.wire == wire) return language;
    }
    return null;
  }
}

/// What the Gateway keeps about the language of replies, for one user.
@immutable
class ReplyPreference {
  const ReplyPreference({this.language, this.appLanguage});

  /// Null when it is one this app does not know.
  final ReplyLanguage? language;

  /// The language of the user's app as the Gateway was last told: never
  /// [ReplyLanguage.app], and null until an app said one this app knows.
  final ReplyLanguage? appLanguage;

  @override
  bool operator ==(Object other) =>
      other is ReplyPreference &&
      other.language == language &&
      other.appLanguage == appLanguage;

  @override
  int get hashCode => Object.hash(language, appLanguage);
}

/// How full a model's context window gets before a conversation is compacted:
/// a share of the window the owner chose, or automatic.
@immutable
class CompactionPoint {
  const CompactionPoint(int this.percent);
  const CompactionPoint.automatic() : percent = null;

  /// The chosen share in percent, the same for every model; null when
  /// automatic.
  final int? percent;

  /// Automatic is this share of the window, and at most [automaticTokens].
  static const automaticPercent = 80;
  static const automaticTokens = 400000;

  /// The share this is of a window of [contextWindow] tokens, in percent.
  int percentOf(int contextWindow) =>
      percent ??
      (contextWindow <= 0
          ? automaticPercent
          : math.min(
              automaticPercent,
              (automaticTokens * 100 / contextWindow).round(),
            ));

  /// About how many tokens a conversation has when a model with a window of
  /// [contextWindow] tokens compacts it. The node decides, by the same rule
  /// (`compaction_point` in `crates/pirc-agent`); room for the reply always
  /// stays, and a node can be set to keep more of it.
  int tokensOf(int contextWindow) {
    final chosen = percent;
    final share = chosen == null
        ? math.min(contextWindow * automaticPercent ~/ 100, automaticTokens)
        : contextWindow * chosen ~/ 100;
    final room = math.max(
      math.min(16384, contextWindow ~/ 4),
      math.min(4096, contextWindow ~/ 16) + 1,
    );
    return math.max(0, math.min(share, contextWindow - room));
  }

  @override
  bool operator ==(Object other) =>
      other is CompactionPoint && other.percent == percent;

  @override
  int get hashCode => percent.hashCode;
}

/// `/api/agent-preferences`: what the owner asks of agents on every node and
/// device. Only a Gateway with `features.agentPreferences` has it.
class AgentPreferencesApi {
  const AgentPreferencesApi(this.api);
  final ApiClient api;

  static const _path = '/api/agent-preferences';

  /// The lowest and highest share of a model's context window the owner can
  /// choose to compact at, in percent, and the step between two choices.
  static const compactionPercentMin = 25;
  static const compactionPercentMax = 95;
  static const compactionPercentStep = 5;

  /// The language of replies. Only a Gateway with `features.agentPreferences`
  /// version 3 keeps it.
  Future<ReplyPreference> replyLanguage() async {
    final json = await api.get(_path);
    return ReplyPreference(
      language: ReplyLanguage.fromWire(str(field(json, 'replyLanguage'))),
      appLanguage: ReplyLanguage.fromWire(str(field(json, 'appLanguage'))),
    );
  }

  /// Keeps what is given of the choice and of the language the app is shown
  /// in. Pots use it from their next round, other agents when they start.
  Future<void> setReplyLanguage({
    ReplyLanguage? language,
    ReplyLanguage? appLanguage,
  }) async {
    await api.put(_path, {
      'replyLanguage': ?language?.wire,
      'appLanguage': ?appLanguage?.wire,
    });
  }

  /// When conversations are compacted; null when the answer does not say. Only
  /// a Gateway with `features.agentPreferences` version 2 keeps it.
  Future<CompactionPoint?> compactionPoint() async {
    final json = await api.get(_path);
    if (json is! Map || !json.containsKey('compactionPercent')) return null;
    final value = json['compactionPercent'];
    if (value == null) return const CompactionPoint.automatic();
    final percent = number(value);
    return percent == null ? null : CompactionPoint(percent);
  }

  /// Agents that start from now on compact at [point].
  Future<void> setCompactionPoint(CompactionPoint point) async {
    await api.put(_path, {'compactionPercent': point.percent});
  }
}
