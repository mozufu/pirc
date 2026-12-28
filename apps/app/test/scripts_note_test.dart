import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/scripts_note.dart';

import 'support/harness.dart';
import 'support/scripts_note_fixture.dart';

const _note = 'This content holds scripts. They do not run.';

Future<void> _open(
  WidgetTester tester,
  String text, {
  bool web = false,
  String location = '/work?open=s2',
  String? language,
}) => pumpApp(
  tester,
  gateway: replyGateway(text),
  height: 1200,
  location: location,
  web: web,
  saved: language == null
      ? null
      : Saved(
          prefs: {
            PrefKeys.gatewayUrl: 'https://gateway.test/',
            PrefKeys.language: language,
          },
        ),
);

/// Script-bearing HTML is shown statically on every platform, with a note
/// that it holds scripts (P34; M11 owner answer 1).
void main() {
  appTest('a message with only an inline handler has the note', (tester) async {
    await _open(tester, '<div onclick="go()"><p>Press me.</p></div>');
    expect(find.text(_note), findsOneWidget);
  });

  for (final (name, platform, web) in [
    ('Android', TargetPlatform.android, false),
    ('macOS', TargetPlatform.macOS, false),
    ('the Web', TargetPlatform.android, true),
  ]) {
    appTest(
      'a message with a script has the note on $name',
      (tester) async {
        await _open(tester, scriptReply, web: web);
        expect(find.text(_note), findsOneWidget);
        // The page is there, statically; the script is neither run nor shown.
        expect(
          find.textContaining('Coverage', findRichText: true),
          findsWidgets,
        );
        expect(
          find.textContaining('drawChart', findRichText: true),
          findsNothing,
        );
      },
      variant: TargetPlatformVariant.only(platform),
    );
  }

  appTest('a script written as code has no note', (tester) async {
    await _open(tester, 'Add this:\n\n```html\n<script></script>\n```');
    expect(find.byType(ScriptsNote), findsNothing);
  });

  appTest('a folded message keeps the note in view', (tester) async {
    final long = List.generate(60, (i) => 'Line $i').join('\n\n');
    await _open(tester, '$long\n\n<script>go()</script>');
    expect(find.text('Show full message'), findsWidgets);
    expect(find.text(_note).hitTestable(), findsOneWidget);
  });

  appTest('a result with a script has the note in its reader', (tester) async {
    await _open(
      tester,
      scriptResult,
      location: '/work?open=s2&side=result:chart',
    );
    expect(find.text(_note), findsOneWidget);
  });

  appTest('the note is Traditional Chinese in that language', (tester) async {
    await _open(tester, scriptReply, language: 'zh-TW');
    expect(find.text('這段內容含有指令碼，指令碼不會執行。'), findsOneWidget);
  });
}
