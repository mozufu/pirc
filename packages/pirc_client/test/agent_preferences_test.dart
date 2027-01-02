import 'package:pirc_client/pirc_client.dart';
import 'package:test/test.dart';

import 'support/fakes.dart';

(ApiClient, FakeTransport) _answering(Object? json) {
  final transport = FakeTransport(onSend: (_) async => reply(200, json));
  return (ApiClient(transport), transport);
}

void main() {
  test('the compaction percentage is offered from version 2', () {
    Capabilities of(Object? version) => Capabilities.fromJson({
      'features': {
        'agentPreferences': {
          'supported': true,
          'enabled': true,
          'version': version,
        },
      },
    });
    expect(of(2).supportsCompactionPercent, isTrue);
    expect(of(3).supportsCompactionPercent, isTrue);
    for (final version in [null, 1, 'two']) {
      expect(
        of(version).supportsCompactionPercent,
        isFalse,
        reason: '$version',
      );
    }
    expect(Capabilities.fromJson(const {}).supportsCompactionPercent, isFalse);
    // The language of replies came later.
    expect(of(2).supportsReplyLanguage, isFalse);
    expect(of(3).supportsReplyLanguage, isTrue);
  });

  test('reads the percentage, with or without the field', () async {
    Future<CompactionPoint?> read(Object? json) =>
        AgentPreferencesApi(_answering(json).$1).compactionPoint();
    expect(
      await read({'questionLanguage': 'en', 'compactionPercent': 70}),
      const CompactionPoint(70),
    );
    expect(
      await read({'questionLanguage': 'en', 'compactionPercent': null}),
      const CompactionPoint.automatic(),
    );
    // A Gateway from before the setting.
    expect(await read({'questionLanguage': 'en'}), isNull);
    expect(await read({'compactionPercent': '70'}), isNull);
    // The language is still read beside it.
    final (api, _) = _answering({
      'replyLanguage': 'app',
      'appLanguage': 'zh-Hant',
      'compactionPercent': 70,
    });
    expect(
      await AgentPreferencesApi(api).replyLanguage(),
      const ReplyPreference(
        language: ReplyLanguage.app,
        appLanguage: ReplyLanguage.traditionalChinese,
      ),
    );
  });

  // The same numbers as `the_compaction_point_...` in
  // crates/pirc-agent/src/agent/tests/compaction_percent.rs.
  test('says where a model compacts, as the node decides it', () {
    for (final (window, at25, at80, at95, automatic, percent) in [
      (2000000, 500000, 1600000, 1900000, 400000, 20),
      (1048576, 262144, 838860, 996147, 400000, 38),
      (1000000, 250000, 800000, 950000, 400000, 40),
      (500000, 125000, 400000, 475000, 400000, 80),
      (400000, 100000, 320000, 380000, 320000, 80),
      (128000, 32000, 102400, 111616, 102400, 80),
      (8192, 2048, 6144, 6144, 6144, 80),
    ]) {
      const auto = CompactionPoint.automatic();
      expect(const CompactionPoint(25).tokensOf(window), at25);
      expect(const CompactionPoint(80).tokensOf(window), at80);
      expect(const CompactionPoint(95).tokensOf(window), at95);
      expect(auto.tokensOf(window), automatic, reason: '$window');
      expect(auto.percentOf(window), percent, reason: '$window');
      expect(const CompactionPoint(65).percentOf(window), 65);
    }
    expect(const CompactionPoint.automatic().tokensOf(0), 0);
    expect(const CompactionPoint.automatic().percentOf(0), 80);
  });

  test('each change puts its own field alone', () async {
    final (api, transport) = _answering(const <String, Object?>{});
    final preferences = AgentPreferencesApi(api);
    await preferences.setCompactionPoint(const CompactionPoint(65));
    await preferences.setCompactionPoint(const CompactionPoint.automatic());
    await preferences.setReplyLanguage(language: ReplyLanguage.english);
    await preferences.setReplyLanguage(
      language: ReplyLanguage.app,
      appLanguage: ReplyLanguage.traditionalChinese,
    );
    expect(
      [for (final request in transport.requests) request.json],
      [
        {'compactionPercent': 65},
        {'compactionPercent': null},
        {'replyLanguage': 'en'},
        {'replyLanguage': 'app', 'appLanguage': 'zh-Hant'},
      ],
    );
    expect(
      transport.requests.map((request) => request.method),
      everyElement('PUT'),
    );
  });
}
