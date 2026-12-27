// control that the open app loses without another device taking
// it: by leaving its own page, by a Node restart, by a lost answer.

import 'package:flutter_test/flutter_test.dart';

import 'support/second_tab_session.dart';
import 'support/harness.dart';

const _message = 'Please run the tests again';

void main() {
  group('the answer to an acquire is lost', () {
    appTest('the next press sends', (tester) async {
      final s = ControlledSession(tester);
      await s.open();
      s.acquire('other-phone', force: true);
      await tester.pumpAndSettle();
      await s.type(_message);
      s.dropNextAcquireReply = true;
      await s.press();
      expect(s.accepted, isEmpty);
      expect(s.draft, _message);
      expect(s.mirror!.clientId, thisApp, reason: 'the Node did hand it over');
      await s.press();
      expect(
        s.acceptedTexts,
        [_message],
        reason:
            'refused generations '
            '${[for (final body in s.refused) body['generation']]}, current '
            '${s.mirror!.generation}, control ${s.view.control.name}',
      );
    });
  });
}
