import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/calendar/calendar_screen.dart';
import 'package:pirc_app/src/settings/settings_widgets.dart';
import 'package:pirc_app/src/work/conversation_screen.dart';
import 'package:pirc_app/src/work/panels/panel_container.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/chat_fixtures.dart';
import 'support/harness.dart';
import 'support/session_fixture.dart';

void main() {
  appTest('conversation, settings, calendar and panels use PircTopBar', (
    tester,
  ) async {
    final session = FixtureSession('joined-mid-stream.json');
    final gateway = session.install();
    gateway.routes.add((request) {
      if (request.path == '/api/sessions/s2/files') {
        return reply(200, {
          'path': '',
          'entries': [
            {'name': 'lib', 'kind': 'dir'},
            {'name': 'README.md', 'kind': 'file', 'size': 12},
          ],
          'truncated': false,
        });
      }
      return null;
    });
    await pumpApp(
      tester,
      gateway: gateway,
      width: 375,
      height: 800,
      location: '/work?open=s2&side=panel:files',
      reduceMotion: true,
    );
    expect(find.byType(AppBar), findsNothing);
    expect(find.byType(ConversationScreen), findsOneWidget);
    expect(find.byType(PanelContainer), findsOneWidget);
    expect(find.byType(PircTopBar), findsNWidgets(2));
    expect(find.byTooltip('Close'), findsWidgets);
    expect(tester.takeException(), isNull);
    await disposeApp(tester);
  });

  appTest('settings is centred at 375 and left-aligned in a 700 pane', (
    tester,
  ) async {
    for (final width in [375.0, 700.0]) {
      await pumpApp(
        tester,
        gateway: FakeGateway(),
        width: width,
        height: 800,
        location: '/settings',
        reduceMotion: true,
      );
      expect(find.byType(AppBar), findsNothing);
      expect(find.byType(SettingsPage), findsOneWidget);
      final bar = find.byType(PircTopBar);
      expect(bar, findsOneWidget);
      final title = tester.getRect(find.text('Settings'));
      if (width == 375) {
        expect(title.center.dx, closeTo(width / 2, 0.6));
      } else {
        expect(title.left, closeTo(16, 0.6));
      }
      expect(tester.takeException(), isNull);
      await disposeApp(tester);
    }
    expect(find.byType(PircTopBar), findsNothing);
  });

  appTest('calendar keeps its centred title and drawer action', (tester) async {
    final g = FakeGateway();
    g.json['GET /api/calendar'] = (_) => {
      'items': <Object?>[],
      'nextCursor': null,
    };
    g.json['GET /api/schedules'] = (_) => {'schedules': <Object?>[]};
    await pumpApp(
      tester,
      gateway: g,
      width: 700,
      height: 800,
      location: '/calendar',
      reduceMotion: true,
    );
    expect(find.byType(AppBar), findsNothing);
    expect(find.byType(CalendarScreen), findsOneWidget);
    expect(find.byType(PircTopBar), findsOneWidget);
    final bar = tester.getRect(find.byType(PircTopBar));
    final title = tester.getRect(
      find.descendant(
        of: find.byType(PircTopBar),
        matching: find.text('Calendar'),
      ),
    );
    expect(title.center.dx, closeTo(bar.center.dx, 0.6));
    expect(tester.takeException(), isNull);
    await disposeApp(tester);
  });

  appTest('chat list keeps the centered title and new-chat action', (
    tester,
  ) async {
    final gateway = ChatFixture().install();
    await pumpApp(
      tester,
      gateway: gateway,
      width: 700,
      height: 800,
      location: '/chat',
      reduceMotion: true,
    );
    expect(find.byType(AppBar), findsNothing);
    expect(find.byType(PircTopBar), findsOneWidget);
    final bar = tester.getRect(find.byType(PircTopBar));
    final title = tester.getRect(
      find.descendant(
        of: find.byType(PircTopBar),
        matching: find.text('Chat'),
      ),
    );
    expect(title.center.dx, closeTo(bar.center.dx, 0.6));
    expect(find.byType(IconButton), findsWidgets);
    expect(tester.takeException(), isNull);
    await disposeApp(tester);
  });
}
