@Tags(['golden'])
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_app/src/work/result_reader.dart';

import 'support/fonts.dart';
import 'support/harness.dart';
import 'support/session_fixture.dart';
import 'support/work_fixtures.dart';

const _menuKey = ValueKey<String>('pirc-select-menu');

/// A work list with only long node ids, to open the new-project dialog.
FakeGateway _longHostGateway() {
  final gateway = FakeGateway();
  gateway.json['GET /api/sessions'] = (_) => {'sessions': <Object?>[]};
  gateway.json['GET /api/nodes'] = (_) => {
    'nodes': [
      {
        'id': 'workstation-with-a-very-long-host-name-in-the-studio-01',
        'workspaces': <Object?>[],
      },
      {
        'id': 'tablet-dock-with-a-very-long-host-name-for-wrapping-02',
        'workspaces': <Object?>[],
      },
    ],
  };
  return gateway;
}

/// A project screen backed by the work fixture, without the Rules tab.
FakeGateway _projectGateway() {
  final gateway = WorkFixture().install();
  gateway.json['GET /api/workspaces'] = (_) => {
    'workspaces': [
      {
        'id': 'laptop:pirc',
        'hostId': 'h',
        'displayName': 'pirc mobile',
        'mode': 'default',
        'kind': 'directory',
      },
    ],
  };
  gateway.json['GET /api/modes'] = (_) => {
    'modes': [
      {'id': 'default', 'label': 'Coding', 'project_config': false},
    ],
  };
  return gateway;
}

String _block(Map<String, Object?> data) =>
    '```pirc-artifact\n${jsonEncode(data)}\n```';

Map<String, Object?> _assistant(String text, int at) => {
  'role': 'assistant',
  'content': [
    {'type': 'text', 'text': text},
  ],
  'stopReason': 'stop',
  'timestamp': at,
};

Map<String, Object?> _report(int version) => {
  'id': 'report',
  'version': version,
  'title': 'API report',
  'type': 'markdown',
  'summary': 'Three specs compared',
  'status': 'complete',
  'content': '# API report\n\nVersion $version of the comparison.',
};

/// A session with two result versions, so the reader has a versions menu.
FakeGateway _versionsGateway() {
  final session = FixtureSession('joined-mid-stream.json');
  final history = session.snapshot['history']! as List;
  for (final (i, version) in [1, 2].indexed) {
    history.add(
      _assistant('Here it is.\n\n${_block(_report(version))}', 2000 + i * 100),
    );
  }
  return session.install();
}

Future<void> _setTheme(
  WidgetTester tester,
  ProviderContainer container,
  Brightness brightness,
) async {
  container
      .read(themeModeProvider.notifier)
      .select(brightness == Brightness.dark ? ThemeMode.dark : ThemeMode.light);
  await tester.pumpAndSettle();
}

Future<void> _assertVisible(
  WidgetTester tester,
  Finder finder, {
  String? reason,
}) async {
  expect(finder, findsOneWidget, reason: reason);
}

void main() {
  for (final brightness in Brightness.values) {
    final mode = brightness.name;

    appTest('work select dialog long host $mode', (tester) async {
      await tester.runAsync(loadGoldenFonts);
      final container = await pumpApp(
        tester,
        gateway: _longHostGateway(),
        location: '/work',
        width: 375,
        height: 812,
        reduceMotion: true,
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
      );
      await _setTheme(tester, container, brightness);
      await tester.tap(find.byTooltip('New project'));
      await tester.pumpAndSettle();
      expect(find.text('New project'), findsWidgets);
      await tester.tap(find.byKey(const Key('project-host')));
      await tester.pumpAndSettle();
      await _assertVisible(
        tester,
        find.byKey(_menuKey),
        reason: 'the host options menu is expanded inside the dialog',
      );
      // Keyboard navigation turns on the traditional focus highlight; return
      // to the first option so its focus ring and wrapped long id are visible.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus, isNotNull);
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/work_select_dialog_host_375_$mode.png'),
      );
    });

    appTest('work select compact project menu $mode', (tester) async {
      await tester.runAsync(loadGoldenFonts);
      final container = await pumpApp(
        tester,
        gateway: _projectGateway(),
        location: '/work',
        width: 375,
        height: 812,
        reduceMotion: true,
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
      );
      await _setTheme(tester, container, brightness);
      await tester.tap(find.text('pirc mobile').first);
      await tester.pumpAndSettle();
      expect(find.text('Conversations'), findsOneWidget);
      await tester.tap(find.byTooltip('More actions'));
      await tester.pumpAndSettle();
      await _assertVisible(
        tester,
        find.byKey(_menuKey),
        reason: 'the project actions menu is expanded on the compact screen',
      );
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/work_select_project_menu_375_$mode.png'),
      );
    });

    appTest('work select desktop versions focus $mode', (tester) async {
      await tester.runAsync(loadGoldenFonts);
      final container = await pumpApp(
        tester,
        gateway: _versionsGateway(),
        location: '/work?open=s2',
        width: 1300,
        height: 900,
        reduceMotion: true,
        overrides: [clockProvider.overrideWithValue(() => fixedNow)],
      );
      await _setTheme(tester, container, brightness);
      final open = find.text('Open');
      await tester.ensureVisible(open.first);
      await tester.pumpAndSettle();
      await tester.tap(open.first);
      await tester.pumpAndSettle();
      expect(find.byType(ResultReader), findsOneWidget);
      await tester.tap(find.byTooltip('Versions'));
      await tester.pumpAndSettle();
      await _assertVisible(
        tester,
        find.byKey(_menuKey),
        reason: 'the versions menu is expanded at desktop width',
      );
      // Keyboard focus moves to v1 while v2 stays selected, showing both the
      // focus ring and the selected check.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus, isNotNull);
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/work_select_versions_focus_1300_$mode.png'),
      );
    });
  }
}
