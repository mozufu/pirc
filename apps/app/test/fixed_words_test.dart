import 'dart:io';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/l10n/app_localizations.dart';
import 'package:pirc_app/src/known_text.dart';
import 'package:pirc_app/src/work/labels.dart';

/// What the Gateway and the agent send in fixed English words is shown in the
/// app's language.
void main() {
  final zh = lookupAppLocalizations(const Locale('zh'));
  final en = lookupAppLocalizations(const Locale('en'));
  final chinese = RegExp(r'[\u4e00-\u9fff]');

  test('every state of a teammate and a task has a text', () {
    for (final state in [
      // `features/team/broker.rs` of the agent.
      'starting', 'running', 'waiting', 'idle', 'stopped', 'failed',
      // Background tasks.
      'stopping', 'completed', 'timed_out',
    ]) {
      expect(zh.taskStatus(state), matches(chinese), reason: state);
    }
  });

  test('every confirmation with fixed words has a title and buttons', () {
    for (final (title, buttons) in [
      ('Add USER memory?', ['Approve', 'Reject']),
      ('Replace USER memory?', ['Approve', 'Reject']),
      ('Remove USER memory?', ['Approve', 'Reject']),
      ('Change USER memory?', ['Approve', 'Reject']),
      ('Create this event?', ['Save', "Don't"]),
      ('Save these event changes?', ['Save', "Don't"]),
      ('Delete this event?', ['Delete', "Don't"]),
      ('Review this calendar change?', ['Save', "Don't"]),
      ('Schedule this task?', ['Schedule', "Don't"]),
      ('Change the schedule “Water”?', ['Save', "Don't"]),
      ('Delete the schedule “Water”?', ['Delete', 'Keep it']),
      ('Replace goal', <String>[]),
      ('Clear goal', <String>[]),
      ('Clear todos', <String>[]),
      ('Add this folder to the conversation?', <String>[]),
      ('接手瀏覽器 / Take over the browser', <String>[]),
    ]) {
      expect(questionTitle(zh, title), matches(chinese), reason: title);
      expect(questionTitle(zh, title), isNot(title), reason: title);
      for (final label in buttons) {
        expect(buttonLabel(zh, title, label), matches(chinese), reason: label);
        expect(buttonLabel(en, title, label), label);
      }
    }
    expect(questionTitle(zh, 'Delete the schedule “Water”?'), '要刪除排程「Water」嗎？');
    // A label under another title is the asker's own.
    expect(buttonLabel(zh, 'Deploy?', 'Delete'), 'Delete');
  });

  test(
    'the fixed questions of /goal, /todos and the browser are translated',
    () {
      expect(
        questionMessage(zh, 'Replace goal', 'Replace the active goal "ship"?'),
        '要取代目標「ship」嗎？',
      );
      for (final (title, message) in [
        ('Clear goal', 'Remove the session goal?'),
        ('Clear todos', 'Delete all current todo items?'),
      ]) {
        expect(questionMessage(zh, title, message), matches(chinese));
      }
      final handover = questionMessage(
        zh,
        '接手瀏覽器 / Take over the browser',
        'Sign in first.\n\nOpen the Browser tab in the side panel and press '
            '"Take over". When finished, press "Return control" there, or '
            'confirm here.',
      );
      expect(handover, startsWith('Sign in first.\n\n到側邊面板'));
    },
  );

  test('the question about a folder reads in Chinese, as the node asks it', () {
    final wire = File(
      '../../crates/pirc-protocol/src/lib.rs',
    ).readAsStringSync();
    const title = 'Add this folder to the conversation?';
    const note =
        'It opens with your next message. '
        'You can remove it in the conversation at any time.';
    expect(wire, contains(title));
    expect(wire.replaceAll(RegExp(r'\\\n\s*'), ''), contains(note));
    for (final (asks, chinese) in [
      ('read', 'agent 想讀取 ~/a (b)\'s/相片 裡的檔案'),
      ('read and change', 'agent 想讀取並修改 ~/a (b)\'s/相片 裡的檔案'),
    ]) {
      final message =
          "The agent asks to $asks the files in ~/a (b)'s/相片\n\n"
          'Reason: sort them\n\nby date\n\n$note';
      expect(
        questionMessage(zh, title, message),
        '$chinese\n\n原因：sort them\n\nby date\n\n${zh.confirmFolderAddNote}',
      );
      expect(questionMessage(en, title, message), message);
    }
  });

  test('hints name what the screen shows', () {
    // A pot's work is labelled with fromPot, which in Chinese is its name.
    for (final hint in [
      zh.potReachWorkDetail('Mo'),
      zh.potWorkNote('Mo'),
      zh.potWorkModelsNote('Mo'),
      zh.handoverWorkDoes('Mo'),
    ]) {
      expect(hint, isNot(contains('From')));
      expect(hint, contains('Mo'));
    }
    expect(zh.potsRestoreBody('Mo'), contains('「${zh.potActionResume}」'));
    expect(en.potsRestoreBody('Mo'), contains(en.potActionResume));
    expect(en.updatePlanApplying('2'), contains('Open the app again'));
    expect(zh.updatePlanApplying('2'), contains('重新打開 App'));
  });
}
