import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/activity/activity_data.dart';
import 'package:pirc_app/src/activity/pov_screen.dart';
import 'package:pirc_app/src/back_resolver.dart';
import 'package:pirc_app/src/calendar/calendar_detail.dart';
import 'package:pirc_app/src/chat/chat_data.dart';
import 'package:pirc_app/src/chat/pot_profile_screen.dart';
import 'package:pirc_app/src/chat/pot_settings_screen.dart';
import 'package:pirc_app/src/connection/connection.dart';
import 'package:pirc_app/src/shell/app_drawer.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/router.dart';
import 'package:pirc_app/src/work/panels/files_panel.dart';
import 'package:pirc_app/src/work/panels/panel_container.dart';
import 'package:pirc_app/src/work/project_screen.dart';
import 'package:pirc_app/src/work/work_conversation.dart';
import 'package:pirc_app/src/work/work_side.dart';
import 'package:pirc_client/pirc_client.dart';

import 'support/activity_fixtures.dart';
import 'support/chat_fixtures.dart';
import 'support/harness.dart';
import 'support/session_fixture.dart';
import 'support/work_fixtures.dart';

Uri _location(ProviderContainer container) =>
    container.read(routerProvider).routeInformationProvider.value.uri;

Future<void> _back(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await tester.pumpAndSettle();
}

final _binding = {
  'version': 1,
  'membership': {'revision': 3, 'legacyWorkspaceId': 'm3air:notes'},
  'execution': {
    'generation': 7,
    'workspaceId': 'm3air:notes',
    'nodeId': null,
    'modeId': 'default',
  },
};

Map<String, Object?> _filesRoot(int extraFiles) => {
  'path': '',
  'entries': [
    {'name': 'lib', 'kind': 'dir'},
    {'name': 'README.md', 'kind': 'file', 'size': 12},
    for (var i = 0; i < extraFiles; i++)
      {'name': 'note-$i.txt', 'kind': 'file', 'size': 12},
  ],
  'truncated': false,
};

FakeGateway _sessionGateway({
  bool composer = false,
  bool budget = false,
  int extraFiles = 0,
}) {
  final session = FixtureSession('joined-mid-stream.json');
  if (composer) {
    (session.snapshot['session']! as Map)['binding'] = _binding;
    session.snapshot['agent'] = {
      'model': {'provider': 'anthropic', 'id': 'opus'},
      'thinkingLevel': 'medium',
    };
  }
  final gateway = session.install();
  gateway.json['GET /api/models'] = (_) => {
    'models': [
      {
        'provider': 'anthropic',
        'id': 'opus',
        'name': 'Opus',
        'reasoning': true,
        'thinkingLevels': ['low', 'medium', 'high', 'max'],
      },
    ],
  };
  gateway.json['GET /api/workspaces'] = (_) => {
    'workspaces': [
      {
        'id': 'm3air:notes',
        'hostId': 'h',
        'displayName': 'notes',
        'mode': 'default',
        'kind': 'directory',
      },
    ],
  };
  gateway.json['GET /api/modes'] = (_) => {
    'modes': [
      {'id': 'default', 'label': 'Notes', 'project_config': false},
    ],
  };
  gateway.json['GET /api/pots'] = (_) => {
    'pots': [
      {
        'id': 'p-butler',
        'state': 'active',
        'profile': {'name': 'Butler', 'avatarColor': 1},
        'contextTrust': 'clean',
      },
    ],
  };
  gateway.json['GET /api/threads'] = (_) => {'threads': <Object?>[]};
  gateway.json['GET /api/activity'] = (_) => {'activity': <Object?>[]};
  if (budget) {
    gateway.json['GET /api/budget-requests/b1'] = (_) => {
      'budgetRequest': {
        'id': 'b1',
        'potId': 'p-butler',
        'window': 'month',
        'amountMicros': 10000000,
        'reason': 'Two more runs',
        'state': 'pending',
        'createdAt': at(10, 50),
      },
    };
  }
  gateway.routes.add((request) {
    const base = '/api/sessions/s2';
    if (request.path == '$base/files') {
      if (request.query['path'] == 'lib') {
        return reply(200, {
          'path': 'lib',
          'entries': [
            {'name': 'main.dart', 'kind': 'file', 'size': 20},
            for (var i = 0; i < extraFiles; i++)
              {'name': 'lib-$i.txt', 'kind': 'file', 'size': 20},
          ],
          'truncated': false,
        });
      }
      return reply(200, _filesRoot(extraFiles));
    }
    if (request.path == '$base/files/content') {
      return reply(200, {
        'path': request.query['path'],
        'size': 20,
        'binary': false,
        'truncated': false,
        'content': 'void main() {}',
      });
    }
    return null;
  });
  return gateway;
}

