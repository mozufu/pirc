// Closing the provider sign-in dialog ends the sign-in.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/harness.dart';
import 'support/sign_in.dart';

final _dialog = find.byKey(const ValueKey('sign-in'));

void main() {
  for (final (way, close) in <(String, Future<void> Function(WidgetTester))>[
    ('Cancel', (tester) => tester.tap(find.text('Cancel'))),
    ('a tap outside', (tester) => tester.tapAt(const Offset(10, 10))),
  ]) {
    appTest('$way ends the sign-in', (tester) async {
      final s = await openSignInPage(tester);
      await startSignIn(tester);
      await close(tester);
      await tester.pumpAndSettle();
      expect(_dialog, findsNothing);
      expect(s.cancels, 1);
    });

    appTest('$way before the Gateway answers ends the sign-in', (tester) async {
      final s = await openSignInPage(tester);
      final hold = s.holdStart = Completer<void>();
      await startSignIn(tester);
      await close(tester);
      await tester.pumpAndSettle();
      expect(_dialog, findsNothing);
      hold.complete();
      await tester.pumpAndSettle();
      expect(s.cancels, 1);
    });

    appTest('$way ends it when the answer comes while it closes', (
      tester,
    ) async {
      final s = await openSignInPage(tester);
      final hold = s.holdStart = Completer<void>();
      await startSignIn(tester);
      await close(tester);
      await tester.pump(const Duration(milliseconds: 20));
      hold.complete();
      await tester.pumpAndSettle();
      expect(s.cancels, 1);
    });
  }
}
