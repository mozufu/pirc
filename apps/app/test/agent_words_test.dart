import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/l10n/app_localizations.dart';
import 'package:pirc_app/src/agent_words.dart';
import 'package:pirc_app/src/work/timeline.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

/// The agent's literals as they read: line continuations joined, every format
/// place filled with a number.
List<String> _literalsOf(String crate) => [
  for (final file in Directory(
    '../../crates/$crate/src',
  ).listSync(recursive: true).whereType<File>())
    if (file.path.endsWith('.rs'))
      for (final match in RegExp(
        r'"((?:[^"\\]|\\.)*)"',
        dotAll: true,
      ).allMatches(file.readAsStringSync()))
        match[1]!
            .replaceAll(RegExp(r'\\\n\s*'), '')
            .replaceAll(RegExp(r'\{[^{}]*\}'), '5')
            .replaceAll(r'\"', '"'),
];

final _literals = _literalsOf('pirc-agent');

void main() {
  final zh = lookupAppLocalizations(const Locale('zh'));
  final en = lookupAppLocalizations(const Locale('en'));
  final chinese = RegExp(r'[\u4e00-\u9fff]');

  test('the fixed warnings are the agent\'s and read in Chinese', () {
    // These are put together from several literals.
    const composed = [r'features\.autoMode\.(', r'Model (', r'Omitted '];
    for (final (pattern, _) in agentSentences) {
      if (composed.any(pattern.startsWith)) continue;
      // The ignored model is a sentence of its own.
      final whole = RegExp('^(?:$pattern)\$', dotAll: true);
      final found = _literals.where(whole.hasMatch).toList();
      expect(found, isNotEmpty, reason: pattern);
      expect(agentNotice(zh, found.first), matches(chinese), reason: pattern);
      expect(agentNotice(en, found.first), found.first);
    }
  });

  test('why a model did not answer is pirc\'s own and reads in Chinese', () {
    final literals = [
      for (final crate in ['pirc-llm-types', 'pirc-llm', 'pirc-providers'])
        ..._literalsOf(crate),
    ];
    for (final (pattern, _) in modelSentences) {
      final whole = RegExp('^(?:$pattern)\$');
      final found = literals.where(whole.hasMatch).toList();
      expect(found, isNotEmpty, reason: pattern);
      expect(agentNotice(zh, found.first), matches(chinese), reason: pattern);
      expect(agentNotice(en, found.first), found.first);
    }
  });

  test('the values stay in the words', () {
    for (final (sent, shown) in [
      (
        'Model p/a failed (Model provider request failed (HTTP 402): no '
            'balance left.); switching to q/b',
        '模型 p/a 失敗（模型要求失敗（HTTP 402）：餘額不足），改用 q/b',
      ),
      (
        'Model provider request failed (HTTP 404): the model was not found. '
            'Provider said: [model_not_found] No such model.',
        '模型要求失敗（HTTP 404）：找不到這個模型。'
            '供應商的說明：[model_not_found] No such model.',
      ),
      (
        'features.autoMode.mode is not valid; read-only is used.',
        'features.autoMode.mode 的值不正確；改用 read-only。',
      ),
      (
        'Model p/a failed (HTTP 503); switching to q/b',
        '模型 p/a 失敗（HTTP 503），改用 q/b',
      ),
      (
        'Omitted 1 older image from this model request to fit the 8 MiB '
            'inference limit. Saved history is unchanged; use /compact to '
            'reduce the conversation.',
        '為了符合 8 MiB 的推論上限，這次模型要求省略了 1 張較早的圖片。已儲存的紀錄沒有改變；'
            '可以用 /compact 縮減對話。',
      ),
      (
        'Workspace memory configuration: invalid fields use defaults or fail '
            'closed; valid settings remain in effect. '
            'features.workspaceMemory.enabled: expected boolean; '
            'features.workspaceMemory.maxTokens: must be at least 1 Fix '
            'features.workspaceMemory in the node config.json and restart the '
            'agent.',
        '工作區記憶設定：不正確的欄位改用預設值或直接停用，正確的設定仍然有效。'
            'features.workspaceMemory.enabled：類型應為 boolean；'
            'features.workspaceMemory.maxTokens：至少要是 1。'
            '請修正 Node 的 config.json 裡的 features.workspaceMemory，然後重新啟動 agent。',
      ),
      ('Anything else', 'Anything else'),
    ]) {
      expect(agentNotice(zh, sent), shown);
    }
  });

  for (final (locale, shown) in [
    ('en', 'Stopped after 40 turns'),
    ('zh', '執行 40 輪後停止'),
  ]) {
    testWidgets('the timeline words a warning ($locale)', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: PircTheme.of(Brightness.light),
          locale: Locale(locale),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const Scaffold(
            body: SystemEvent(
              message: Message(
                id: 'notice-1',
                role: 'system',
                systemKind: 'notice',
                level: 'warning',
                content: 'Stopped after 40 turns',
                createdAt: 0,
              ),
            ),
          ),
        ),
      );
      expect(find.text(shown), findsOneWidget);
    });
  }
}
