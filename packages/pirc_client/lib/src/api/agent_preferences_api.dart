import '../api_client.dart';
import '../json.dart';

/// The language agents ask the owner questions in.
enum QuestionLanguage {
  /// The language of the conversation.
  conversation('conversation'),
  traditionalChinese('zh-Hant'),
  english('en');

  const QuestionLanguage(this.wire);

  /// The name the Gateway uses.
  final String wire;

  /// The language named [wire], or null for one this app does not know.
  static QuestionLanguage? fromWire(String? wire) {
    for (final language in values) {
      if (language.wire == wire) return language;
    }
    return null;
  }
}

/// `/api/agent-preferences`: what the owner asks of agents on every node and
/// device. Only a Gateway with `features.agentPreferences` has it.
class AgentPreferencesApi {
  const AgentPreferencesApi(this.api);
  final ApiClient api;

  static const _path = '/api/agent-preferences';

  /// The saved language; null when it is one this app does not know.
  Future<QuestionLanguage?> questionLanguage() async =>
      QuestionLanguage.fromWire(
        str(field(await api.get(_path), 'questionLanguage')),
      );

  /// Agents that start from now on ask in [language].
  Future<void> setQuestionLanguage(QuestionLanguage language) async {
    await api.put(_path, {'questionLanguage': language.wire});
  }
}
