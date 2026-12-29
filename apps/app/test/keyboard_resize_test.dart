// A browser reports its on-screen keyboard as a smaller window: the messages,
// whose width did not change, are not built and laid out again.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/chat_fixtures.dart';
import 'support/harness.dart';

void main() {
  appTest('a keyboard under the composer leaves the messages as they are', (
    tester,
  ) async {
    await pumpApp(
      tester,
      gateway:
          (ConversationFixture()
                ..messages = [
                  for (var i = 1; i <= 6; i++)
                    messageJson(i, 'Answer **$i**', authorId: 'p-butler'),
                ])
              .install(),
      width: 390,
      location: '/chat?open=t-butler',
      reduceMotion: true,
    );
    await tester.tap(find.byKey(const ValueKey('thread-composer-field')));
    await tester.pumpAndSettle();

    final rebuilt = <String>{};
    debugOnRebuildDirtyWidget = (element, _) =>
        rebuilt.add('${element.widget.runtimeType}');
    addTearDown(() => debugOnRebuildDirtyWidget = null);
    tester.view.physicalSize = Size(
      tester.view.physicalSize.width,
      tester.view.physicalSize.height - 300 * tester.view.devicePixelRatio,
    );
    await tester.pump();
    debugOnRebuildDirtyWidget = null;

    expect(rebuilt, contains('MediaQuery'));
    expect(rebuilt, isNot(contains('Bubble')));
    expect(rebuilt, isNot(contains('PircMessageActions')));
  });
}