class _RetryGateway extends FakeGateway {
  Completer<ApiResponse>? nextCapabilities;

  @override
  Future<ApiResponse> answer(ApiRequest request) async {
    if (request.method == 'GET' &&
        request.path == '/api/capabilities' &&
        nextCapabilities != null) {
      requests.add(request);
      final pending = nextCapabilities!;
      nextCapabilities = null;
      return pending.future;
    }
    return super.answer(request);
  }
}

Future<ProviderContainer> pumpSession(
  WidgetTester tester, {
  String location = '/work?open=s2',
  double width = 1300,
  bool composer = false,
  bool budget = false,
  int extraFiles = 0,
}) => pumpApp(
  tester,
  gateway: _sessionGateway(
    composer: composer,
    budget: budget,
    extraFiles: extraFiles,
  ),
  width: width,
  location: location,
  overrides: [clockProvider.overrideWithValue(() => fixedNow)],
);

void main() {
  group('resolveBackLocation', () {
    String? back(AppTab tab, String location, {String? handoverPot}) =>
        resolveBackLocation(
          tab: tab,
          location: Uri.parse(location),
          handoverFromPot: (_) => handoverPot,
        );

    test('nothing open has no tab destination', () {
      for (final tab in AppTab.values) {
        expect(back(tab, tab.path), isNull, reason: tab.name);
      }
    });

    test('work keeps from: side closes first, then the source project', () {
      expect(
        back(
          AppTab.work,
          '/work?open=s2&side=panel:files&from=project:m3air:notes',
        ),
        workLocation('s2', from: 'project:m3air:notes'),
      );
      expect(
        back(AppTab.work, '/work?open=s2&from=project:m3air:notes'),
        workLocation('project:m3air:notes'),
      );
      expect(back(AppTab.work, '/work?open=s2'), '/work');
      expect(back(AppTab.work, '/work?open=s2&from='), '/work');
    });

    test('chat keeps profile, settings, handover, retire and list steps', () {
      expect(
        back(AppTab.chat, '/chat?open=pot:p1&side=profile'),
        chatLocation('pot:p1'),
      );
      expect(
        back(AppTab.chat, '/chat?open=t1&side=group-info'),
        chatLocation('t1'),
      );
      expect(
        back(AppTab.chat, '/chat?open=settings:p1'),
        potProfileLocation('p1'),
      );
      expect(
        back(AppTab.chat, '/chat?open=handover-new:p1'),
        potProfileLocation('p1'),
      );
      expect(
        back(AppTab.chat, '/chat?open=handover:h1', handoverPot: 'p1'),
        potProfileLocation('p1'),
      );
      expect(back(AppTab.chat, '/chat?open=handover:h1'), '/chat');
      expect(
        back(AppTab.chat, '/chat?open=retire:p1'),
        potSettingsLocation('p1'),
      );
      expect(back(AppTab.chat, '/chat?open=new-pot'), '/chat');
      expect(back(AppTab.chat, '/chat?open=new-group'), '/chat');
      expect(back(AppTab.chat, '/chat?open=pot:p1'), '/chat');
      expect(back(AppTab.chat, '/chat?open=t1'), '/chat');
    });

    test('activity keeps filters, point of view, thread and work steps', () {
      expect(
        back(AppTab.activity, '/activity?open=pov:p1'),
        activityLocation(potId: 'p1'),
      );
      expect(
        back(AppTab.activity, '/activity?open=pov:p1&kind=dm'),
        activityLocation(potId: 'p1', kind: 'dm'),
      );
      expect(
        back(AppTab.activity, '/activity?open=pov:p1&thread=t1'),
        povLocation('p1'),
      );
      expect(
        back(AppTab.activity, '/activity?open=pov:p1&work=w1'),
        povLocation('p1'),
      );
      expect(
        back(AppTab.activity, '/activity?open=pov:p1&pot=other'),
        activityLocation(potId: 'p1'),
      );
    });

    test('calendar detail goes back to the calendar list', () {
      expect(back(AppTab.calendar, '/calendar?open=event:e1'), '/calendar');
    });
  });

  group('system Back', () {
    appTest('project source: conversation, project, then Work list', (
      tester,
    ) async {
      final container = await pumpApp(
        tester,
        gateway: _sessionGateway(),
        width: 375,
        location: '/work?open=s2&from=project%3Am3air%3Anotes',
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
      );
      expect(find.byType(WorkConversation), findsOneWidget);
      await _back(tester);
      expect(_location(container).queryParameters, {
        'open': 'project:m3air:notes',
      });
      expect(find.byType(ProjectScreen), findsOneWidget);
      await _back(tester);
      expect(_location(container).toString(), '/work');
      expect(find.byType(ProjectScreen), findsNothing);
    });

    appTest('open A to open B and open to null use the current item', (
      tester,
    ) async {
      final fixture = PotProfileFixture();
      final gateway = fixture.install();
      final container = await pumpApp(
        tester,
        gateway: gateway,
        width: 375,
        height: 2400,
        location: '/chat?open=settings:p-butler',
        reduceMotion: true,
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
      );
      expect(find.byType(PotSettingsScreen), findsOneWidget);
      // A -> profile.
      await _back(tester);
      expect(_location(container).queryParameters, {
        'open': 'pot:p-butler',
        'side': 'profile',
      });
      expect(find.byType(PotProfileScreen), findsOneWidget);
      // Open B replaces open A without passing through the list.
      container.read(routerProvider).go('/chat?open=handover-new:p-butler');
      await tester.pumpAndSettle();
      await _back(tester);
      expect(_location(container).queryParameters, {
        'open': 'pot:p-butler',
        'side': 'profile',
      });
      expect(find.byType(PotProfileScreen), findsOneWidget);
      // Retire goes back to settings, not the profile or list.
      container.read(routerProvider).go('/chat?open=retire:p-butler');
      await tester.pumpAndSettle();
      await _back(tester);
      expect(_location(container).queryParameters, {
        'open': 'settings:p-butler',
      });
      // open -> null leaves Back with no tab destination.
      container.read(routerProvider).go('/chat');
      await tester.pumpAndSettle();
      await _back(tester);
      expect(_location(container).toString(), '/chat');
      expect(find.byType(PotProfileScreen), findsNothing);
      expect(find.byType(PotSettingsScreen), findsNothing);
    });

    appTest('a handover card returns to its source pot profile', (
      tester,
    ) async {
      final fixture = HandoverFixture();
      final gateway = fixture.install();
      final container = await pumpApp(
        tester,
        gateway: gateway,
        width: 375,
        height: 2400,
        location: '/chat?open=handover:h1',
        reduceMotion: true,
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
      );
      await _back(tester);
      expect(_location(container).queryParameters, {
        'open': 'pot:p-butler',
        'side': 'profile',
      });
    });

    appTest('a delayed handover still returns to its source pot profile', (
      tester,
    ) async {
      final fixture = HandoverFixture();
      final gateway = fixture.install();
      final pending = Completer<ApiResponse>();
      gateway.json.remove('GET /api/handovers/h1');
      gateway.routes.insert(0, (request) {
        if (request.method == 'GET' && request.path == '/api/handovers/h1') {
          return pending.future;
        }
        return null;
      });
      final container = await pumpApp(
        tester,
        gateway: gateway,
        width: 375,
        height: 2400,
        location: '/chat?open=handover:h1',
        reduceMotion: true,
        settle: false,
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
      );
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(_location(container).queryParameters, {'open': 'handover:h1'});

      pending.complete(reply(200, {'handover': fixture.handover}));
      await tester.pumpAndSettle();
      await _back(tester);
      expect(_location(container).queryParameters, {
        'open': 'pot:p-butler',
        'side': 'profile',
      });
      expect(find.byType(PotProfileScreen), findsOneWidget);
    });

    appTest('activity thread, point of view and filtered list', (tester) async {
      final fixture = ActivityFixture();
      final gateway = fixture.install();
      final container = await pumpApp(
        tester,
        gateway: gateway,
        width: 375,
        height: 2400,
        location:
            '/activity?pot=p-tester&open=pov%3Ap-tester&thread=t-dm&kind=dm',
        reduceMotion: true,
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
      );
      expect(find.byType(PovThreadScreen), findsOneWidget);
      await _back(tester);
      expect(
        _location(container).toString(),
        '/activity?pot=p-tester&open=pov%3Ap-tester',
      );
      // The point of view returns to the list filtered to the pot.
      await _back(tester);
      expect(_location(container).toString(), '/activity?pot=p-tester');
    });

    appTest('calendar detail closes to the calendar list', (tester) async {
      final g = FakeGateway();
      g.json['GET /api/calendar'] = (_) => {
        'items': [
          {
            'id': 'event:e1:2026-11-25T14:00',
            'type': 'event',
            'sourceId': 'e1',
            'title': 'Dentist',
            'startAt': DateTime(2026, 11, 25, 14).millisecondsSinceEpoch,
            'endAt': DateTime(2026, 11, 25, 15).millisecondsSinceEpoch,
            'allDay': false,
            'timezone': '+08:00',
            'revision': 1,
            'originalStart': '2026-11-25T14:00',
            'event': {
              'id': 'e1',
              'title': 'Dentist',
              'start': '2026-11-25T14:00',
              'end': '2026-11-25T15:00',
              'timezone': '+08:00',
              'allDay': false,
            },
          },
        ],
        'nextCursor': null,
      };
      final container = await pumpApp(
        tester,
        gateway: g,
        width: 375,
        location: '/calendar?open=event%3Ae1%3A2026-11-25T14%3A00',
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
      );
      expect(find.byType(CalendarDetail), findsOneWidget);
      await _back(tester);
      expect(_location(container).toString(), '/calendar');
      expect(find.byType(CalendarDetail), findsNothing);
    });
  });

  group('back layering', () {
    appTest('drawer closes alone over an open panel and conversation', (
      tester,
    ) async {
      final container = await pumpApp(
        tester,
        gateway: _sessionGateway(),
        width: 1300,
        location: '/work?open=s2&side=panel:files&from=project%3Am3air%3Anotes',
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
      );
      await tester.tap(find.byTooltip('Open the menu'));
      await tester.pumpAndSettle();
      expect(container.read(drawerOpenProvider), isTrue);

      await _back(tester);
      expect(container.read(drawerOpenProvider), isFalse);
      expect(find.text('Hosts'), findsNothing);
      expect(_location(container).queryParameters, {
        'open': 's2',
        'side': 'panel:files',
        'from': 'project:m3air:notes',
      });
      expect(find.byType(PanelContainer), findsOneWidget);
      expect(find.byType(WorkConversation), findsOneWidget);

      // The panel closes next, keeping from so the next Back is the project.
      await _back(tester);
      expect(_location(container).queryParameters, {
        'open': 's2',
        'from': 'project:m3air:notes',
      });
      expect(find.byType(PanelContainer), findsNothing);
      expect(find.byType(WorkConversation), findsOneWidget);

      await _back(tester);
      expect(_location(container).queryParameters, {
        'open': 'project:m3air:notes',
      });
      expect(find.byType(ProjectScreen), findsOneWidget);
    });

    appTest(
      'files: a nested menu closes first, then the file path, then panel',
      (tester) async {
        final container = await pumpSession(
          tester,
          location: '/work?open=s2&side=panel:files',
        );
        await tester.tap(find.text('lib'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('main.dart'));
        await tester.pumpAndSettle();
        expect(find.text('void main() {}'), findsOneWidget);

        await tester.tap(find.byTooltip('More'));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('pirc-select-menu')), findsOneWidget);
        await _back(tester);
        expect(find.byKey(const ValueKey('pirc-select-menu')), findsNothing);
        expect(find.text('void main() {}'), findsOneWidget);

        await _back(tester);
        expect(find.text('void main() {}'), findsNothing);
        expect(find.text('main.dart'), findsOneWidget);
        expect(find.byType(PanelContainer), findsOneWidget);

        await _back(tester);
        expect(find.text('README.md'), findsOneWidget);
        expect(find.byType(PanelContainer), findsOneWidget);

        await _back(tester);
        expect(find.byType(PanelContainer), findsNothing);
        expect(find.byType(WorkConversation), findsOneWidget);
        expect(_location(container).queryParameters, {'open': 's2'});
      },
    );

    appTest('a hidden branch and a pushed route do not lose a files path', (
      tester,
    ) async {
      final container = await pumpSession(
        tester,
        location: '/work?open=s2&side=panel:files',
      );
      await tester.tap(find.text('lib'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('main.dart'));
      await tester.pumpAndSettle();
      expect(find.text('void main() {}'), findsOneWidget);

      // Hide the Work branch with its file open, then press Back on Chat.
      await tester.tap(find.text('Chat'));
      await tester.pumpAndSettle();
      expect(_location(container).path, '/chat');
      await _back(tester);
      expect(_location(container).path, '/chat');
      await tester.tap(find.text('Work'));
      await tester.pumpAndSettle();
      expect(find.byType(FilesPanel), findsOneWidget);
      expect(find.text('void main() {}'), findsOneWidget);

      // Push Settings above the shell; Back pops Settings, not the path.
      await tester.tap(find.byTooltip('Open the menu'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      expect(find.text('General'), findsOneWidget);
      await _back(tester);
      expect(find.text('General'), findsNothing);
      expect(find.text('void main() {}'), findsOneWidget);

      // The panel still steps out normally afterwards.
      await _back(tester);
      expect(find.text('main.dart'), findsOneWidget);
      expect(find.byType(PanelContainer), findsOneWidget);
    });

    appTest(
      'files: a pushed route keeps the listing scroll and the listener returns',
      (tester) async {
        final container = await pumpSession(
          tester,
          location: '/work?open=s2&side=panel:files',
          extraFiles: 40,
        );
        await tester.tap(find.text('lib'));
        await tester.pumpAndSettle();
        final listing = find.descendant(
          of: find.byType(FilesPanel),
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is Scrollable &&
                widget.axisDirection == AxisDirection.down,
          ),
        );
        expect(listing, findsOneWidget);
        await tester.drag(listing, const Offset(0, -300));
        await tester.pumpAndSettle();
        final before = tester.state<ScrollableState>(listing).position.pixels;
        expect(before, greaterThan(0));

        await tester.tap(find.byTooltip('Open the menu'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Settings'));
        await tester.pumpAndSettle();
        expect(find.text('General'), findsOneWidget);
        await _back(tester);
        expect(find.text('General'), findsNothing);
        expect(find.byType(FilesPanel), findsOneWidget);
        expect(
          tester.state<ScrollableState>(listing).position.pixels,
          before,
          reason: 'a route above the shell must not remount the listing',
        );

        // The listener is active again after the pushed route returns: Back
        // leaves the folder for the root listing instead of closing the panel.
        await _back(tester);
        expect(find.text('README.md'), findsOneWidget);
        expect(find.text('lib-0.txt'), findsNothing);
        expect(find.byType(PanelContainer), findsOneWidget);
        expect(_location(container).queryParameters, {
          'open': 's2',
          'side': 'panel:files',
        });
      },
    );

    appTest('a decision query clears once; Back closes the sheet first', (
      tester,
    ) async {
      final container = await pumpSession(
        tester,
        width: 1300,
        location: '/work?open=s2&side=panel:files&budget=b1',
        budget: true,
      );
      expect(_location(container).queryParameters, {
        'open': 's2',
        'side': 'panel:files',
      });
      expect(find.text('Butler asks for more budget'), findsOneWidget);

      await _back(tester);
      expect(find.text('Butler asks for more budget'), findsNothing);
      expect(_location(container).queryParameters, {
        'open': 's2',
        'side': 'panel:files',
      });
      expect(find.byType(PanelContainer), findsOneWidget);
      expect(find.byType(FilesPanel), findsOneWidget);

      // A rebuild does not reopen the one-time query's sheet.
      tester.view.physicalSize = const Size(1000, 900);
      tester.view.devicePixelRatio = 1;
      await tester.pumpAndSettle();
      expect(find.text('Butler asks for more budget'), findsNothing);

      await _back(tester);
      expect(_location(container).queryParameters, {'open': 's2'});
      expect(find.byType(PanelContainer), findsNothing);
    });

    appTest('Back clears the composer focus before closing the work item', (
      tester,
    ) async {
      final container = await pumpSession(tester, width: 375, composer: true);
      final field = find.byKey(const Key('composer-field'));
      await tester.tap(field);
      await tester.pump();
      await tester.enterText(field, 'Keep this draft');
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pump();
      expect(hasEditableFocus(), isTrue);

      // The keyboard is up: Back closes it first.
      await _back(tester);
      tester.view.viewInsets = FakeViewPadding.zero;
      await tester.pumpAndSettle();
      expect(hasEditableFocus(), isFalse);
      expect(_location(container).toString(), '/work?open=s2');
      expect(find.byType(WorkConversation), findsOneWidget);
      expect(
        tester.widget<TextField>(field).controller!.text,
        'Keep this draft',
      );

      await _back(tester);
      expect(_location(container).toString(), '/work');
      expect(find.byType(WorkConversation), findsNothing);
    });

    appTest('restoring a session blocks system Back until it settles', (
      tester,
    ) async {
      final gateway = _RetryGateway();
      gateway.json['GET /api/activity'] = (_) => {'activity': <Object?>[]};
      gateway.json['GET /api/pots'] = (_) => {'pots': <Object?>[]};
      gateway.json['GET /api/threads'] = (_) => {'threads': <Object?>[]};
      final session = FixtureSession('joined-mid-stream.json');
      session.install(gateway);
      final container = await pumpApp(
        tester,
        gateway: gateway,
        width: 375,
        location: '/work?open=s2',
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
      );
      expect(_location(container).toString(), '/work?open=s2');
      expect(find.byType(WorkConversation), findsOneWidget);

      final pending = Completer<ApiResponse>();
      gateway.nextCapabilities = pending;
      unawaited(container.read(connectionProvider.notifier).start());
      await tester.pump();
      final status = container.read(connectionProvider);
      expect(status.phase, ConnectionPhase.connecting);
      expect(status.restoringSession, isTrue);
      await tester.pump();

      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(_location(container).toString(), '/work?open=s2');
      expect(find.byType(WorkConversation), findsOneWidget);

      pending.complete(reply(200, capabilitiesJson()));
      await tester.pumpAndSettle();
      expect(container.read(connectionProvider).phase, ConnectionPhase.online);
      await _back(tester);
      expect(_location(container).toString(), '/work');
    });

    appTest('restoring a session also blocks closing an open drawer', (
      tester,
    ) async {
      final gateway = _RetryGateway();
      gateway.json['GET /api/activity'] = (_) => {'activity': <Object?>[]};
      gateway.json['GET /api/pots'] = (_) => {'pots': <Object?>[]};
      gateway.json['GET /api/threads'] = (_) => {'threads': <Object?>[]};
      final session = FixtureSession('joined-mid-stream.json');
      session.install(gateway);
      final container = await pumpApp(
        tester,
        gateway: gateway,
        width: 1300,
        location: '/work?open=s2',
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
      );
      await tester.tap(find.byTooltip('Open the menu'));
      await tester.pumpAndSettle();
      expect(container.read(drawerOpenProvider), isTrue);

      final pending = Completer<ApiResponse>();
      gateway.nextCapabilities = pending;
      unawaited(container.read(connectionProvider.notifier).start());
      await tester.pump();
      await tester.pump();
      final status = container.read(connectionProvider);
      expect(status.phase, ConnectionPhase.connecting);
      expect(status.restoringSession, isTrue);

      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(container.read(drawerOpenProvider), isTrue);
      expect(_location(container).toString(), '/work?open=s2');

      pending.complete(reply(200, capabilitiesJson()));
      await tester.pumpAndSettle();
      expect(container.read(connectionProvider).phase, ConnectionPhase.online);
      await _back(tester);
      expect(container.read(drawerOpenProvider), isFalse);
      expect(_location(container).toString(), '/work?open=s2');
    });
  });
}
