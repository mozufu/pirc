import 'dart:collection';
import 'dart:io';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/l10n/app_localizations.dart';
import 'package:pirc_app/src/activity/activity_words.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/format.dart';

import 'support/activity_fixtures.dart';
import 'support/work_fixtures.dart';
import 'support/harness.dart';

const _pots = '../../crates/pirc-gateway/src/pots';

/// The keys and value names the Gateway declares, with each value's type.
Map<String, Map<String, String>> _declared() {
  final source = File('$_pots/activity_text.rs').readAsStringSync();
  final block = source.substring(
    source.indexOf('\ntexts! {'),
    source.indexOf('\n}\n', source.indexOf('\ntexts! {')),
  );
  return {
    for (final match in RegExp(r'"(\w+)" => \w+ \{([^}]*)\}').allMatches(block))
      match[1]!: {
        for (final field in RegExp(r'(\w+): ([\w<>]+)').allMatches(match[2]!))
          field[1]!: field[2]!,
      },
  };
}

/// Values that notes which of them were read.
class _Args extends MapBase<String, Object?> {
  _Args(this.sent);

  final Map<String, Object?> sent;
  final read = <String>{};

  @override
  Object? operator [](Object? key) {
    read.add('$key');
    return sent[key];
  }

  @override
  void operator []=(String key, Object? value) => sent[key] = value;

  @override
  void clear() => sent.clear();

  @override
  Iterable<String> get keys => sent.keys;

  @override
  Object? remove(Object? key) => sent.remove(key);
}

/// The Gateway's English sentence for a row, and what it says.
const _sentences = <(String, String, String, Map<String, Object?>)>[
  ('created', 'Tester was created', 'created', {'name': 'Tester'}),
  (
    'updated',
    'The user changed: profile, models',
    'updated',
    {
      'sections': ['profile', 'models'],
    },
  ),
  (
    'restored',
    'The user restored Tester; it stays paused until resumed',
    'restored',
    {'name': 'Tester'},
  ),
  (
    'awaiting_approval',
    'Asks to use openai/gpt-5 for "Fix the build"',
    'model_requested',
    {'model': 'openai/gpt-5', 'title': 'Fix the build'},
  ),
  (
    'approval_answered',
    'The user allowed for 10 minutes bash toward git push',
    'effect_allowed_for',
    {'minutes': 10, 'op': 'bash', 'target': 'git push'},
  ),
  (
    'autonomy_changed',
    'Tester set its autonomy review interval to 2 days: quiet week',
    'reviews_every',
    {'name': 'Tester', 'seconds': 172800, 'reason': 'quiet week'},
  ),
  (
    'thinking_adjust',
    'Tester set its thinking level to high',
    'thinking_set',
    {'name': 'Tester', 'level': 'high', 'reason': ''},
  ),
  (
    'budget_exhausted',
    "The owner's tokens budget exhausted today",
    'budget_used',
    {'scope': 'owner', 'unit': 'tokens'},
  ),
  (
    'budget_request',
    'Asked the user for 2500000 more micro-dollars this month',
    'budget_asked_money',
    {'micros': 2500000},
  ),
  (
    'loop_guard',
    'Suspended a causal root: 20 wakes without progress (21 now)',
    'root_suspended_wakes',
    {'limit': 20, 'count': 21},
  ),
  (
    'handover_proposed',
    'Handover of 2 items to the user proposed',
    'handover_proposed',
    {'count': 2, 'to': ''},
  ),
  (
    'dm',
    'Message to Butler: all green',
    'message_to_pot',
    {'name': 'Butler', 'preview': 'all green'},
  ),
  (
    'refused',
    'Message to Butler refused: the sender is paused',
    'message_to_pot_refused',
    {'name': 'Butler', 'reason': 'the sender is paused', 'code': ''},
  ),
  (
    'refused',
    'bash refused: A paused or archived pot cannot use bash',
    'tool_refused',
    {
      'tool': 'bash',
      'reason': 'A paused or archived pot cannot use bash',
      'code': '',
    },
  ),
  (
    'effect_approval',
    'Asks before bash (a reversible effect) toward git push in its work '
        'session s1, because: ship it',
    'effect_asks',
    {
      'op': 'bash',
      'class': 'reversible_effect',
      'target': 'git push',
      'session': 's1',
      'reason': 'ship it',
    },
  ),
  (
    'context_external',
    'Read outside content: a dm wake',
    'outside_wake',
    {'source': 'dm'},
  ),
];

