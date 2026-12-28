import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/harness.dart';
import 'support/project_notes_fixtures.dart';

Future<FakeGateway> _open(
  WidgetTester tester, {
  String state = 'active',
  String location = projectLocation,
  bool offered = true,
  bool shared = false,
}) async {
  final gateway = ProjectNotesFixture(
    state: state,
    shared: shared,
  ).install(offered: offered);
  await pumpApp(tester, gateway: gateway, location: location);
  return gateway;
}

Object? _body(FakeGateway gateway, String action) =>
    gateway.sent('POST', '$projectPath/$action').single.json;

void main() {
  appTest('the memory page lists repositories with notes', (tester) async {
    await _open(tester, location: '/settings/memory');
    expect(find.text('pirc on laptop'), findsOneWidget);
    expect(find.text('2 notes'), findsOneWidget);
    await tester.tap(find.text('pirc on laptop'));
    await tester.pumpAndSettle();
    expect(find.text('Repository state is kept in SQLite.'), findsOneWidget);
  });

  appTest('an older Gateway shows no project notes', (tester) async {
    final gateway = await _open(
      tester,
      location: '/settings/memory',
      offered: false,
    );
    expect(find.text('Project notes'), findsNothing);
    expect(gateway.sent('GET', '/api/memory/projects'), isEmpty);
  });

  appTest('one note is removed, or all after confirming', (tester) async {
    final gateway = await _open(tester);
    expect(find.text('Replaced by a newer note'), findsOneWidget);
    expect(find.text('The exchange is too large'), findsOneWidget);
    expect(find.textContaining('12 notes are left out'), findsOneWidget);
    await tester.tap(find.text('Forget').first);
    await tester.pumpAndSettle();
    expect(_body(gateway, 'forget'), {'id': 'a1'});
    await tester.tap(find.byKey(const ValueKey('project-notes-remove-all')));
    await tester.pumpAndSettle();
    expect(gateway.sent('POST', '$projectPath/clear'), isEmpty);
    await tester.tap(find.text('Forget all notes').last);
    await tester.pumpAndSettle();
    expect(gateway.sent('POST', '$projectPath/clear'), hasLength(1));
  });

  for (final from in ['node', 'gateway']) {
    appTest('a restored Node starts again from the $from copy', (tester) async {
      final gateway = await _open(tester, state: 'rolled_back');
      expect(find.text('Forget'), findsNothing);
      await tester.tap(find.byKey(ValueKey('project-notes-from-$from')));
      await tester.pumpAndSettle();
      expect(gateway.sent('POST', '$projectPath/restore'), isEmpty);
      await tester.tap(find.text('Start'));
      await tester.pumpAndSettle();
      expect(_body(gateway, 'restore'), {'from': from});
    });
  }

  appTest('a shared repository starts only from the Gateway copy', (
    tester,
  ) async {
    await _open(tester, state: 'rolled_back', shared: true);
    expect(find.byKey(const ValueKey('project-notes-from-node')), findsNothing);
    expect(
      find.byKey(const ValueKey('project-notes-from-gateway')),
      findsOneWidget,
    );
    expect(
      find.text('Other people also have notes in this repository.'),
      findsOneWidget,
    );
  });

  appTest('with the Node offline the notes are only read', (tester) async {
    await _open(tester, state: 'node_offline');
    expect(find.text('Deploys run on Fridays.'), findsOneWidget);
    expect(find.text('Forget'), findsNothing);
    expect(
      find.byKey(const ValueKey('project-notes-remove-all')),
      findsNothing,
    );
  });
}
