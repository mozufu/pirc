import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:pirc_app/src/connection/connection.dart';
import 'package:pirc_app/src/connection/hints.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_app/src/router.dart';
import 'package:pirc_app/src/work/project_checks.dart';
import 'package:pirc_app/src/work/project_screen.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/harness.dart';
import 'support/work_fixtures.dart';

const _checksPath = '/api/workspaces/laptop%3Apirc/checks';

Map<String, Object?> _check(String name, String command) => {
  'name': name,
  'command': command,
};

Map<String, Object?> _settingsJson({
  int revision = 2,
  int timeoutSeconds = 600,
  List<Map<String, Object?>> checks = const [],
  Map<String, Object?>? limits,
  int? updatedAt = 1764000000000,
}) => {
  'revision': revision,
  'timeoutSeconds': timeoutSeconds,
  'checks': checks,
  'limits':
      limits ??
      {
        'maxChecks': 10,
        'nameMaxChars': 60,
        'commandMaxChars': 2000,
        'defaultTimeoutSeconds': 600,
        'minTimeoutSeconds': 10,
        'maxTimeoutSeconds': 3600,
        'outputTailBytes': 8192,
      },
  'updatedAt': ?updatedAt,
};

FakeGateway _projectGateway({
  Map<String, Object?>? settings,
  bool runChecks = true,
  bool rules = true,
}) {
  final g = WorkFixture().install();
  g.capabilities = capabilitiesJson(runChecks: runChecks);
  var current = settings ?? _settingsJson();
  g.json['GET /api/workspaces'] = (_) => {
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
  g.json['GET /api/modes'] = (_) => {
    'modes': [
      {'id': 'default', 'label': 'Coding', 'project_config': rules},
    ],
  };
  g.json['GET /api/workspaces/laptop%3Apirc/capabilities'] = (_) => {
    'capabilities': {
      'version': 1,
      'memory_search': true,
      'remote_recall': true,
      'schedules': true,
      'web_search': false,
    },
  };
  g.json['GET /api/workspaces/laptop%3Apirc/project-config'] = (_) => {
    'project': {
      'hooks': <Object?>[],
      'env': <String, Object?>{},
      'allowedPaths': <Object?>[],
      'hash': 'a' * 64,
      'trusted': false,
      'empty': true,
    },
  };
  g.json['GET $_checksPath'] = (_) => current;
  g.json['PUT $_checksPath'] = (r) {
    final body = (r.json! as Map).cast<String, Object?>();
    final checks = [
      for (final item in (body['checks'] as List).cast<Map>())
        _check('${item['name']}', '${item['command']}'),
    ];
    current = _settingsJson(
      revision: ((current['revision'] as int?) ?? 0) + 1,
      timeoutSeconds: (body['timeoutSeconds'] as int?) ?? 600,
      checks: checks,
      limits: (current['limits'] as Map?)?.cast<String, Object?>(),
    );
    return current;
  };
  return g;
}

Future<ProviderContainer> _openProject(
  WidgetTester tester,
  FakeGateway gateway, {
  List<Object> overrides = const [],
  double width = 1300,
  bool settle = true,
}) => pumpApp(
  tester,
  gateway: gateway,
  location: '/work?open=project:laptop%3Apirc',
  width: width,
  overrides: [clockProvider.overrideWithValue(() => fixedNow), ...overrides],
  settle: settle,
);

Future<ProviderContainer> _openChecks(
  WidgetTester tester,
  FakeGateway gateway, {
  List<Object> overrides = const [],
  double width = 1300,
}) async {
  final container = await _openProject(
    tester,
    gateway,
    overrides: overrides,
    width: width,
  );
  await tester.tap(
    find.descendant(of: find.byType(TabBar), matching: find.text('Checks')),
  );
  await tester.pumpAndSettle();
  return container;
}

TextField _timeoutField(WidgetTester tester) => tester.widget<TextField>(
  find.byKey(const ValueKey('project-checks-timeout')),
);

GroupedRow _row(WidgetTester tester, String key) =>
    tester.widget<GroupedRow>(find.byKey(ValueKey(key)));

Future<void> _openCheckRow(WidgetTester tester, int index) async {
  await tester.tap(find.byKey(ValueKey('project-check-$index')));
  await tester.pumpAndSettle();
}

Future<void> _fillCheck(
  WidgetTester tester, {
  String? name,
  String? command,
}) async {
  if (name != null) {
    await tester.enterText(
      find.byKey(const ValueKey('project-check-name')),
      name,
    );
  }
  if (command != null) {
    await tester.enterText(
      find.byKey(const ValueKey('project-check-command')),
      command,
    );
  }
  await tester.pump();
}

FilledButton _saveButton(WidgetTester tester) => tester.widget<FilledButton>(
  find.byKey(const ValueKey('project-checks-save')),
);

/// Edits the first check's command and the timeout without saving.
Future<void> _editDraft(WidgetTester tester) async {
  await _openCheckRow(tester, 0);
  await _fillCheck(tester, command: 'cargo test --workspace');
  await tester.tap(find.byKey(const ValueKey('project-check-save')));
  await tester.pumpAndSettle();
  await tester.enterText(
    find.byKey(const ValueKey('project-checks-timeout')),
    '900',
  );
  await tester.pump();
}

void _expectDraft(WidgetTester tester) {
  expect(_row(tester, 'project-check-0').subtitle, 'cargo test --workspace');
  expect(_timeoutField(tester).controller!.text, '900');
}

void _expectUnknownLock(WidgetTester tester) {
  final notice = tester.widget<PircInlineNotice>(
    find.byKey(const ValueKey('project-checks-notice')),
  );
  expect(notice.tone, PircInlineNoticeTone.warning);
  expect(_timeoutField(tester).enabled, isFalse);
  expect(_row(tester, 'project-check-0').onTap, isNull);
  expect(_row(tester, 'project-checks-add').onTap, isNull);
  expect(_saveButton(tester).onPressed, isNull);
}

class _ConnectionControl extends Notifier<AppConnectionState> {
  @override
  AppConnectionState build() => AppConnectionState.online;

  void set(AppConnectionState value) => state = value;
}

final _connectionControlProvider =
    NotifierProvider<_ConnectionControl, AppConnectionState>(
      _ConnectionControl.new,
    );

void main() {
  appTest('an older Gateway hides checks and never reads them', (tester) async {
    final g = _projectGateway(runChecks: false);
    await _openProject(tester, g);
    expect(
      find.descendant(of: find.byType(TabBar), matching: find.text('Checks')),
      findsNothing,
    );
    expect(g.sent('GET', _checksPath), isEmpty);
  });

  appTest(
    'a project with no checks shows the empty state and default timeout',
    (tester) async {
      final g = _projectGateway();
      await _openChecks(tester, g);
      expect(g.sent('GET', _checksPath), hasLength(1));
      expect(
        find.text(
          'No checks yet. Runs are not marked verified until you add one.',
        ),
        findsOneWidget,
      );
      expect(find.text('Add check'), findsOneWidget);
      expect(find.text('Clear all checks'), findsNothing);
      expect(_timeoutField(tester).controller!.text, '600');
      expect(
        find.text('10 to 3600 seconds. Default: 600 seconds.'),
        findsOneWidget,
      );
      expect(find.text('Up to 10 checks, run in this order.'), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(
              find.byKey(const ValueKey('project-checks-save')),
            )
            .onPressed,
        isNull,
      );
    },
  );

  appTest(
    '320 large text keeps the checks actions and editor controls in bounds',
    (tester) async {
      final g = _projectGateway(
        rules: false,
        settings: _settingsJson(
          revision: 2,
          checks: [
            _check('Unit tests', 'cargo test --workspace'),
            _check('Flutter tests', 'flutter test'),
          ],
        ),
      );
      final container = await _openChecks(tester, g, width: 320);
      container.read(textScaleProvider.notifier).select(1.3);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final scroll = find
          .descendant(
            of: find.byKey(const ValueKey('project-checks-scroll')),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('project-checks-save')),
        200,
        scrollable: scroll,
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final save = tester.getRect(
        find.byKey(const ValueKey('project-checks-save')),
      );
      expect(save.left, greaterThanOrEqualTo(0));
      expect(save.right, lessThanOrEqualTo(320));

      await tester.ensureVisible(find.byKey(const ValueKey('project-check-0')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('project-check-0')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      for (final key in [
        'project-check-cancel',
        'project-check-save',
        'project-check-move-up',
        'project-check-move-down',
        'project-check-remove',
      ]) {
        final rect = tester.getRect(find.byKey(ValueKey(key)));
        expect(rect.left, greaterThanOrEqualTo(0), reason: key);
        expect(rect.right, lessThanOrEqualTo(320), reason: key);
      }
    },
  );

  appTest('checks add, edit, reorder and remove stay a draft until Save', (
    tester,
  ) async {
    final g = _projectGateway(
      settings: _settingsJson(
        revision: 2,
        checks: [
          _check('Unit tests', 'cargo test'),
          _check('Lint', 'cargo fmt --check'),
        ],
      ),
    );
    await _openChecks(tester, g);
    expect(g.sent('GET', _checksPath), hasLength(1));

    // Add.
    await tester.tap(find.byKey(const ValueKey('project-checks-add')));
    await tester.pumpAndSettle();
    expect(find.text('Add check'), findsNWidgets(2));
    expect(find.textContaining('go test with -v or -json'), findsOneWidget);
    await _fillCheck(tester, name: 'Flutter tests', command: 'flutter test');
    await tester.tap(find.byKey(const ValueKey('project-check-save')));
    await tester.pumpAndSettle();
    expect(find.text('Flutter tests'), findsOneWidget);
    expect(g.sent('PUT', _checksPath), isEmpty);
    expect(_row(tester, 'project-check-2').title, 'Flutter tests');

    // Edit.
    await _openCheckRow(tester, 0);
    expect(find.text('Edit check'), findsOneWidget);
    await _fillCheck(tester, command: 'cargo test --workspace');
    await tester.tap(find.byKey(const ValueKey('project-check-save')));
    await tester.pumpAndSettle();
    expect(_row(tester, 'project-check-0').subtitle, 'cargo test --workspace');
    expect(g.sent('PUT', _checksPath), isEmpty);

    // Move up, then move down.
    await _openCheckRow(tester, 2);
    await tester.tap(find.byKey(const ValueKey('project-check-move-up')));
    await tester.pumpAndSettle();
    expect(_row(tester, 'project-check-1').title, 'Flutter tests');
    expect(_row(tester, 'project-check-2').title, 'Lint');
    await _openCheckRow(tester, 1);
    await tester.tap(find.byKey(const ValueKey('project-check-move-down')));
    await tester.pumpAndSettle();
    expect(_row(tester, 'project-check-1').title, 'Lint');
    expect(_row(tester, 'project-check-2').title, 'Flutter tests');

    // Remove.
    await _openCheckRow(tester, 1);
    await tester.tap(find.byKey(const ValueKey('project-check-remove')));
    await tester.pumpAndSettle();
    expect(find.text('Lint'), findsNothing);
    expect(_row(tester, 'project-check-1').title, 'Flutter tests');
    expect(g.sent('PUT', _checksPath), isEmpty);

    // Timeout and the one explicit save send order, timeout and revision.
    await tester.enterText(
      find.byKey(const ValueKey('project-checks-timeout')),
      '900',
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('project-checks-save')));
    await tester.pumpAndSettle();
    expect(g.sent('PUT', _checksPath).single.json, {
      'checks': [
        {'name': 'Unit tests', 'command': 'cargo test --workspace'},
        {'name': 'Flutter tests', 'command': 'flutter test'},
      ],
      'timeoutSeconds': 900,
      'revision': 2,
    });
    expect(find.byKey(const ValueKey('project-checks-saved')), findsOneWidget);
    expect(find.text('Checks saved.'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(
            find.byKey(const ValueKey('project-checks-save')),
          )
          .onPressed,
      isNull,
    );
    expect(_timeoutField(tester).controller!.text, '900');
  });

  appTest('leaving the project with a draft asks; Save sends it', (
    tester,
  ) async {
    final g = _projectGateway(
      settings: _settingsJson(checks: [_check('Unit tests', 'cargo test')]),
    );
    final container = await _openChecks(tester, g);
    final router = container.read(routerProvider);
    await _editDraft(tester);
    await tester.pumpAndSettle();
    router.go('/chat');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('leave-keep')));
    await tester.pumpAndSettle();
    _expectDraft(tester);
    expect(g.sent('PUT', _checksPath), isEmpty);
    router.go('/chat');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('leave-save')));
    await tester.pumpAndSettle();
    expect(
      (g.sent('PUT', _checksPath).single.json! as Map)['timeoutSeconds'],
      900,
    );
    expect(router.routeInformationProvider.value.uri.path, '/chat');
  });

  appTest('clearing all checks is an explicit save of an empty list', (
    tester,
  ) async {
    final g = _projectGateway(
      settings: _settingsJson(
        revision: 4,
        timeoutSeconds: 300,
        checks: [_check('Unit tests', 'cargo test')],
      ),
    );
    await _openChecks(tester, g);
    await tester.tap(find.byKey(const ValueKey('project-checks-clear')));
    await tester.pumpAndSettle();
    expect(find.text('Unit tests'), findsNothing);
    expect(
      find.text(
        'No checks yet. Runs are not marked verified until you add one.',
      ),
      findsOneWidget,
    );
    expect(find.text('Clear all checks'), findsNothing);
    expect(g.sent('PUT', _checksPath), isEmpty);
    await tester.tap(find.byKey(const ValueKey('project-checks-save')));
    await tester.pumpAndSettle();
    expect(g.sent('PUT', _checksPath).single.json, {
      'checks': <Object?>[],
      'timeoutSeconds': 300,
      'revision': 4,
    });
    expect(find.byKey(const ValueKey('project-checks-saved')), findsOneWidget);
  });

  appTest('limits bound names, commands, count and timeout before saving', (
    tester,
  ) async {
    final g = _projectGateway(
      settings: _settingsJson(
        revision: 1,
        timeoutSeconds: 20,
        checks: [_check('A', 'true'), _check('B', 'false')],
        limits: {
          'maxChecks': 2,
          'nameMaxChars': 10,
          'commandMaxChars': 20,
          'defaultTimeoutSeconds': 20,
          'minTimeoutSeconds': 15,
          'maxTimeoutSeconds': 30,
          'outputTailBytes': 8192,
        },
      ),
    );
    await _openChecks(tester, g);
    expect(find.text('15 to 30 seconds. Default: 20 seconds.'), findsOneWidget);
    expect(_row(tester, 'project-checks-add').onTap, isNull);

    await _openCheckRow(tester, 0);
    await _fillCheck(tester, name: '12345678901', command: 'true');
    expect(
      find.text('Enter a name of 1 to 10 characters on one line.'),
      findsOneWidget,
    );
    expect(
      tester
          .widget<FilledButton>(
            find.byKey(const ValueKey('project-check-save')),
          )
          .onPressed,
      isNull,
    );
    await _fillCheck(tester, name: 'Tests', command: '123456789012345678901');
    expect(find.text('Enter a command of 1 to 20 characters.'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(
            find.byKey(const ValueKey('project-check-save')),
          )
          .onPressed,
      isNull,
    );
    await _fillCheck(tester, command: 'flutter test');
    await tester.tap(find.byKey(const ValueKey('project-check-save')));
    await tester.pumpAndSettle();
    expect(_row(tester, 'project-check-0').title, 'Tests');

    await tester.enterText(
      find.byKey(const ValueKey('project-checks-timeout')),
      '14',
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('project-checks-save')));
    await tester.pump();
    expect(
      find.text('Enter a whole number from 15 to 30 seconds.'),
      findsOneWidget,
    );
    expect(g.sent('PUT', _checksPath), isEmpty);
    await tester.enterText(
      find.byKey(const ValueKey('project-checks-timeout')),
      '31',
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('project-checks-save')));
    await tester.pump();
    expect(g.sent('PUT', _checksPath), isEmpty);
    await tester.enterText(
      find.byKey(const ValueKey('project-checks-timeout')),
      '30',
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('project-checks-save')));
    await tester.pumpAndSettle();
    expect(g.sent('PUT', _checksPath), hasLength(1));
    expect(g.sent('PUT', _checksPath).single.json, {
      'checks': [
        {'name': 'Tests', 'command': 'flutter test'},
        {'name': 'B', 'command': 'false'},
      ],
      'timeoutSeconds': 30,
      'revision': 1,
    });
  });

  appTest('a revision conflict rereads, keeps the edit and saves with the '
      'fresh revision', (tester) async {
    final g = _projectGateway();
    var server = _settingsJson(
      revision: 2,
      checks: [_check('Unit tests', 'cargo test')],
    );
    var writes = 0;
    g.json['GET $_checksPath'] = (_) => server;
    g.json['PUT $_checksPath'] = (r) {
      writes++;
      final body = (r.json! as Map).cast<String, Object?>();
      if (writes == 1) {
        server = _settingsJson(
          revision: 5,
          timeoutSeconds: 300,
          checks: [_check('Other', 'true')],
        );
        return apiError(
          409,
          'stale_checks',
          'The checks changed since they were read',
        );
      }
      server = _settingsJson(
        revision: 6,
        timeoutSeconds: body['timeoutSeconds'] as int,
        checks: [
          for (final item in (body['checks'] as List).cast<Map>())
            _check('${item['name']}', '${item['command']}'),
        ],
      );
      return server;
    };
    await _openChecks(tester, g);
    await _openCheckRow(tester, 0);
    await _fillCheck(tester, command: 'cargo test --workspace');
    await tester.tap(find.byKey(const ValueKey('project-check-save')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('project-checks-timeout')),
      '900',
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('project-checks-save')));
    await tester.pumpAndSettle();

    expect(g.sent('GET', _checksPath), hasLength(2));
    expect(g.sent('PUT', _checksPath), hasLength(1));
    expect((g.sent('PUT', _checksPath).first.json! as Map)['revision'], 2);
    expect(
      find.text(
        'The checks changed on another device and are read again. Your edit '
        'is kept; save again to use it.',
      ),
      findsOneWidget,
    );
    expect(_row(tester, 'project-check-0').subtitle, 'cargo test --workspace');
    expect(_timeoutField(tester).controller!.text, '900');

    await tester.tap(find.byKey(const ValueKey('project-checks-save')));
    await tester.pumpAndSettle();
    expect(g.sent('PUT', _checksPath), hasLength(2));
    expect(g.sent('PUT', _checksPath).last.json, {
      'checks': [
        {'name': 'Unit tests', 'command': 'cargo test --workspace'},
      ],
      'timeoutSeconds': 900,
      'revision': 5,
    });
    expect(
      find.textContaining('The checks changed on another device'),
      findsNothing,
    );
    expect(find.byKey(const ValueKey('project-checks-saved')), findsOneWidget);
  });

  appTest('a lost save answer stays read-only and only Check status rereads', (
    tester,
  ) async {
    final g = _projectGateway();
    var server = _settingsJson(
      revision: 2,
      checks: [_check('Unit tests', 'cargo test')],
    );
    var writes = 0;
    g.json['GET $_checksPath'] = (_) => server;
    g.json['PUT $_checksPath'] = (r) {
      writes++;
      server = _settingsJson(
        revision: 3,
        timeoutSeconds: 900,
        checks: [_check('Unit tests', 'cargo test')],
      );
      throw const TransportException('response lost');
    };
    await _openChecks(tester, g);
    await tester.enterText(
      find.byKey(const ValueKey('project-checks-timeout')),
      '900',
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('project-checks-save')));
    await tester.pumpAndSettle();

    expect(writes, 1);
    expect(g.sent('PUT', _checksPath), hasLength(1));
    expect(g.sent('GET', _checksPath), hasLength(2));
    expect(find.byType(SnackBar), findsNothing);
    final notice = tester.widget<PircInlineNotice>(
      find.byKey(const ValueKey('project-checks-notice')),
    );
    expect(notice.tone, PircInlineNoticeTone.warning);
    expect(
      find.text(
        'Not sure the checks reached the Gateway. Check status to read the '
        'current checks again; they were not saved twice.',
      ),
      findsOneWidget,
    );
    expect(_timeoutField(tester).enabled, isFalse);
    expect(_row(tester, 'project-checks-add').onTap, isNull);
    expect(_row(tester, 'project-checks-clear').onTap, isNull);
    expect(
      tester
          .widget<FilledButton>(
            find.byKey(const ValueKey('project-checks-save')),
          )
          .onPressed,
      isNull,
    );
    // The draft stays on screen, read-only.
    expect(_timeoutField(tester).controller!.text, '900');
    expect(
      tester
          .widget<FilledButton>(
            find.byKey(const ValueKey('project-checks-save')),
          )
          .onPressed,
      isNull,
    );

    // A delayed status read keeps the notice and the lock, and never saves.
    final pending = Completer<ApiResponse?>();
    g.json.remove('GET $_checksPath');
    g.routes.insert(0, (r) {
      if (r.method == 'GET' && r.path == _checksPath) return pending.future;
      return null;
    });
    await tester.tap(find.byKey(const ValueKey('project-checks-check-status')));
    await tester.pump();
    expect(g.sent('GET', _checksPath), hasLength(3));
    expect(find.byKey(const ValueKey('project-checks-notice')), findsOneWidget);
    expect(
      tester
          .widget<TextButton>(
            find.byKey(const ValueKey('project-checks-check-status')),
          )
          .onPressed,
      isNull,
    );
    expect(_timeoutField(tester).enabled, isFalse);
    pending.completeError(const TransportException('still lost'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('project-checks-notice')), findsOneWidget);
    expect(
      tester
          .widget<TextButton>(
            find.byKey(const ValueKey('project-checks-check-status')),
          )
          .onPressed,
      isNotNull,
    );
    expect(_timeoutField(tester).enabled, isFalse);
    expect(g.sent('PUT', _checksPath), hasLength(1));

    // A successful Check status clears the notice and unlocks editing.
    g.routes.removeAt(0);
    g.json['GET $_checksPath'] = (_) => server;
    await tester.tap(find.byKey(const ValueKey('project-checks-check-status')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('project-checks-notice')), findsNothing);
    expect(_timeoutField(tester).enabled, isTrue);
    expect(_timeoutField(tester).controller!.text, '900');
    expect(_row(tester, 'project-checks-add').onTap, isNotNull);
    expect(g.sent('PUT', _checksPath), hasLength(1));
  });

  appTest(
    'a save that never reached the Gateway keeps the draft to send again',
    (tester) async {
      final g = _projectGateway(
        settings: _settingsJson(
          revision: 2,
          checks: [_check('Unit tests', 'cargo test')],
        ),
      );
      final accept = g.json['PUT $_checksPath']!;
      g.json['PUT $_checksPath'] = (_) =>
          throw const TransportException('never sent');
      await _openChecks(tester, g);
      await _editDraft(tester);
      await tester.tap(find.byKey(const ValueKey('project-checks-save')));
      await tester.pumpAndSettle();

      expect(g.sent('GET', _checksPath), hasLength(2));
      expect(g.sent('PUT', _checksPath), hasLength(1));
      _expectDraft(tester);
      _expectUnknownLock(tester);

      await tester.tap(
        find.byKey(const ValueKey('project-checks-check-status')),
      );
      await tester.pumpAndSettle();
      expect(g.sent('GET', _checksPath), hasLength(3));
      expect(g.sent('PUT', _checksPath), hasLength(1));
      _expectDraft(tester);
      expect(find.byKey(const ValueKey('project-checks-notice')), findsNothing);
      expect(_timeoutField(tester).enabled, isTrue);
      expect(_saveButton(tester).onPressed, isNotNull);

      g.json['PUT $_checksPath'] = accept;
      await tester.tap(find.byKey(const ValueKey('project-checks-save')));
      await tester.pumpAndSettle();
      expect(g.sent('PUT', _checksPath), hasLength(2));
      expect(g.sent('PUT', _checksPath).last.json, {
        'checks': [
          {'name': 'Unit tests', 'command': 'cargo test --workspace'},
        ],
        'timeoutSeconds': 900,
        'revision': 2,
      });
      expect(
        find.byKey(const ValueKey('project-checks-saved')),
        findsOneWidget,
      );
    },
  );

  appTest('a save that landed with a lost reply is clean after Check status', (
    tester,
  ) async {
    final g = _projectGateway(
      settings: _settingsJson(
        revision: 2,
        checks: [_check('Unit tests', 'cargo test')],
      ),
    );
    final accept = g.json['PUT $_checksPath']!;
    g.json['PUT $_checksPath'] = (r) {
      accept(r);
      throw const TransportException('response lost');
    };
    await _openChecks(tester, g);
    await _editDraft(tester);
    await tester.tap(find.byKey(const ValueKey('project-checks-save')));
    await tester.pumpAndSettle();

    // Reading the saved copy does not unlock anything by itself.
    expect(g.sent('GET', _checksPath), hasLength(2));
    _expectDraft(tester);
    _expectUnknownLock(tester);

    await tester.tap(find.byKey(const ValueKey('project-checks-check-status')));
    await tester.pumpAndSettle();
    _expectDraft(tester);
    expect(find.byKey(const ValueKey('project-checks-notice')), findsNothing);
    expect(_timeoutField(tester).enabled, isTrue);
    expect(_saveButton(tester).onPressed, isNull);
    expect(g.sent('PUT', _checksPath), hasLength(1));
  });

  appTest('a change from another device keeps the draft and says so', (
    tester,
  ) async {
    final g = _projectGateway();
    var server = _settingsJson(
      revision: 2,
      checks: [_check('Unit tests', 'cargo test')],
    );
    g.json['GET $_checksPath'] = (_) => server;
    g.json['PUT $_checksPath'] = (_) {
      server = _settingsJson(
        revision: 5,
        timeoutSeconds: 120,
        checks: [_check('Lint', 'cargo fmt --check')],
      );
      throw const TransportException('never sent');
    };
    await _openChecks(tester, g);
    await _editDraft(tester);
    await tester.tap(find.byKey(const ValueKey('project-checks-save')));
    await tester.pumpAndSettle();
    _expectDraft(tester);
    _expectUnknownLock(tester);

    await tester.tap(find.byKey(const ValueKey('project-checks-check-status')));
    await tester.pumpAndSettle();
    _expectDraft(tester);
    expect(find.text('Lint'), findsNothing);
    final notice = tester.widget<PircInlineNotice>(
      find.byKey(const ValueKey('project-checks-notice')),
    );
    expect(notice.tone, PircInlineNoticeTone.info);
    expect(
      find.textContaining('The checks changed on another device'),
      findsOneWidget,
    );
    expect(_saveButton(tester).onPressed, isNotNull);
    expect(g.sent('PUT', _checksPath), hasLength(1));

    g.json['PUT $_checksPath'] = (_) => _settingsJson(
      revision: 6,
      timeoutSeconds: 900,
      checks: [_check('Unit tests', 'cargo test --workspace')],
    );
    await tester.tap(find.byKey(const ValueKey('project-checks-save')));
    await tester.pumpAndSettle();
    expect(g.sent('PUT', _checksPath), hasLength(2));
    expect(g.sent('PUT', _checksPath).last.json, {
      'checks': [
        {'name': 'Unit tests', 'command': 'cargo test --workspace'},
      ],
      'timeoutSeconds': 900,
      'revision': 5,
    });
    expect(find.byKey(const ValueKey('project-checks-notice')), findsNothing);
  });

  appTest('permission refusals show no editor or save action', (tester) async {
    final g = _projectGateway();
    g.json['GET $_checksPath'] = (_) =>
        apiError(404, 'not_found', 'Workspace not found');
    await _openChecks(tester, g);
    expect(find.byKey(const ValueKey('project-checks-denied')), findsOneWidget);
    expect(
      find.text("You don't have access to this project's checks."),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('project-checks-add')), findsNothing);
    expect(find.byKey(const ValueKey('project-checks-save')), findsNothing);
  });

  appTest('a refused save says so and locks further changes', (tester) async {
    final g = _projectGateway();
    g.json['PUT $_checksPath'] = (_) =>
        apiError(403, 'forbidden', 'Not allowed');
    await _openChecks(tester, g);
    await tester.enterText(
      find.byKey(const ValueKey('project-checks-timeout')),
      '900',
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('project-checks-save')));
    await tester.pumpAndSettle();
    expect(g.sent('PUT', _checksPath), hasLength(1));
    expect(
      find.text("You can't change this project's checks."),
      findsOneWidget,
    );
    expect(_timeoutField(tester).enabled, isFalse);
    expect(_row(tester, 'project-checks-add').onTap, isNull);
    expect(find.byType(SnackBar), findsNothing);
  });

  appTest('offline keeps checks read-only, keeps the draft and saves later', (
    tester,
  ) async {
    final g = _projectGateway();
    final container = await _openChecks(
      tester,
      g,
      overrides: [
        appConnectionStateProvider.overrideWith(
          (ref) => ref.watch(_connectionControlProvider),
        ),
      ],
    );
    await tester.enterText(
      find.byKey(const ValueKey('project-checks-timeout')),
      '900',
    );
    await tester.pump();
    container
        .read(_connectionControlProvider.notifier)
        .set(AppConnectionState.offline);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('project-checks-offline')),
      findsOneWidget,
    );
    expect(_timeoutField(tester).enabled, isFalse);
    expect(_row(tester, 'project-checks-add').onTap, isNull);
    expect(
      tester
          .widget<FilledButton>(
            find.byKey(const ValueKey('project-checks-save')),
          )
          .onPressed,
      isNull,
    );
    expect(g.sent('PUT', _checksPath), isEmpty);

    container
        .read(_connectionControlProvider.notifier)
        .set(AppConnectionState.online);
    await tester.pumpAndSettle();
    expect(_timeoutField(tester).enabled, isTrue);
    expect(_timeoutField(tester).controller!.text, '900');
    await tester.tap(find.byKey(const ValueKey('project-checks-save')));
    await tester.pumpAndSettle();
    expect(g.sent('PUT', _checksPath), hasLength(1));
    expect(
      (g.sent('PUT', _checksPath).single.json! as Map)['timeoutSeconds'],
      900,
    );
  });

  appTest('offline before loading never asks for the declaration', (
    tester,
  ) async {
    final g = _projectGateway();
    await _openProject(
      tester,
      g,
      overrides: [
        appConnectionStateProvider.overrideWith(
          (ref) => AppConnectionState.offline,
        ),
      ],
    );
    await tester.tap(
      find.descendant(of: find.byType(TabBar), matching: find.text('Checks')),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('project-checks-offline')),
      findsOneWidget,
    );
    expect(g.sent('GET', _checksPath), isEmpty);
    expect(find.byKey(const ValueKey('project-checks-add')), findsNothing);
  });

  test('the checks tab key separates workspace, Gateway and account', () {
    final base = projectChecksTabKey(
      workspaceId: 'laptop:pirc',
      gateway: Uri.parse('https://a.test/'),
      account: 'ana',
    );
    expect(
      projectChecksTabKey(
        workspaceId: 'ci:pirc',
        gateway: Uri.parse('https://a.test/'),
        account: 'ana',
      ),
      isNot(base),
    );
    expect(
      projectChecksTabKey(
        workspaceId: 'laptop:pirc',
        gateway: Uri.parse('https://b.test/'),
        account: 'ana',
      ),
      isNot(base),
    );
    expect(
      projectChecksTabKey(
        workspaceId: 'laptop:pirc',
        gateway: Uri.parse('https://a.test/'),
        account: 'bob',
      ),
      isNot(base),
    );
  });

  appTest('the checks tab is keyed by the Gateway and account identity', (
    tester,
  ) async {
    final g = _projectGateway();
    final container = await _openChecks(tester, g);
    final connection = container.read(connectionProvider).connection!;
    expect(
      tester.widget<ProjectChecksTab>(find.byType(ProjectChecksTab)).key,
      ValueKey(
        projectChecksTabKey(
          workspaceId: 'laptop:pirc',
          gateway: connection.gateway,
          account: connection.account,
        ),
      ),
    );
    expect(connection.account, 'ana');
  });

  appTest('switching project drops the draft and ignores a pending PUT', (
    tester,
  ) async {
    const ciChecksPath = '/api/workspaces/ci%3Apirc/checks';
    final g = _projectGateway(
      settings: _settingsJson(
        revision: 2,
        timeoutSeconds: 600,
        checks: [_check('Unit tests', 'cargo test')],
      ),
    );
    g.json['GET /api/workspaces'] = (_) => {
      'workspaces': [
        {
          'id': 'laptop:pirc',
          'hostId': 'h',
          'displayName': 'pirc mobile',
          'mode': 'default',
          'kind': 'directory',
        },
        {
          'id': 'ci:pirc',
          'hostId': 'h2',
          'displayName': 'CI project',
          'mode': 'default',
          'kind': 'directory',
        },
      ],
    };
    g.json['GET $ciChecksPath'] = (_) => _settingsJson(
      revision: 7,
      timeoutSeconds: 45,
      checks: [_check('CI tests', 'pytest')],
    );
    final pending = Completer<ApiResponse?>();
    g.json.remove('PUT $_checksPath');
    g.routes.insert(0, (r) {
      if (r.method == 'PUT' && r.path == _checksPath) return pending.future;
      return null;
    });
    await _openChecks(tester, g);
    await tester.enterText(
      find.byKey(const ValueKey('project-checks-timeout')),
      '900',
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('project-checks-save')));
    await tester.pump();
    expect(g.sent('PUT', _checksPath), hasLength(1));

    GoRouter.of(
      tester.element(find.byType(ProjectScreen)),
    ).go('/work?open=project:ci%3Apirc');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('leave-discard')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: find.byType(TabBar), matching: find.text('Checks')),
    );
    await tester.pumpAndSettle();
    pending.complete(
      reply(
        200,
        _settingsJson(
          revision: 3,
          timeoutSeconds: 900,
          checks: [_check('Old answer', 'true')],
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(g.sent('GET', ciChecksPath), hasLength(1));
    expect(find.text('CI tests'), findsOneWidget);
    expect(find.text('Old answer'), findsNothing);
    expect(_timeoutField(tester).controller!.text, '45');
    expect(find.byKey(const ValueKey('project-checks-notice')), findsNothing);
    expect(g.sent('PUT', ciChecksPath), isEmpty);
  });

  appTest('an account switch starts a fresh checks tab without the old draft', (
    tester,
  ) async {
    final g = _projectGateway(
      settings: _settingsJson(
        revision: 2,
        timeoutSeconds: 600,
        checks: [_check('Unit tests', 'cargo test')],
      ),
    );
    final container = await _openChecks(tester, g);
    await tester.enterText(
      find.byKey(const ValueKey('project-checks-timeout')),
      '900',
    );
    await tester.pump();
    g.capabilities = capabilitiesJson(runChecks: true)
      ..['account'] = {'user': 'bob'};
    g.json['GET $_checksPath'] = (_) => _settingsJson(
      revision: 9,
      timeoutSeconds: 120,
      checks: [_check('Bob tests', 'echo bob')],
    );
    await container.read(connectionProvider.notifier).start();
    await tester.pumpAndSettle();
    expect(container.read(connectionProvider).connection?.account, 'bob');
    if (find.text('Checks').evaluate().isNotEmpty) {
      await tester.tap(
        find.descendant(of: find.byType(TabBar), matching: find.text('Checks')),
      );
      await tester.pumpAndSettle();
    }
    expect(find.text('Bob tests'), findsOneWidget);
    expect(find.text('Unit tests'), findsNothing);
    expect(_timeoutField(tester).controller!.text, '120');
  });

  appTest('a stale PUT response after a reconnect stays unknown until read', (
    tester,
  ) async {
    final g = _projectGateway();
    final pending = Completer<ApiResponse?>();
    g.json.remove('PUT $_checksPath');
    g.routes.insert(0, (r) {
      if (r.method == 'PUT' && r.path == _checksPath) return pending.future;
      return null;
    });
    final container = await _openChecks(
      tester,
      g,
      overrides: [
        appConnectionStateProvider.overrideWith(
          (ref) => ref.watch(_connectionControlProvider),
        ),
      ],
    );
    await tester.enterText(
      find.byKey(const ValueKey('project-checks-timeout')),
      '900',
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('project-checks-save')));
    await tester.pump();
    expect(g.sent('PUT', _checksPath), hasLength(1));

    final control = container.read(_connectionControlProvider.notifier);
    control.set(AppConnectionState.offline);
    await tester.pump();
    control.set(AppConnectionState.online);
    await tester.pump();
    pending.complete(
      reply(
        200,
        _settingsJson(
          revision: 3,
          timeoutSeconds: 900,
          checks: [_check('Applied elsewhere', 'true')],
        ),
      ),
    );
    await tester.pumpAndSettle();

    // The old answer is stale: keep the unknown lock until Check status reads.
    expect(g.sent('PUT', _checksPath), hasLength(1));
    expect(find.byType(SnackBar), findsNothing);
    final notice = tester.widget<PircInlineNotice>(
      find.byKey(const ValueKey('project-checks-notice')),
    );
    expect(notice.tone, PircInlineNoticeTone.warning);
    expect(_timeoutField(tester).enabled, isFalse);
    expect(_row(tester, 'project-checks-add').onTap, isNull);
    expect(
      tester
          .widget<FilledButton>(
            find.byKey(const ValueKey('project-checks-save')),
          )
          .onPressed,
      isNull,
    );
    expect(find.text('Applied elsewhere'), findsNothing);
    expect(_timeoutField(tester).controller!.text, '900');

    // Another reconnect must not clear the unknown lock.
    control.set(AppConnectionState.offline);
    await tester.pump();
    control.set(AppConnectionState.online);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('project-checks-notice')), findsOneWidget);
    expect(_timeoutField(tester).enabled, isFalse);
    expect(g.sent('PUT', _checksPath), hasLength(1));

    g.json['GET $_checksPath'] = (_) => _settingsJson(
      revision: 3,
      timeoutSeconds: 900,
      checks: [_check('Applied elsewhere', 'true')],
    );
    await tester.tap(find.byKey(const ValueKey('project-checks-check-status')));
    await tester.pumpAndSettle();
    // The server holds another list: the draft stays, with the conflict notice.
    expect(
      find.textContaining('The checks changed on another device'),
      findsOneWidget,
    );
    expect(find.text('Applied elsewhere'), findsNothing);
    expect(find.byKey(const ValueKey('project-checks-empty')), findsOneWidget);
    expect(_timeoutField(tester).enabled, isTrue);
    expect(_saveButton(tester).onPressed, isNotNull);
    expect(_timeoutField(tester).controller!.text, '900');
    expect(g.sent('PUT', _checksPath), hasLength(1));
  });

  appTest('a silent refresh 403 clears stale checks and locks the editor', (
    tester,
  ) async {
    final g = _projectGateway();
    var deny = false;
    g.json['GET $_checksPath'] = (_) => deny
        ? apiError(403, 'forbidden', 'Not allowed')
        : _settingsJson(
            revision: 2,
            checks: [_check('Unit tests', 'cargo test')],
          );
    final container = await _openChecks(
      tester,
      g,
      overrides: [
        appConnectionStateProvider.overrideWith(
          (ref) => ref.watch(_connectionControlProvider),
        ),
      ],
    );
    expect(find.text('Unit tests'), findsOneWidget);
    _control(container).set(AppConnectionState.offline);
    await tester.pumpAndSettle();
    deny = true;
    _control(container).set(AppConnectionState.online);
    await tester.pumpAndSettle();
    expect(g.sent('GET', _checksPath), hasLength(2));
    expect(find.byKey(const ValueKey('project-checks-denied')), findsOneWidget);
    expect(
      find.text("You don't have access to this project's checks."),
      findsOneWidget,
    );
    expect(find.text('Unit tests'), findsNothing);
    expect(find.byKey(const ValueKey('project-checks-add')), findsNothing);
    expect(find.byKey(const ValueKey('project-checks-save')), findsNothing);
  });

  appTest('a modal action never lands on a different command after a refresh', (
    tester,
  ) async {
    final g = _projectGateway(
      settings: _settingsJson(
        revision: 2,
        checks: [
          _check('Unit tests', 'cargo test'),
          _check('Lint', 'cargo fmt --check'),
        ],
      ),
    );
    var reads = 0;
    var remote = false;
    g.json.remove('GET $_checksPath');
    g.routes.insert(0, (r) {
      if (r.method == 'GET' && r.path == _checksPath) {
        reads++;
        return reply(
          200,
          _settingsJson(
            revision: remote ? 5 : 2,
            checks: remote
                ? [
                    _check('New first', 'echo new'),
                    _check('Unit tests', 'cargo test --workspace'),
                    _check('Lint', 'cargo fmt --check'),
                  ]
                : [
                    _check('Unit tests', 'cargo test'),
                    _check('Lint', 'cargo fmt --check'),
                  ],
          ),
        );
      }
      return null;
    });
    final container = await _openChecks(
      tester,
      g,
      overrides: [
        appConnectionStateProvider.overrideWith(
          (ref) => ref.watch(_connectionControlProvider),
        ),
      ],
    );
    expect(reads, 1);
    await _openCheckRow(tester, 0);
    expect(find.text('Edit check'), findsOneWidget);

    // The remote list changed by the time the connection comes back, but the
    // open modal keeps the command it opened from changing underneath it.
    remote = true;
    _control(container).set(AppConnectionState.offline);
    await tester.pumpAndSettle();
    _control(container).set(AppConnectionState.online);
    await tester.pumpAndSettle();
    expect(reads, 1);
    await tester.tap(find.byKey(const ValueKey('project-check-remove')));
    await tester.pumpAndSettle();
    expect(find.text('Unit tests'), findsNothing);
    expect(find.text('New first'), findsNothing);
    expect(find.text('Lint'), findsOneWidget);
    expect(g.sent('PUT', _checksPath), isEmpty);
  });
}

_ConnectionControl _control(ProviderContainer container) =>
    container.read(_connectionControlProvider.notifier);