void main() {
  final zh = lookupAppLocalizations(const Locale('zh'));
  final en = lookupAppLocalizations(const Locale('en'));
  String time(int millis) => 'at $millis';

  test('every key of the Gateway has words that read the values it sends', () {
    final declared = _declared();
    expect(declared.length, greaterThan(60));
    expect(declared['reviews_every'], {
      'name': 'String',
      'seconds': 'i64',
      'reason': 'String',
    });
    const deletions = {
      'moved_to_trash',
      'brought_back',
      'removed_for_good',
      'removed_by_time',
    };
    final problems = <String>[];
    for (final MapEntry(:key, value: fields) in declared.entries) {
      Map<String, Object?> sample() => {
        for (final MapEntry(key: name, value: type) in fields.entries)
          name: switch (type) {
            'String' => 'x-$name',
            'Vec<String>' => ['x-$name', 'y'],
            _ => 3,
          },
      };
      final chinese = _Args(sample());
      final words = activityWords(zh, key, chinese, time: time);
      if (words == null) {
        problems.add('$key: no words');
        continue;
      }
      // What was deleted is told by its kind and name; its ID is for other
      // clients, and the device has a line of its own ([deletionDevice]).
      final elsewhere = deletions.contains(key)
          ? const {'id', 'device'}
          : const <String>{};
      if (chinese.read.difference(fields.keys.toSet()).isNotEmpty ||
          fields.keys
              .toSet()
              .difference(chinese.read)
              .difference(elsewhere)
              .isNotEmpty) {
        problems.add('$key: reads ${chinese.read}, sent ${fields.keys}');
      }
      if (words == activityWords(en, key, sample(), time: time)) {
        problems.add('$key: not translated');
      }
    }
    expect(problems, isEmpty);
    expect(activityWords(zh, 'something_newer', {}, time: time), isNull);
  });

  test('every cause with its own words is one the Gateway writes', () {
    final source = [
      for (final file in ['effects.rs', 'instruction_claim.rs'])
        File('$_pots/$file').readAsStringSync(),
    ].join();
    for (final cause in activityRefusalCauses.keys) {
      expect(source, contains('"$cause"'), reason: cause);
    }
  });

  test('a sentence stored without a key is recognised', () {
    for (final (kind, sentence, key, args) in _sentences) {
      final found = storedActivityText(kind, sentence);
      expect(found?.key, key, reason: sentence);
      expect(found?.args, args, reason: sentence);
      expect(
        activityWords(zh, key, found!.args, time: time),
        isNotNull,
        reason: sentence,
      );
    }
    expect(storedActivityText('dm', 'All 3 failures are timeouts.'), isNull);
    expect(storedActivityText('paused', 'Tester was created'), isNull);
  });

  test('values read in the app\'s language', () {
    expect(
      activityWords(zh, 'updated', {
        'sections': ['profile', 'models'],
      }, time: time),
      '你修改了：外觀與個性、模型',
    );
    expect(
      activityWords(zh, 'budget_asked_money', {'micros': 2500000}, time: time),
      '向你申請本月再增加 ${usd(2500000)}',
    );
    expect(
      activityWords(zh, 'message_to_pot_refused', {
        'name': 'Butler',
        'code': 'dm_refused',
        'reason': 'the sender is paused',
      }, time: time),
      '給Butler的訊息被拒絕：傳送方已暫停',
    );
    expect(
      activityWords(zh, 'pot_not_woken', {
        'name': 'Butler',
        'code': 'wake_depth',
        'reason': 'The causal root reached its depth limit (8)',
      }, time: time),
      '沒有喚醒Butler：${zh.noticeWakeDepth('8')}',
    );
  });

  for (final language in ['zh-TW', 'en']) {
    appTest('rows read in the app\'s language ($language)', (tester) async {
      final fixture = ActivityFixture();
      fixture.activity = [
        {
          ...activityJson(
            'k',
            'work_opened',
            'p-tester',
            'Opened "Fix {0}" with openai/gpt-5',
            at(10, 45),
          ),
          'text': {
            'key': 'work_opened',
            'args': {'title': 'Fix {0}', 'model': 'openai/gpt-5'},
          },
        },
        activityJson(
          'old',
          'paused',
          'p-tester',
          'The user paused Tester',
          at(10, 40),
        ),
        {
          ...activityJson(
            'new',
            'review',
            'p-tester',
            'A sentence of a newer Gateway',
            at(10, 30),
          ),
          'text': {'key': 'something_newer', 'args': <String, Object?>{}},
        },
      ];
      await pumpApp(
        tester,
        gateway: fixture.install(),
        location: '/activity',
        saved: Saved(
          prefs: {
            PrefKeys.gatewayUrl: 'https://gateway.test/',
            PrefKeys.language: language,
          },
        ),
      );
      final chinese = language != 'en';
      expect(
        find.textContaining(
          chinese
              ? '用 openai/gpt-5 開了工作「Fix {0}」'
              : 'Opened “Fix {0}” with openai/gpt-5',
          findRichText: true,
        ),
        findsOneWidget,
      );
      expect(
        find.textContaining(
          chinese ? '你暫停了Tester' : 'The user paused Tester',
          findRichText: true,
        ),
        findsOneWidget,
      );
      expect(
        find.textContaining(
          'A sentence of a newer Gateway',
          findRichText: true,
        ),
        findsOneWidget,
      );
    });
  }
}
