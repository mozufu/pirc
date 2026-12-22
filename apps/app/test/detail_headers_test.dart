import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/work/conversation_screen.dart';
import 'package:pirc_app/src/work/new_conversation/new_conversation_screen.dart';
import 'package:pirc_app/src/work/project_screen.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/harness.dart';
import 'support/session_fixture.dart';
import 'support/work_fixtures.dart';

FakeGateway _conversationGateway({
  String sessionName = 'Rename things',
  String workspaceName = 'pirc mobile',
}) {
  final session = FixtureSession('ptc-operations.json');
  final snapshotSession = session.snapshot['session']! as Map<String, Object?>;
  snapshotSession['name'] = sessionName;
  final work = WorkFixture();
  work.workspaces = [
    {
      'id': 'm5pro:pirc',
      'hostId': 'm5pro',
      'displayName': workspaceName,
      'mode': 'default',
    },
  ];
  return work.install(session.install());
}

FakeGateway _projectGateway({String workspaceName = 'pirc mobile'}) {
  final work = WorkFixture();
  work.workspaces = [
    {
      'id': 'laptop:pirc',
      'hostId': 'h',
      'displayName': workspaceName,
      'mode': 'default',
    },
  ];
  final gateway = work.install();
  gateway.json['GET /api/modes'] = (_) => {
    'modes': [
      {'id': 'default', 'label': 'Coding', 'project_config': false},
    ],
  };
  return gateway;
}

FakeGateway _newConversationGateway() => WorkFixture().install();

Finder _screenAppBar(Type screen) =>
    find.descendant(of: find.byType(screen), matching: find.byType(PircTopBar));

Finder _headerText(Type screen, String text) =>
    find.descendant(of: _screenAppBar(screen), matching: find.text(text));

Finder _headerTooltip(Type screen, String tooltip) => find.descendant(
  of: _screenAppBar(screen),
  matching: find.byTooltip(tooltip),
);

Future<void> _expectDetailHeader(
  WidgetTester tester, {
  required double width,
  required Type screen,
  required String title,
  String? subtitle,
  required bool back,
  bool subtitleInRow = false,
}) async {
  final appBarRect = tester.getRect(_screenAppBar(screen));
  final titleRect = tester.getRect(_headerText(screen, title));
  final backFinder = _headerTooltip(screen, 'Back');
  if (back) {
    expect(backFinder, findsOneWidget);
  } else {
    expect(backFinder, findsNothing);
  }
  final Rect? subtitleRect = subtitle == null
      ? null
      : subtitleInRow
      ? tester.getRect(
          find.descendant(
            of: find.byKey(const Key('environment-line')),
            matching: find.byType(Row),
          ),
        )
      : tester.getRect(_headerText(screen, subtitle));
  final localLeft = titleRect.left - appBarRect.left;
  final localCenter = titleRect.center.dx - appBarRect.left;
  if (width < PircBreakpoints.portrait) {
    // Compact titles are centered; wide asymmetric actions can shift the
    // title a few pixels so it keeps clear of them.
    expect(localCenter, closeTo(appBarRect.width / 2, 24));
    if (subtitleRect != null) {
      expect(
        subtitleRect.center.dx - appBarRect.left,
        closeTo(localCenter, 0.5),
      );
    }
  } else {
    expect(localLeft, lessThan(80));
    expect(localCenter, lessThan(appBarRect.width / 2));
    expect(titleRect.right, lessThanOrEqualTo(appBarRect.right));
    if (subtitleRect != null) {
      expect(subtitleRect.left, closeTo(titleRect.left, 0.5));
      expect(subtitleRect.right, lessThanOrEqualTo(appBarRect.right));
    }
  }
}

