import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/work/project_screen.dart';

import 'support/harness.dart';
import 'support/project_removal.dart';

Future<void> _ask(
  WidgetTester tester,
  RemovalFixture fixture, {
  double width = 1300,
}) async {
  await pumpApp(
    tester,
    gateway: fixture.gateway,
    location: '/work?open=project:laptop:pirc',
    width: width,
  );
  await tester.pumpAndSettle();
  await tester.tap(find.byTooltip('More actions').last);
  await tester.pumpAndSettle();
  await tester.tap(find.text('Remove project…'));
  await tester.pumpAndSettle();
}

Future<void> _confirm(WidgetTester tester) async {
  await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
  await tester.pumpAndSettle();
}

/// Removing a project frees its place on the host.
void main() {
  appTest('the question says what stays and that a place becomes free', (
    tester,
  ) async {
    final fixture = RemovalFixture();
    await _ask(tester, fixture);
    expect(
      find.textContaining('no longer takes one of the host\'s places'),
      findsOneWidget,
    );
    expect(
      find.textContaining('files and conversations stay on the host'),
      findsOneWidget,
    );
    await _confirm(tester);
    expect(fixture.asked, 1);
    expect(find.byType(ProjectScreen), findsNothing);
    expect(find.textContaining('Waiting for the host'), findsNothing);
  });

  appTest('an older Gateway promises no place', (tester) async {
    await _ask(tester, RemovalFixture(frees: false));
    expect(find.textContaining('places for projects'), findsNothing);
    expect(find.textContaining('It leaves your lists'), findsOneWidget);
  });

  for (final (code, words) in [
    ('workspace_conversation_running', 'A conversation is still running.'),
    ('workspace_terminal_running', 'A terminal is still open.'),
    ('workspace_command_running', 'A command is still running.'),
    ('workspace_changing', 'A conversation is being moved.'),
    ('workspace_configured', 'It is named in PIRC_WORKSPACES.'),
  ]) {
    appTest('$code is said in its own sentence and can be tried again', (
      tester,
    ) async {
      final fixture = RemovalFixture()
        ..answer = () => apiError(409, code, words);
      await _ask(tester, fixture);
      await _confirm(tester);
      expect(find.text(words), findsOneWidget);
      expect(find.byType(ProjectScreen), findsOneWidget);
      fixture.answer = () => reply(204);
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      await _confirm(tester);
      expect(fixture.asked, 2);
      expect(find.byType(ProjectScreen), findsNothing);
    });
  }

  appTest('a host that is away is waited for, in words and in the drawer', (
    tester,
  ) async {
    final fixture = RemovalFixture()..away();
    await _ask(tester, fixture, width: 375);
    await _confirm(tester);
    expect(
      find.text('Removed. Waiting for the host to free its place.'),
      findsOneWidget,
    );
    expect(find.byType(ProjectScreen), findsNothing);
    expect(find.text('pirc'), findsNothing);
    await tester.tap(find.byTooltip('Open the menu'));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('host-laptop')),
        matching: find.text(
          'Waiting for the host to put away 1 removed project',
        ),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('host-studio')),
        matching: find.textContaining('Waiting for the host'),
      ),
      findsNothing,
    );
  });
}
