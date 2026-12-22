// The page a notification opens, from the table the Web service worker and the
// Android app share (fixtures/push-targets/targets.json): the Web worker posts
// the same `open` target to a window that Android gives the app.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/notifications/notification_open.dart';

void main() {
  final fixture =
      jsonDecode(
            File('../../fixtures/push-targets/targets.json').readAsStringSync(),
          )
          as Map<String, Object?>;
  final cases = (fixture['cases']! as List).cast<Map<String, Object?>>();

  test('the table is not empty', () => expect(cases, isNotEmpty));

  for (final entry in cases) {
    test('opens ${entry['name']}', () {
      final open = NotificationOpen.parse(jsonEncode(entry['open']));
      expect(open?.location, entry['location']);
    });
  }
}
