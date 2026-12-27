import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/chat/cut_message.dart';

import 'support/chat_fixtures.dart';
import 'support/harness.dart';

void main() {
  appTest('a cut answer says so and opens its full text', (tester) async {
    final fixture = ConversationFixture()
      ..messages = [
        messageJson(1, 'The first part', authorId: 'p-butler')..['cut'] = true,
      ];
    final gateway = fixture.install();
    var tries = 0;
    gateway.json['GET /api/threads/t-butler/messages/m1/full'] = (_) =>
        ++tries == 1
        ? apiError(503, 'unavailable')
        : {'body': 'The first part\nand the rest of it'};
    await pumpApp(
      tester,
      gateway: gateway,
      location: '/chat?open=t-butler',
      reduceMotion: true,
    );

    expect(
      find.text('Only the first part of this answer is shown here.'),
      findsOneWidget,
    );
    await tester.tap(find.text('Open full text'));
    await tester.pumpAndSettle();
    expect(find.byType(FullMessageScreen), findsOneWidget);
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.text('and the rest of it'), findsOneWidget);
  });
}
