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
    // Version 2 still has the question language.
    expect(of(2).supportsAgentPreferences, isTrue);
  });

  test('reads the percentage, with or without the field', () async {
    Future<int?> read(Object? json) =>
        AgentPreferencesApi(_answering(json).$1).compactionPercent();
    expect(await read({'questionLanguage': 'en', 'compactionPercent': 70}), 70);
    // A Gateway from before the setting.
    expect(await read({'questionLanguage': 'en'}), isNull);
    expect(await read({'compactionPercent': '70'}), isNull);
    // The language is still read beside it.
    final (api, _) = _answering({
      'questionLanguage': 'en',
      'compactionPercent': 70,
    });
    expect(
      await AgentPreferencesApi(api).questionLanguage(),
      QuestionLanguage.english,
    );
  });

  test('each change puts its own field alone', () async {
    final (api, transport) = _answering(const <String, Object?>{});
    final preferences = AgentPreferencesApi(api);
    await preferences.setCompactionPercent(65);
    await preferences.setQuestionLanguage(QuestionLanguage.english);
    expect(
      [for (final request in transport.requests) request.json],
      [
        {'compactionPercent': 65},
        {'questionLanguage': 'en'},
      ],
    );
    expect(
      transport.requests.map((request) => request.method),
      everyElement('PUT'),
    );
  });
}
