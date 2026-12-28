import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/harness.dart';
import 'support/turn_interrupted.dart';

const _tryAgain = ValueKey('turn-try-again');

void main() {
  appTest('a cut-off reply is marked and can be asked for again', (
    tester,
  ) async {
    final g = await openInterrupted(tester);
    expect(find.textContaining('The first half'), findsOneWidget);
    expect(find.text('Interrupted.'), findsOneWidget);
    await tester.tap(find.byKey(_tryAgain));
    await tester.pumpAndSettle();
    final sent = g.sent('POST', commandsPath).single.json! as Map;
    expect(sent['payload'], {'type': 'prompt', 'message': 'Try again'});
  });

  appTest('another failure keeps its own words and offers nothing', (
    tester,
  ) async {
    await openInterrupted(tester, error: 'Model provider request failed.');
    expect(find.text('Model provider request failed.'), findsOneWidget);
    expect(find.byKey(_tryAgain), findsNothing);
  });

  appTest('only the latest reply is asked for again', (tester) async {
    await openInterrupted(
      tester,
      later: [
        {'role': 'user', 'content': 'Never mind.', 'timestamp': 1700},
      ],
    );
    expect(find.text('Interrupted.'), findsOneWidget);
    expect(find.byKey(_tryAgain), findsNothing);
  });
}
