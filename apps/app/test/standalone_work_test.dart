import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/data.dart';
import 'package:pirc_app/src/router.dart';

import 'support/first_send.dart';
import 'support/harness.dart';
import 'support/host_folders.dart';
import 'support/session_fixture.dart';
import 'support/standalone_work.dart';

final _row = find.byKey(const Key('workspace-row'));

Finder _inRow(String text) =>
    find.descendant(of: _row, matching: find.text(text));

Finder _title(String text) => find.textContaining(text, findRichText: true);

void main() {
  appTest('"+" opens standalone Work, and nothing is made before a message', (
    tester,
  ) async {
    final fixture = StandaloneFixture();
    await pumpApp(
      tester,
      gateway: fixture.gateway,
      width: 420,
      location: '/work',
    );
    await tester.tap(find.byTooltip('New conversation'));
    await tester.pumpAndSettle();
    // The newest standalone Work is on studio.
    expect(_inRow('Standalone'), findsOneWidget);
    expect(_inRow('studio'), findsOneWidget);
    expect(find.textContaining('No project needed'), findsOneWidget);

    await tester.enterText(newConversationField, 'Write a poem');
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(fixture.sentTo, isEmpty);

    await tester.tap(find.byTooltip('New conversation'));
    await tester.pumpAndSettle();
    expect(find.text('Write a poem'), findsOneWidget);
    await sendDraft(tester);
    expect(fixture.sentTo, ['studio:standalone-work']);
  });

  appTest('another host or a project is a tap away, for this one only', (
    tester,
  ) async {
    final fixture = StandaloneFixture();
    await pumpApp(
      tester,
      gateway: fixture.gateway,
      width: 420,
      location: '/work?open=new',
    );
    await tester.tap(_row);
    await tester.pumpAndSettle();
    final sheet = find.byKey(const ValueKey<String>('workspace-sheet'));
    expect(
      find.descendant(of: sheet, matching: find.text('Standalone')),
      findsOneWidget,
    );
    await tester.tap(
      find.descendant(of: sheet, matching: find.text('laptop')).first,
    );
    await tester.pumpAndSettle();
    expect(_inRow('laptop'), findsOneWidget);
    expect(_inRow('Standalone'), findsOneWidget);

    await pickWorkspace(tester);
    expect(_inRow('pirc'), findsOneWidget);
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('New conversation'));
    await tester.pumpAndSettle();
    expect(_inRow('Standalone'), findsOneWidget);
    expect(_inRow('studio'), findsOneWidget);
  });

  appTest('a host that goes offline does not move the message', (tester) async {
    final fixture = StandaloneFixture();
    final container = await pumpApp(
      tester,
      gateway: fixture.gateway,
      width: 420,
      location: '/work?open=new',
    );
    expect(_inRow('studio'), findsOneWidget);
    fixture.online = ['laptop'];
    container.invalidate(nodesProvider);
    await tester.pumpAndSettle();
    expect(_inRow('studio'), findsOneWidget);

    // A new one starts where one can.
    container.read(routerProvider).go('/work');
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('New conversation'));
    await tester.pumpAndSettle();
    expect(_inRow('laptop'), findsOneWidget);
  });

  appTest('"+" inside a project makes one of that project', (tester) async {
    final fixture = StandaloneFixture();
    await pumpApp(
      tester,
      gateway: fixture.gateway,
      width: 420,
      location: '/work?open=project:laptop:pirc',
    );
    await tester.tap(find.byTooltip('New conversation'));
    await tester.pumpAndSettle();
    expect(_inRow('pirc'), findsOneWidget);
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(_title('Fix the login keyboard'), findsOneWidget);
    expect(_title('A poem about rain'), findsNothing);

    await tester.tap(find.byTooltip('New conversation'));
    await tester.pumpAndSettle();
    await sendDraft(tester, 'Fix it');
    expect(fixture.sentTo, ['laptop:pirc']);
  });

  appTest('the address of a project\'s new conversation keeps the project', (
    tester,
  ) async {
    await pumpApp(
      tester,
      gateway: StandaloneFixture().gateway,
      width: 420,
      location: '/work?open=new&from=project:laptop:pirc',
    );
    expect(_inRow('pirc'), findsOneWidget);
  });

  appTest('without standalone Work a project is chosen, as before', (
    tester,
  ) async {
    final fixture = StandaloneFixture()
      ..workspaces = [
        {'id': 'laptop:pirc', 'hostId': 'laptop', 'displayName': 'pirc'},
      ];
    await pumpApp(
      tester,
      gateway: fixture.gateway,
      width: 420,
      location: '/work',
    );
    await tester.tap(find.byTooltip('New conversation'));
    await tester.pumpAndSettle();
    expect(_inRow('Choose a project'), findsOneWidget);
    await pickWorkspace(tester);
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('New conversation'));
    await tester.pumpAndSettle();
    expect(_inRow('pirc'), findsOneWidget);
  });

  appTest('standalone Work of every host is one group above the projects', (
    tester,
  ) async {
    await pumpApp(
      tester,
      gateway: StandaloneFixture().gateway,
      width: 420,
      location: '/work',
      height: 900,
    );
    double top(String text) => tester.getTopLeft(_title(text)).dy;
    expect(find.text('Standalone'), findsOneWidget);
    expect(top('Standalone'), lessThan(top('A poem about rain')));
    expect(
      top('A poem about rain'),
      lessThan(top('Rename the holiday photos')),
    );
    expect(top('Rename the holiday photos'), lessThan(top('pirc')));
    // It has no page of its own.
    await tester.tap(find.text('Standalone'));
    await tester.pumpAndSettle();
    expect(_title('A poem about rain'), findsOneWidget);
  });

  group('a conversation', () {
    late FixtureSession session;
    late FakeGateway gateway;
    var grants = <Map<String, Object?>>[];

    Future<void> open(WidgetTester tester) async {
      session = FixtureSession('joined-mid-stream.json');
      gateway = session.install();
      gateway.capabilities = capabilitiesJson();
      final workspace = (session.snapshot['session']! as Map)['workspaceId'];
      gateway.json['GET /api/workspaces'] = (_) => {
        'workspaces': [
          {...standaloneJson('laptop'), 'id': workspace},
          {'id': 'laptop:pirc', 'hostId': 'laptop', 'displayName': 'pirc'},
        ],
      };
      gateway.json['GET /api/sessions/${session.id}/grants'] = (_) => {
        'grantsEnabled': true,
        'effectiveAccess': {'grants': grants},
      };
    }

    Future<void> pump(WidgetTester tester) => pumpApp(
      tester,
      gateway: gateway,
      width: 420,
      height: 900,
      location: '/work?open=${session.id}',
    );

    appTest('says that it sees only its folder and leads to adding one', (
      tester,
    ) async {
      grants = [];
      await open(tester);
      await pump(tester);
      await tester.tap(find.text('Only its own folder'));
      await tester.pumpAndSettle();
      expect(find.textContaining('only in a folder of its own'), findsOne);
      expect(find.text('Switch host…'), findsNothing);
    });

    appTest('counts the folders that were added', (tester) async {
      grants = [
        {'grantId': 'g1', 'path': '/home/me/photos', 'effective': 'read'},
        {'grantId': 'g2', 'path': '/home/me/private', 'effective': 'deny'},
      ];
      await open(tester);
      await pump(tester);
      expect(find.text('Its own folder and 1 more'), findsOneWidget);
    });

    appTest('a removed folder is made again only when asked', (tester) async {
      grants = [];
      await open(tester);
      session.snapshot['workFolderMissing'] = '~/pirc/work/2027-01-02-1a2b3c4d';
      final path = '/api/sessions/${session.id}/work-folder';
      var there = false;
      gateway.json['POST $path'] = (_) {
        if (!there) {
          return apiError(409, 'work_place_missing', 'The place is not there');
        }
        session.snapshot.remove('workFolderMissing');
        return {'path': '~/pirc/work/2027-01-02-1a2b3c4d'};
      };
      await pump(tester);
      final notice = find.byKey(const ValueKey('work-folder-missing'));
      expect(notice, findsOneWidget);
      expect(find.textContaining('2027-01-02-1a2b3c4d'), findsOneWidget);
      expect(gateway.sent('POST', path), isEmpty);

      await tester.tap(find.text('Make it again, empty'));
      await tester.pumpAndSettle();
      expect(find.textContaining('The place is not there'), findsOneWidget);
      expect(notice, findsOneWidget);
      there = true;
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Make it again, empty'));
      await tester.pumpAndSettle();
      expect(notice, findsNothing);
    });
  });

  group('the place of new folders', () {
    Future<StandaloneFixture> open(
      WidgetTester tester, [
      void Function(StandaloneFixture)? set,
    ]) async {
      final fixture = StandaloneFixture();
      FakeHostFolders(fixture.gateway);
      set?.call(fixture);
      await pumpApp(
        tester,
        gateway: fixture.gateway,
        location: '/settings/general',
        width: 420,
        height: 900,
      );
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('work-place-section')),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      return fixture;
    }

    Future<void> tap(WidgetTester tester, String key) async {
      await tester.ensureVisible(find.byKey(ValueKey(key)));
      await tester.tap(find.byKey(ValueKey(key)));
      await tester.pumpAndSettle();
    }

    appTest('is set for each host and goes back to the usual one', (
      tester,
    ) async {
      final fixture = await open(tester);
      expect(find.text('~/pirc/work'), findsNWidgets(2));
      await tap(tester, 'work-place-laptop');
      await tester.enterText(
        find.byKey(const ValueKey('work-place-path')),
        '~/code',
      );
      await tester.pumpAndSettle();
      await tap(tester, 'work-place-save');
      expect(fixture.places, {'laptop': '~/code'});
      expect(find.text('~/code'), findsOneWidget);

      await tap(tester, 'work-place-laptop');
      await tap(tester, 'work-place-usual');
      await tap(tester, 'work-place-save');
      expect(fixture.places, isEmpty);
      expect(find.text('~/pirc/work'), findsNWidgets(2));
    });

    appTest('a refused one stays in the form with the reason', (tester) async {
      final fixture = await open(
        tester,
        (f) => f.refusal = apiError(400, 'folder_too_wide', 'Too wide'),
      );
      await tap(tester, 'work-place-studio');
      await tester.enterText(
        find.byKey(const ValueKey('work-place-path')),
        '/',
      );
      await tester.pumpAndSettle();
      await tap(tester, 'work-place-save');
      expect(find.byKey(const ValueKey('work-place-error')), findsOneWidget);
      expect(fixture.places, isEmpty);
    });

    appTest('says when it is not there, and when the host is offline', (
      tester,
    ) async {
      await open(tester, (f) {
        f.places['laptop'] = '/mnt/disk/work';
        f.missing.add('laptop');
        f.online = ['laptop'];
      });
      expect(find.textContaining('This folder is not there'), findsOneWidget);
      expect(find.text('Shown when the host is online'), findsOneWidget);
    });
  });
}
