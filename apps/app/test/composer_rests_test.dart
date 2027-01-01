import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/chat_fixtures.dart';
import 'support/harness.dart';
import 'support/session_fixture.dart';

void main() {
  for (final (name, location, install, fieldKey) in [
    (
      'Chat',
      '/chat?open=pot:p-butler',
      () => ConversationFixture().install(),
      'thread-composer-field',
    ),
    (
      'Work',
      '/work?open=s2',
      () => FixtureSession('joined-mid-stream.json').install(),
      'composer-field',
    ),
  ]) {
    appTest('$name: an empty message box is one row again', (tester) async {
      await pumpApp(
        tester,
        gateway: install(),
        width: 375,
        height: 812,
        location: location,
        reduceMotion: true,
      );
      final field = find.byKey(ValueKey(fieldKey));
      final shell = find
          .ancestor(of: field, matching: find.byType(DecoratedBox))
          .last;
      double height() => tester.getSize(shell).height;
      TextEditingController text() =>
          tester.widget<TextField>(field).controller!;
      void keyboard(double inset) =>
          tester.view.viewInsets = FakeViewPadding(bottom: inset);
      addTearDown(tester.view.resetViewInsets);
      final resting = height();

      Future<void> open() async {
        await tester.tap(field);
        await tester.pump();
        keyboard(300);
        await tester.pumpAndSettle();
        expect(height(), greaterThan(resting));
      }

      // The keyboard goes away by itself: the field keeps the focus.
      Future<void> putAway() async {
        for (final inset in [120.0, 0.0]) {
          keyboard(inset);
          await tester.pump();
        }
        await tester.pumpAndSettle();
      }

      await open();
      await putAway();
      expect(height(), resting);

      // Spaces and empty lines are nothing.
      await open();
      await tester.enterText(field, '  \n\n ');
      await tester.pumpAndSettle();
      await putAway();
      expect(text().text, '');
      expect(height(), resting);

      // A click elsewhere.
      await open();
      await tester.enterText(field, '   ');
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(180, 200), kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      expect(text().text, '');
      expect(height(), resting);

      // A text keeps its room, and the place in it.
      await open();
      await tester.enterText(field, 'Something');
      await tester.pumpAndSettle();
      await putAway();
      expect(text().text, 'Something');
      expect(height(), greaterThan(resting));
      final editable = find.descendant(
        of: field,
        matching: find.byType(EditableText),
      );
      expect(tester.widget<EditableText>(editable).focusNode.hasFocus, isTrue);
    });
  }
}