void main() {
  testWidgets('Work detail headers center on compact and left-align wide', (
    tester,
  ) async {
    for (final width in [375.0, 700.0, 1300.0]) {
      await pumpApp(
        tester,
        gateway: _conversationGateway(),
        width: width,
        height: 900,
        location: '/work?open=s2',
        reduceMotion: true,
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
      );
      expect(find.byType(ConversationScreen), findsOneWidget);
      await _expectDetailHeader(
        tester,
        width: width,
        screen: ConversationScreen,
        title: 'Rename things',
        subtitle: 'pirc mobile · m5pro',
        back: width < PircBreakpoints.desktop,
        subtitleInRow: true,
      );
      // Asymmetric trailing actions do not pull the title off its alignment.
      // Search stays trailing now that the approval shield moved into the
      // composer.
      expect(_headerTooltip(ConversationScreen, 'Panels'), findsOneWidget);
      expect(
        _headerTooltip(ConversationScreen, 'Search messages'),
        findsOneWidget,
      );
      expect(
        _headerTooltip(ConversationScreen, 'Approval mode'),
        findsNothing,
      );
      await disposeApp(tester);

      await pumpApp(
        tester,
        gateway: _projectGateway(),
        width: width,
        height: 900,
        location: '/work?open=project%3Alaptop%3Apirc',
        reduceMotion: true,
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
      );
      expect(find.byType(ProjectScreen), findsOneWidget);
      await _expectDetailHeader(
        tester,
        width: width,
        screen: ProjectScreen,
        title: 'pirc mobile',
        subtitle: 'laptop',
        back: width < PircBreakpoints.desktop,
      );
      expect(_headerTooltip(ProjectScreen, 'More actions'), findsOneWidget);
      await disposeApp(tester);

      await pumpApp(
        tester,
        gateway: _newConversationGateway(),
        width: width,
        height: 900,
        location: '/work?open=new',
        reduceMotion: true,
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
      );
      expect(find.byType(NewConversationScreen), findsOneWidget);
      await _expectDetailHeader(
        tester,
        width: width,
        screen: NewConversationScreen,
        title: 'New conversation',
        back: width < PircBreakpoints.desktop,
      );
      // Only the leading back action is present: a strongly asymmetric bar.
      expect(
        _headerTooltip(NewConversationScreen, 'Back'),
        width < PircBreakpoints.desktop ? findsOneWidget : findsNothing,
      );
      await disposeApp(tester);
    }
  });

  testWidgets('long detail titles ellipsize without overflowing', (
    tester,
  ) async {
    const longSession =
        'Rename every project configuration and migration document in this workspace';
    const longWorkspace =
        'A project whose display name is deliberately much longer than the header';

    for (final width in [375.0, 700.0, 1300.0]) {
      await pumpApp(
        tester,
        gateway: _conversationGateway(
          sessionName: longSession,
          workspaceName: longWorkspace,
        ),
        width: width,
        height: 900,
        location: '/work?open=s2',
        reduceMotion: true,
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
      );
      final sessionFinder = _headerText(ConversationScreen, longSession);
      expect(sessionFinder, findsOneWidget);
      final sessionText = tester.widget<Text>(sessionFinder);
      expect(sessionText.maxLines, 1);
      expect(sessionText.overflow, TextOverflow.ellipsis);
      expect(
        tester.getRect(sessionFinder).right,
        lessThanOrEqualTo(
          tester.getRect(_screenAppBar(ConversationScreen)).right,
        ),
      );
      expect(tester.takeException(), isNull);
      await disposeApp(tester);

      await pumpApp(
        tester,
        gateway: _projectGateway(workspaceName: longWorkspace),
        width: width,
        height: 900,
        location: '/work?open=project%3Alaptop%3Apirc',
        reduceMotion: true,
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
      );
      final projectTitle = _headerText(ProjectScreen, longWorkspace);
      expect(projectTitle, findsOneWidget);
      final projectText = tester.widget<Text>(projectTitle);
      expect(projectText.maxLines, 1);
      expect(projectText.overflow, TextOverflow.ellipsis);
      expect(
        tester.getRect(projectTitle).right,
        lessThanOrEqualTo(tester.getRect(_screenAppBar(ProjectScreen)).right),
      );
      expect(tester.takeException(), isNull);
      await disposeApp(tester);
    }
  });
}
