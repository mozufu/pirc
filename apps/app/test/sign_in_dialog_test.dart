// The provider sign-in dialog: start, poll, answer, finish and cancel.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/connection.dart';
import 'package:pirc_app/src/settings/management_access.dart';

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

  final address = find.byKey(const ValueKey('sign-in-address'));
  final answer = find.byKey(const ValueKey('sign-in-answer-p1'));
  Finder button(String label) => find.descendant(
    of: _dialog,
    matching: find.widgetWithText(FilledButton, label),
  );

  appTest('starts, reads, takes an answer and finishes', (tester) async {
    final s = await openSignInPage(tester);
    await startSignIn(tester);
    expect(s.gateway.sent('POST', signInSessions).single.json, {
      'providerId': 'openai-codex',
    });
    expect(address, findsOneWidget);
    await waitSeconds(tester, 3);
    expect(s.reads, 3);
    await tester.enterText(answer, 'http://127.0.0.1/callback');
    await tester.tap(find.text('Send'));
    await tester.pump();
    expect(s.answers, ['http://127.0.0.1/callback']);
    s.status = 'succeeded';
    await waitSeconds(tester, 1);
    expect(find.text('Signed in.'), findsOneWidget);
    expect(address, findsNothing);
    final reads = s.reads;
    await waitSeconds(tester, 3);
    expect(s.reads, reads, reason: 'a finished sign-in is not read again');
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(s.cancels, 0);
  });

  appTest('ends when the Gateway no longer has the sign-in, and starts again', (
    tester,
  ) async {
    final s = await openSignInPage(tester);
    await startSignIn(tester);
    s.readError = apiError(404, 'not_found');
    await waitSeconds(tester, 1);
    expect(find.textContaining('no longer exists'), findsOneWidget);
    expect(find.widgetWithText(TextButton, 'Close'), findsOneWidget);
    expect(address, findsNothing);
    expect(answer, findsNothing);
    final reads = s.reads;
    await waitSeconds(tester, 3);
    expect(s.reads, reads);
    s.readError = null;
    await tester.tap(button('Start again'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(s.gateway.sent('POST', signInSessions), hasLength(2));
    expect(address, findsOneWidget);
    expect(find.textContaining('no longer exists'), findsNothing);
  });

  for (final (way, end)
      in <(String, void Function(SignInGateway, WidgetTester))>[
        ('a refused read', (s, _) => s.readError = apiError(403, 'forbidden')),
        (
          'the grant running out',
          (_, tester) =>
              (ProviderScope.containerOf(
                        tester.element(_dialog),
                      ).read(managementAccessProvider.notifier)
                      as GrantedProviders)
                  .runOut(),
        ),
      ]) {
    appTest('ends on $way and offers to ask for access', (tester) async {
      final s = await openSignInPage(tester);
      await startSignIn(tester);
      end(s, tester);
      await waitSeconds(tester, 1);
      expect(find.textContaining('access from the browser ended'), findsOne);
      expect(find.widgetWithText(TextButton, 'Close'), findsOneWidget);
      expect(address, findsNothing);
      final reads = s.reads;
      await waitSeconds(tester, 3);
      expect(s.reads, reads);
      expect(button('Ask for access'), findsOneWidget);
    });
  }

  appTest('says that it cannot reach the Gateway, then goes on', (
    tester,
  ) async {
    final s = await openSignInPage(tester);
    await startSignIn(tester);
    s.readError = apiError(502, 'node_error');
    await waitSeconds(tester, 1);
    expect(find.textContaining("can't be reached"), findsOneWidget);
    s.readError = null;
    await waitSeconds(tester, 1);
    expect(find.textContaining("can't be reached"), findsNothing);
    expect(address, findsOneWidget);
  });

  for (final (status, words) in [
    ('expired', 'The sign-in expired.'),
    ('cancelled', 'This sign-in was cancelled.'),
    ('failed', 'Authorization failed.'),
  ]) {
    appTest('a $status sign-in says so and can start again', (tester) async {
      final s = await openSignInPage(tester);
      await startSignIn(tester);
      s.status = status;
      await waitSeconds(tester, 1);
      expect(find.textContaining(words), findsOneWidget);
      expect(find.widgetWithText(TextButton, 'Close'), findsOneWidget);
      expect(find.text('Done'), findsNothing);
      s.status = 'pending';
      await tester.tap(button('Start again'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(address, findsOneWidget);
      expect(find.textContaining(words), findsNothing);
    });
  }

  appTest('an older read that arrives late does not undo the end', (
    tester,
  ) async {
    final s = await openSignInPage(tester);
    await startSignIn(tester);
    final hold = s.holdRead = Completer<void>();
    await waitSeconds(tester, 1); // Answers "pending", later.
    s
      ..holdRead = null
      ..status = 'succeeded';
    await waitSeconds(tester, 1);
    expect(find.text('Signed in.'), findsOneWidget);
    hold.complete();
    await tester.pumpAndSettle();
    expect(find.text('Signed in.'), findsOneWidget);
    expect(address, findsNothing);
  });

  appTest('a complaint about an answer goes when the sign-in succeeds', (
    tester,
  ) async {
    final s = await openSignInPage(tester);
    await startSignIn(tester);
    s.answerError = apiError(400, 'invalid_input', 'Paste the whole address');
    await tester.enterText(answer, 'half');
    await tester.tap(find.text('Send'));
    await tester.pump();
    expect(find.text('Paste the whole address'), findsOneWidget);
    // It stays while its question is open.
    await waitSeconds(tester, 2);
    expect(find.text('Paste the whole address'), findsOneWidget);
    s.status = 'succeeded';
    await waitSeconds(tester, 1);
    expect(find.text('Paste the whole address'), findsNothing);
    expect(find.text('Signed in.'), findsOneWidget);
  });

  appTest('unpairing closes the dialog and ends the reads', (tester) async {
    final s = await openSignInPage(tester);
    await startSignIn(tester);
    await ProviderScope.containerOf(
      tester.element(_dialog),
    ).read(connectionProvider.notifier).unpair();
    await tester.pumpAndSettle();
    expect(_dialog, findsNothing);
    final reads = s.reads;
    await waitSeconds(tester, 3);
    expect(s.reads, reads);
  });
}
