import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/router.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/activity_fixtures.dart';
import 'support/chat_fixtures.dart';
import 'support/harness.dart';
import 'support/standalone_work.dart';
import 'support/trash.dart';
import 'support/work_fixtures.dart';

Future<ProviderContainer> _open(
  WidgetTester tester,
  FakeGateway gateway,
  String location,
) => pumpApp(
  tester,
  gateway: gateway,
  width: 420,
  height: 1800,
  location: location,
  reduceMotion: true,
  overrides: [clockProvider.overrideWithValue(() => fixedNow)],
);

Finder _key(String key) => find.byKey(ValueKey(key));

Finder _in(String key, String text) =>
    find.descendant(of: _key(key), matching: find.text(text));

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

String _path(ProviderContainer container) =>
    container.read(routerProvider).routeInformationProvider.value.uri.path;

void main() {
  appTest('Settings leads to the trash, and only where there is one', (
    tester,
  ) async {
    final gateway = FakeGateway();
    FakeTrash(gateway);
    await _open(tester, gateway, '/settings');
    await _tap(tester, find.text('Trash'));
    for (final (key, text) in [
      ('trash-work-s-parser', 'Work · pirc · removed on Jan 30'),
      ('trash-pot-p-scout', 'Pot · removed on'),
      ('trash-work-s-photos', 'Work · Standalone · removed on'),
      ('trash-group-t-trip', 'Group · removed on'),
      (
        'trash-work-s-away',
        'Work · backups · Being removed. Waiting for the host studio',
      ),
      (
        'trash-work-s-kept',
        'Work · Standalone · Its host could not delete the folder',
      ),
    ]) {
      expect(
        find.descendant(
          of: _key(key),
          matching: find.textContaining(text.split(' on Jan').first),
        ),
        findsOneWidget,
        reason: key,
      );
    }
    // What is being removed cannot be brought back.
    expect(find.text('Restore'), findsNWidgets(4));
    await disposeApp(tester);

    await _open(tester, FakeGateway(), '/settings');
    expect(find.text('Trash'), findsNothing);
  });

  appTest('something comes back with the name it has now', (tester) async {
    final gateway = FakeGateway();
    final trash = FakeTrash(gateway)..restoredAs = 'Scout 2';
    await _open(tester, gateway, '/settings/trash');
    await _tap(tester, _key('trash-restore-p-scout'));
    expect(trash.changes, ['POST /api/trash/pot/p-scout/restore']);
    expect(find.text('Scout 2 is back and paused'), findsOneWidget);
    expect(_key('trash-pot-p-scout'), findsNothing);
  });

  appTest('a refusal is shown and the trash read again', (tester) async {
    final gateway = FakeGateway();
    FakeTrash(gateway).refusal = apiError(
      409,
      'project_removed',
      'Its project was removed from pirc. Add the project again first',
    );
    await _open(tester, gateway, '/settings/trash');
    final reads = gateway.sent('GET', '/api/trash').length;
    await _tap(tester, _key('trash-restore-s-parser'));
    expect(
      find.descendant(
        of: _key('trash-error'),
        matching: find.textContaining('Add the project again first'),
      ),
      findsOneWidget,
    );
    expect(gateway.sent('GET', '/api/trash'), hasLength(reads + 1));
  });

  appTest('deleting for good asks first, and about the folder of Work that '
      'has one', (tester) async {
    final gateway = FakeGateway();
    final trash = FakeTrash(gateway);
    await _open(tester, gateway, '/settings/trash');
    await _tap(tester, _key('trash-delete-t-trip'));
    expect(find.text('Delete Trip to Kyoto for good?'), findsOneWidget);
    expect(_key('work-folder-too'), findsNothing);
    await _tap(tester, find.text('Cancel'));
    expect(trash.changes, isEmpty);

    await _tap(tester, _key('trash-delete-t-trip'));
    await _tap(tester, _key('confirm-trash-delete'));
    // What was chosen for the folder is shown and can be changed.
    await _tap(tester, _key('trash-delete-s-photos'));
    expect(
      tester.widget<GroupedSwitchRow>(_key('work-folder-too')).value,
      isTrue,
    );
    await _tap(tester, _key('work-folder-too'));
    await _tap(tester, _key('confirm-trash-delete'));
    await _tap(tester, _key('trash-keep-folder-s-kept'));
    expect(trash.changes, [
      'DELETE /api/trash/group/t-trip',
      'DELETE /api/trash/work/s-photos?folder=keep',
      'DELETE /api/trash/work/s-kept?folder=keep',
    ]);
  });

  appTest('emptying says how much goes; what waits for its host stays', (
    tester,
  ) async {
    final gateway = FakeGateway();
    FakeTrash(gateway);
    await _open(tester, gateway, '/settings/trash');
    await _tap(tester, _key('trash-empty-all'));
    expect(
      find.text(
        '4 items are removed for good. This cannot be undone.\n'
        'The folder of 1 work goes too, as you chose.',
      ),
      findsOneWidget,
    );
    await _tap(tester, _key('confirm-trash-empty'));
    expect(gateway.sent('DELETE', '/api/trash'), hasLength(1));
    expect(_key('trash-work-s-away'), findsOneWidget);
    expect(_key('trash-work-s-parser'), findsNothing);
    expect(_key('trash-empty-all'), findsNothing);
  });

  appTest('an empty trash says what it is for', (tester) async {
    final gateway = FakeGateway();
    FakeTrash(gateway).items = [];
    await _open(tester, gateway, '/settings/trash');
    expect(_key('trash-empty'), findsOneWidget);
    expect(_key('trash-empty-all'), findsNothing);
  });

  appTest('deleting Work says that it can be brought back, and asks about '
      'the folder of a standalone one', (tester) async {
    final fixture = StandaloneFixture();
    withTrash(fixture.gateway);
    final deletes = <ApiRequest>[];
    for (final id in ['s-fix', 's-poem']) {
      fixture.gateway.json['DELETE /api/sessions/$id'] = (request) {
        deletes.add(request);
        fixture.sessions = [
          for (final session in fixture.sessions)
            if (session['id'] != id) session,
        ];
        return <String, Object?>{};
      };
    }
    await _open(tester, fixture.gateway, '/work');
    Future<void> delete(String title) async {
      await tester.longPress(
        find.textContaining(title, findRichText: true).first,
      );
      await tester.pumpAndSettle();
      await _tap(tester, find.text('Delete…'));
    }

    await delete('Fix the login keyboard');
    expect(
      find.text(
        'It stops at once. You can bring it back from the trash for 30 days.',
      ),
      findsOneWidget,
    );
    expect(_key('work-folder-too'), findsNothing);
    await _tap(tester, find.widgetWithText(FilledButton, 'Delete'));
    expect(find.text('Fix the login keyboard is in the trash'), findsOneWidget);

    await delete('A poem about rain');
    expect(
      tester.widget<GroupedSwitchRow>(_key('work-folder-too')).value,
      isFalse,
    );
    await _tap(tester, _key('work-folder-too'));
    await _tap(tester, find.widgetWithText(FilledButton, 'Delete'));
    expect(
      [for (final request in deletes) request.query],
      [
        <String, String>{},
        {'folder': 'remove'},
      ],
    );
  });

  appTest('deleting a pot or a group says that it can be brought back', (
    tester,
  ) async {
    final pots = HandoverFixture();
    final gateway = pots.install();
    withTrash(gateway);
    var container = await _open(tester, gateway, '/chat?open=retire:p-butler');
    await _tap(
      tester,
      find.descendant(of: _key('retire-mode'), matching: find.text('Delete')),
    );
    expect(find.textContaining('stays in the trash for 30 days'), findsOne);
    await _tap(tester, _key('retire-confirm'));
    expect(find.textContaining('stays with its new owner'), findsOneWidget);
    await tester.enterText(_key('retire-delete-name'), 'Butler');
    await tester.pump();
    await _tap(tester, _key('retire-delete-confirm'));
    expect(_path(container), '/chat');
    expect(find.text('Butler is in the trash'), findsOneWidget);
    await disposeApp(tester);

    final groups = GroupFixture();
    final other = groups.install();
    withTrash(other);
    container = await _open(
      tester,
      other,
      '/chat?open=t-mobile&side=group-info',
    );
    await _tap(tester, _key('group-delete'));
    expect(find.textContaining('with its messages from the trash'), findsOne);
    await _tap(tester, _key('confirm-delete-group'));
    expect(_path(container), '/chat');
    expect(find.text('Mobile team is in the trash'), findsOneWidget);
  });

  appTest('Activity says what was deleted, by whom and where', (tester) async {
    final fixture = ActivityFixture()..withDeletions();
    final gateway = fixture.install();
    FakeTrash(gateway);
    final container = await _open(tester, gateway, '/activity');
    for (final (id, texts) in [
      (
        'd4',
        [
          'You',
          'Moved the work “Try the new parser” to the trash',
          'On Pixel 9',
        ],
      ),
      ('d3', ['You', 'Brought back the pot “Scout”']),
      ('d2', ['You', 'Removed a group from the trash for good']),
      ('d1', ['pirc', 'Removed a work whose time in the trash was over']),
    ]) {
      for (final text in texts) {
        expect(_in('activity-$id', text), findsOneWidget, reason: text);
      }
    }
    await _tap(tester, _key('activity-kind'));
    await tester.scrollUntilVisible(
      _key('kind-filter-deletion'),
      200,
      scrollable: find
          .ancestor(of: _key('kind-filters'), matching: find.byType(Scrollable))
          .first,
    );
    await _tap(tester, _key('kind-filter-deletion'));
    expect(gateway.sent('GET', '/api/activity').last.query, {
      'kind': 'deletion',
      'includeDeletions': '1',
    });
    await _tap(tester, _key('activity-d4'));
    expect(_path(container), '/settings/trash');
  });
}
