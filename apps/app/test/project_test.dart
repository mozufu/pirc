import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/connection.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/work/project_screen.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/harness.dart';
import 'support/work_fixtures.dart';

const _menuKey = ValueKey<String>('pirc-select-menu');

Future<FakeGateway> _project(
  WidgetTester tester, {
  bool rules = true,
  double width = 1300,
  Map<String, Object?>? config,
}) async {
  final fixture = WorkFixture();
  final g = fixture.install();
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
  g.json['PATCH /api/workspaces/laptop%3Apirc/capabilities'] = (r) => {
    'capabilities': (r.json! as Map)['capabilities'],
  };
  g.json['GET /api/workspaces/laptop%3Apirc/project-config'] = (_) => {
    'project': {
      'hooks': {
        'beforeTool': [
          {'command': 'npm run lint', 'timeoutMs': 1000},
        ],
      },
      'env': {'CI': '1'},
      'allowedPaths': ['/tmp/cache'],
      'hash': 'a' * 64,
      'trustedHash': null,
      'trusted': false,
      'empty': false,
    },
  };
  g.json['POST /api/workspaces/laptop%3Apirc/project-trust'] = (_) => {
    'project': {'hash': 'a' * 64, 'trusted': true, 'empty': false},
  };
  if (config != null) {
    g.json['GET /api/workspaces/laptop%3Apirc/project-config'] = (_) => {
      'project': config,
    };
  }
  await pumpApp(
    tester,
    gateway: g,
    location: '/work',
    width: width,
    overrides: [clockProvider.overrideWithValue(() => fixedNow)],
  );
  // Default G: the group header opens the project.
  await tester.tap(find.text('pirc mobile').first);
  await tester.pumpAndSettle();
  return g;
}

void main() {
  appTest('a group header opens the project with its conversations', (
    tester,
  ) async {
    await _project(tester);
    expect(find.byType(ProjectScreen), findsOneWidget);
    expect(find.text('Conversations'), findsOneWidget);
    final page = find.byType(ProjectScreen);
    expect(
      find.descendant(
        of: page,
        matching: find.textContaining(
          'Fix the login keyboard',
          findRichText: true,
        ),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: page,
        matching: find.textContaining(
          'Weekend trip budget',
          findRichText: true,
        ),
      ),
      findsNothing,
      reason: 'another project',
    );
  });

  appTest('Back from a conversation opened on the project page returns there', (
    tester,
  ) async {
    await _project(tester, width: 375);
    await tester.tap(
      find.descendant(
        of: find.byType(ProjectScreen),
        matching: find.textContaining(
          'Fix the login keyboard',
          findRichText: true,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(ProjectScreen), findsNothing);
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(find.byType(ProjectScreen), findsOneWidget);
    // And Back from the project goes to the Work list.
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(find.byType(ProjectScreen), findsNothing);
  });

  appTest('resources: a capability switch patches only that key', (
    tester,
  ) async {
    final g = await _project(tester);
    await tester.tap(find.text('Resources'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Search the web'));
    await tester.pumpAndSettle();
    expect(
      g.sent('PATCH', '/api/workspaces/laptop%3Apirc/capabilities').single.json,
      {
        'capabilities': {'web_search': true},
      },
    );
  });

  appTest('rules: the config shows its hooks and trust sends its hash', (
    tester,
  ) async {
    final g = await _project(tester);
    await tester.tap(find.text('Rules'));
    await tester.pumpAndSettle();
    expect(find.text('npm run lint'), findsOneWidget);
    expect(find.text('/tmp/cache'), findsOneWidget);
    expect(find.textContaining('Not trusted'), findsOneWidget);
    await tester.tap(find.text('Trust'));
    await tester.pumpAndSettle();
    expect(
      g.sent('POST', '/api/workspaces/laptop%3Apirc/project-trust').single.json,
      {'trusted': true, 'hash': 'a' * 64},
    );
  });

  const english =
      'allowedPaths: Expected array, received string\n'
      '(root): Unknown key(s): \'other\'';
  for (final (language, issues, shown) in [
    ('en', true, english),
    ('zh', true, 'allowedPaths：類型應為 array，實際是 string\n(root)：不認得的欄位：\'other\''),
    // A code this app does not know: the whole English sentence.
    ('zh', false, english),
  ]) {
    appTest('rules: a refused config says why ($language, $issues)', (
      tester,
    ) async {
      tester.platformDispatcher.localesTestValue = [Locale(language)];
      addTearDown(tester.platformDispatcher.clearLocalesTestValue);
      await _project(
        tester,
        config: {
          'error': english,
          'problem': {
            'code': 'config_invalid',
            'values': {
              'issues': [
                {
                  'code': 'type',
                  'field': 'allowedPaths',
                  'expected': 'array',
                  'received': 'string',
                },
                {
                  'code': issues ? 'unknownKeys' : 'somethingNewer',
                  'field': '(root)',
                  'keys': '\'other\'',
                },
              ],
            },
          },
          'empty': true,
          'trusted': false,
        },
      );
      await tester.tap(find.text(language == 'en' ? 'Rules' : '規則'));
      await tester.pumpAndSettle();
      expect(find.text(shown), findsOneWidget);
    });
  }

  appTest('a mode without a project config has no Rules tab', (tester) async {
    await _project(tester, rules: false);
    expect(find.text('Rules'), findsNothing);
  });

  appTest('removing a project asks first; an offline host asks to retry', (
    tester,
  ) async {
    final g = await _project(tester);
    var offline = true;
    g.json['DELETE /api/workspaces/laptop%3Apirc'] = (_) => offline
        ? apiError(503, 'node_offline', 'Connect the device')
        : reply(204);
    await tester.tap(find.byTooltip('More actions').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove project…'));
    await tester.pumpAndSettle();
    expect(find.text('Remove pirc mobile?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
    await tester.pumpAndSettle();
    expect(find.textContaining('The host is offline'), findsOneWidget);
    offline = false;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
    await tester.pumpAndSettle();
    expect(g.sent('DELETE', '/api/workspaces/laptop%3Apirc'), hasLength(2));
    expect(find.byType(ProjectScreen), findsNothing);
  });

  appTest('a project a switch leads to says why it stays', (tester) async {
    final g = await _project(tester);
    g.json['DELETE /api/workspaces/laptop%3Apirc'] = (_) =>
        apiError(409, 'workspace_switch_target', 'A conversation is switching');
    await tester.tap(find.byTooltip('More actions').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove project…'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'A conversation is switching to this project. Finish or cancel that '
        'switch first.',
      ),
      findsOneWidget,
    );
    expect(find.byType(ProjectScreen), findsOneWidget);
  });

  appTest('offline, Remove project is off and says why', (tester) async {
    final g = await _project(tester);
    g.sendError = const TransportException('gone');
    final container = ProviderScope.containerOf(
      tester.element(find.byType(ProjectScreen)),
    );
    unawaited(container.read(connectionProvider.notifier).start());
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('More actions').last);
    await tester.pumpAndSettle();
    expect(
      find.text('Not connected to the Gateway. This needs a connection.'),
      findsOneWidget,
    );
    await tester.tap(find.text('Remove project…'));
    await tester.pumpAndSettle();
    expect(find.text('Remove pirc mobile?'), findsNothing);
    expect(g.sent('DELETE', '/api/workspaces/laptop%3Apirc'), isEmpty);
  });

  appTest('an unknown project removal checks the list and never removes twice', (
    tester,
  ) async {
    final g = await _project(tester);
    g.json['DELETE /api/workspaces/laptop%3Apirc'] = (_) =>
        throw const TransportException('response lost');
    await tester.tap(find.byTooltip('More actions').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove project…'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('project-error')), findsOneWidget);
    expect(
      find.text(
        'Not sure the project was removed. Check the list; it was not removed '
        'again.',
      ),
      findsOneWidget,
    );
    expect(find.text('Check status'), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);
    final deletes = g.sent('DELETE', '/api/workspaces/laptop%3Apirc').length;
    expect(deletes, 1);
    final reads = g.sent('GET', '/api/workspaces').length;
    await tester.tap(find.byKey(const ValueKey('project-error-action')));
    await tester.pumpAndSettle();
    expect(g.sent('GET', '/api/workspaces').length, greaterThan(reads));
    expect(g.sent('DELETE', '/api/workspaces/laptop%3Apirc').length, deletes);
  });

  appTest(
    'unknown resource and trust changes only read the current state again',
    (tester) async {
      final g = await _project(tester);
      await tester.tap(find.text('Resources'));
      await tester.pumpAndSettle();
      g.json['PATCH /api/workspaces/laptop%3Apirc/capabilities'] = (_) =>
          throw const TransportException('response lost');
      await tester.tap(find.text('Search the web'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('project-resources-error')),
        findsOneWidget,
      );
      expect(
        find.text(
          'Not sure this resource setting reached the Gateway. The current '
          'values were read again.',
        ),
        findsOneWidget,
      );
      expect(find.byType(SnackBar), findsNothing);
      final patches = g
          .sent('PATCH', '/api/workspaces/laptop%3Apirc/capabilities')
          .length;
      expect(patches, 1);
      final capReads = g
          .sent('GET', '/api/workspaces/laptop%3Apirc/capabilities')
          .length;
      await tester.tap(find.byKey(const ValueKey('project-resources-check')));
      await tester.pumpAndSettle();
      expect(
        g.sent('GET', '/api/workspaces/laptop%3Apirc/capabilities').length,
        greaterThan(capReads),
      );
      expect(
        g.sent('PATCH', '/api/workspaces/laptop%3Apirc/capabilities').length,
        patches,
      );
      expect(
        find.byKey(const ValueKey('project-resources-error')),
        findsNothing,
      );

      await tester.tap(find.text('Rules'));
      await tester.pumpAndSettle();
      g.json['POST /api/workspaces/laptop%3Apirc/project-trust'] = (_) =>
          throw const TransportException('response lost');
      await tester.tap(find.text('Trust'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('project-rules-error')), findsOneWidget);
      expect(
        find.text(
          'Not sure the project trust change reached the Gateway. The rules '
          'were read again.',
        ),
        findsOneWidget,
      );
      expect(find.byType(SnackBar), findsNothing);
      final posts = g
          .sent('POST', '/api/workspaces/laptop%3Apirc/project-trust')
          .length;
      expect(posts, 1);
      final configReads = g
          .sent('GET', '/api/workspaces/laptop%3Apirc/project-config')
          .length;
      await tester.tap(find.byKey(const ValueKey('project-rules-check')));
      await tester.pumpAndSettle();
      expect(
        g.sent('GET', '/api/workspaces/laptop%3Apirc/project-config').length,
        greaterThan(configReads),
      );
      expect(
        g.sent('POST', '/api/workspaces/laptop%3Apirc/project-trust').length,
        posts,
      );
      expect(find.byKey(const ValueKey('project-rules-error')), findsNothing);
    },
  );

  appTest(
    'a delayed or failed project removal check keeps its notice and never removes twice',
    (tester) async {
      final calls = <MethodCall>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'HapticFeedback.vibrate') calls.add(call);
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      final g = await _project(tester);
      final originalRead = g.json.remove('GET /api/workspaces')!;
      Completer<ApiResponse?>? heldRead;
      g.routes.insert(0, (request) {
        if (request.method == 'GET' && request.path == '/api/workspaces') {
          final held = heldRead;
          return held != null ? held.future : reply(200, originalRead(request));
        }
        return null;
      });
      g.json['DELETE /api/workspaces/laptop%3Apirc'] = (_) =>
          throw const TransportException('response lost');
      await tester.tap(find.byTooltip('More actions').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove project…'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('project-error')), findsOneWidget);
      expect(calls, isEmpty);
      final deletes = g.sent('DELETE', '/api/workspaces/laptop%3Apirc').length;
      expect(deletes, 1);

      final pending = Completer<ApiResponse?>();
      heldRead = pending;
      final reads = g.sent('GET', '/api/workspaces').length;
      await tester.tap(find.byKey(const ValueKey('project-error-action')));
      await tester.pump();
      expect(g.sent('GET', '/api/workspaces').length, reads + 1);
      expect(find.byKey(const ValueKey('project-error')), findsOneWidget);
      expect(
        tester
            .widget<TextButton>(
              find.byKey(const ValueKey('project-error-action')),
            )
            .onPressed,
        isNull,
      );

      pending.completeError(const TransportException('still lost'));
      heldRead = null;
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('project-error')), findsOneWidget);
      expect(
        find.text(
          'Not sure the project was removed. Check the list; it was not '
          'removed again.',
        ),
        findsOneWidget,
      );
      expect(
        tester
            .widget<TextButton>(
              find.byKey(const ValueKey('project-error-action')),
            )
            .onPressed,
        isNotNull,
      );
      expect(g.sent('DELETE', '/api/workspaces/laptop%3Apirc').length, deletes);
      expect(calls, isEmpty);

      await tester.tap(find.byKey(const ValueKey('project-error-action')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('project-error')), findsNothing);
      expect(g.sent('DELETE', '/api/workspaces/laptop%3Apirc').length, deletes);
    },
  );

  appTest(
    'a delayed or failed resource check keeps its notice and never patches twice',
    (tester) async {
      final g = await _project(tester);
      await tester.tap(find.text('Resources'));
      await tester.pumpAndSettle();
      final originalRead = g.json.remove(
        'GET /api/workspaces/laptop%3Apirc/capabilities',
      )!;
      Completer<ApiResponse?>? heldRead;
      g.routes.insert(0, (request) {
        if (request.method == 'GET' &&
            request.path == '/api/workspaces/laptop%3Apirc/capabilities') {
          final held = heldRead;
          return held != null ? held.future : reply(200, originalRead(request));
        }
        return null;
      });
      g.json['PATCH /api/workspaces/laptop%3Apirc/capabilities'] = (_) =>
          throw const TransportException('response lost');
      await tester.tap(find.text('Search the web'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('project-resources-error')),
        findsOneWidget,
      );
      final patches = g
          .sent('PATCH', '/api/workspaces/laptop%3Apirc/capabilities')
          .length;
      expect(patches, 1);
      expect(
        tester
            .widget<GroupedSwitchRow>(
              find.widgetWithText(GroupedSwitchRow, 'Search the web'),
            )
            .onChanged,
        isNull,
      );

      final pending = Completer<ApiResponse?>();
      heldRead = pending;
      final reads = g
          .sent('GET', '/api/workspaces/laptop%3Apirc/capabilities')
          .length;
      await tester.tap(find.byKey(const ValueKey('project-resources-check')));
      await tester.pump();
      expect(
        g.sent('GET', '/api/workspaces/laptop%3Apirc/capabilities').length,
        reads + 1,
      );
      expect(
        find.byKey(const ValueKey('project-resources-error')),
        findsOneWidget,
      );
      expect(
        tester
            .widget<TextButton>(
              find.byKey(const ValueKey('project-resources-check')),
            )
            .onPressed,
        isNull,
      );
      expect(
        tester
            .widget<GroupedSwitchRow>(
              find.widgetWithText(GroupedSwitchRow, 'Search the web'),
            )
            .onChanged,
        isNull,
      );

      pending.completeError(const TransportException('still lost'));
      heldRead = null;
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('project-resources-error')),
        findsOneWidget,
      );
      expect(
        tester
            .widget<TextButton>(
              find.byKey(const ValueKey('project-resources-check')),
            )
            .onPressed,
        isNotNull,
      );
      expect(
        tester
            .widget<GroupedSwitchRow>(
              find.widgetWithText(GroupedSwitchRow, 'Search the web'),
            )
            .onChanged,
        isNull,
      );
      expect(
        g.sent('PATCH', '/api/workspaces/laptop%3Apirc/capabilities').length,
        patches,
      );

      await tester.tap(find.byKey(const ValueKey('project-resources-check')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('project-resources-error')),
        findsNothing,
      );
      expect(
        tester
            .widget<GroupedSwitchRow>(
              find.widgetWithText(GroupedSwitchRow, 'Search the web'),
            )
            .onChanged,
        isNotNull,
      );
      expect(
        g.sent('PATCH', '/api/workspaces/laptop%3Apirc/capabilities').length,
        patches,
      );
    },
  );

  appTest('a pending resource change ignores another tap and disposal', (
    tester,
  ) async {
    final g = await _project(tester);
    await tester.tap(find.text('Resources'));
    await tester.pumpAndSettle();
    g.json.remove('PATCH /api/workspaces/laptop%3Apirc/capabilities');
    final pending = Completer<ApiResponse?>();
    g.routes.insert(0, (request) {
      if (request.method == 'PATCH' &&
          request.path == '/api/workspaces/laptop%3Apirc/capabilities') {
        return pending.future;
      }
      return null;
    });
    await tester.tap(find.text('Search the web'));
    await tester.pump();
    expect(
      g.sent('PATCH', '/api/workspaces/laptop%3Apirc/capabilities'),
      hasLength(1),
    );
    await tester.tap(find.text('Search the web'), warnIfMissed: false);
    await tester.pump();
    expect(
      g.sent('PATCH', '/api/workspaces/laptop%3Apirc/capabilities'),
      hasLength(1),
    );
    await disposeApp(tester);
    pending.completeError(const TransportException('response lost'));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(
      g.sent('PATCH', '/api/workspaces/laptop%3Apirc/capabilities'),
      hasLength(1),
    );
  });

  appTest(
    'a delayed or failed trust check keeps its notice and never trusts twice',
    (tester) async {
      final g = await _project(tester);
      await tester.tap(find.text('Rules'));
      await tester.pumpAndSettle();
      final originalRead = g.json.remove(
        'GET /api/workspaces/laptop%3Apirc/project-config',
      )!;
      Completer<ApiResponse?>? heldRead;
      g.routes.insert(0, (request) {
        if (request.method == 'GET' &&
            request.path == '/api/workspaces/laptop%3Apirc/project-config') {
          final held = heldRead;
          return held != null ? held.future : reply(200, originalRead(request));
        }
        return null;
      });
      g.json['POST /api/workspaces/laptop%3Apirc/project-trust'] = (_) =>
          throw const TransportException('response lost');
      await tester.tap(find.text('Trust'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('project-rules-error')), findsOneWidget);
      final posts = g
          .sent('POST', '/api/workspaces/laptop%3Apirc/project-trust')
          .length;
      expect(posts, 1);
      expect(
        tester
            .widget<FilledButton>(
              find.ancestor(
                of: find.text('Trust'),
                matching: find.byType(FilledButton),
              ),
            )
            .onPressed,
        isNull,
      );

      final pending = Completer<ApiResponse?>();
      heldRead = pending;
      final reads = g
          .sent('GET', '/api/workspaces/laptop%3Apirc/project-config')
          .length;
      await tester.tap(find.byKey(const ValueKey('project-rules-check')));
      await tester.pump();
      expect(
        g.sent('GET', '/api/workspaces/laptop%3Apirc/project-config').length,
        reads + 1,
      );
      expect(find.byKey(const ValueKey('project-rules-error')), findsOneWidget);
      expect(
        tester
            .widget<TextButton>(
              find.byKey(const ValueKey('project-rules-check')),
            )
            .onPressed,
        isNull,
      );
      expect(
        tester
            .widget<FilledButton>(
              find.ancestor(
                of: find.text('Trust'),
                matching: find.byType(FilledButton),
              ),
            )
            .onPressed,
        isNull,
      );

      pending.completeError(const TransportException('still lost'));
      heldRead = null;
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('project-rules-error')), findsOneWidget);
      expect(
        tester
            .widget<TextButton>(
              find.byKey(const ValueKey('project-rules-check')),
            )
            .onPressed,
        isNotNull,
      );
      expect(
        tester
            .widget<FilledButton>(
              find.ancestor(
                of: find.text('Trust'),
                matching: find.byType(FilledButton),
              ),
            )
            .onPressed,
        isNull,
      );
      expect(
        g.sent('POST', '/api/workspaces/laptop%3Apirc/project-trust').length,
        posts,
      );

      await tester.tap(find.byKey(const ValueKey('project-rules-check')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('project-rules-error')), findsNothing);
      expect(
        tester
            .widget<FilledButton>(
              find.ancestor(
                of: find.text('Trust'),
                matching: find.byType(FilledButton),
              ),
            )
            .onPressed,
        isNotNull,
      );
      expect(
        g.sent('POST', '/api/workspaces/laptop%3Apirc/project-trust').length,
        posts,
      );
    },
  );

  appTest('a new project is a folder on a connected host', (tester) async {
    final g = FakeGateway();
    g.json['GET /api/sessions'] = (_) => {'sessions': <Object?>[]};
    g.json['GET /api/nodes'] = (_) => {
      'nodes': [
        {'id': 'laptop', 'workspaces': <Object?>[]},
      ],
    };
    g.json['POST /api/workspaces'] = (_) => reply(201, {
      'workspace': {
        'id': 'laptop:app',
        'hostId': 'h',
        'displayName': 'app',
        'mode': 'directory',
      },
    });
    await pumpApp(tester, gateway: g, location: '/work');
    await tester.tap(find.byTooltip('New project'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('project-host')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('laptop').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('project-name')), 'app');
    await tester.enterText(find.byKey(const Key('project-path')), '~/code/app');
    await tester.pump();
    await tester.tap(find.byKey(const Key('project-create')));
    await tester.pumpAndSettle();
    expect(g.sent('POST', '/api/workspaces').single.json, {
      'nodeId': 'laptop',
      'displayName': 'app',
      'path': '~/code/app',
    });
    expect(find.byType(ProjectScreen), findsOneWidget);
  });

  appTest('a host the Gateway lists as offline is not offered for a new '
      'project', (tester) async {
    final g = FakeGateway(capabilities: capabilitiesJson(offlineNodes: true));
    g.json['GET /api/sessions'] = (_) => {'sessions': <Object?>[]};
    g.json['GET /api/nodes'] = (_) => {
      'nodes': [
        {'id': 'laptop', 'online': true, 'workspaces': <Object?>[]},
        {'id': 'desktop', 'online': false, 'lastSeenAt': 1},
      ],
    };
    await pumpApp(tester, gateway: g, location: '/work');
    await tester.tap(find.byTooltip('New project'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('project-host')));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(PircOptionRow, 'laptop'), findsOneWidget);
    expect(find.widgetWithText(PircOptionRow, 'desktop'), findsNothing);
  });

  appTest('project actions cancel with Escape and return focus; selecting '
      'asks for confirmation once', (tester) async {
    final g = await _project(tester);
    final semantics = tester.ensureSemantics();
    g.json['DELETE /api/workspaces/laptop%3Apirc'] = (_) => reply(204);
    expect(find.bySemanticsLabel('More actions'), findsOneWidget);
    final trigger = find.byTooltip('More actions').last;
    await tester.tap(trigger);
    await tester.pumpAndSettle();
    expect(find.byKey(_menuKey), findsOneWidget);
    expect(find.bySemanticsLabel('Remove project…'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byKey(_menuKey), findsNothing);
    expect(find.byType(AlertDialog), findsNothing);
    expect(g.sent('DELETE', '/api/workspaces/laptop%3Apirc'), isEmpty);
    expect(
      FocusManager.instance.primaryFocus?.context
          ?.findAncestorWidgetOfExactType<PircActionMenu<String>>(),
      isNotNull,
    );

    await tester.tap(trigger);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(PircOptionRow, 'Remove project…'));
    await tester.pumpAndSettle();
    expect(find.text('Remove pirc mobile?'), findsOneWidget);
    expect(find.byKey(const ValueKey('pirc-sheet')), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Cancel'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('pirc-sheet')), findsNothing);
    expect(g.sent('DELETE', '/api/workspaces/laptop%3Apirc'), isEmpty);

    await tester.tap(trigger);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(PircOptionRow, 'Remove project…'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
    await tester.pumpAndSettle();
    expect(g.sent('DELETE', '/api/workspaces/laptop%3Apirc'), hasLength(1));
    expect(find.byType(ProjectScreen), findsNothing);
    semantics.dispose();
  });

  appTest('new project host select cancels, returns focus and selects once', (
    tester,
  ) async {
    final g = FakeGateway();
    g.json['GET /api/sessions'] = (_) => {'sessions': <Object?>[]};
    g.json['GET /api/nodes'] = (_) => {
      'nodes': [
        {'id': 'laptop', 'workspaces': <Object?>[]},
        {'id': 'desktop', 'workspaces': <Object?>[]},
      ],
    };
    g.json['POST /api/workspaces'] = (_) => reply(201, {
      'workspace': {
        'id': 'desktop:app',
        'hostId': 'h',
        'displayName': 'app',
        'mode': 'directory',
      },
    });
    await pumpApp(tester, gateway: g, location: '/work');
    await tester.tap(find.byTooltip('New project'));
    await tester.pumpAndSettle();
    final field = find.byKey(const Key('project-host'));
    final semantics = tester.ensureSemantics();
    expect(find.bySemanticsLabel('Host'), findsOneWidget);
    expect(
      tester.getSemantics(field),
      isSemantics(
        label: 'Host',
        value: 'Host',
        isButton: true,
        hasEnabledState: true,
        isEnabled: true,
        hasTapAction: true,
      ),
    );

    await tester.tap(field);
    await tester.pumpAndSettle();
    expect(find.byKey(_menuKey), findsOneWidget);
    expect(find.widgetWithText(PircOptionRow, 'laptop'), findsOneWidget);
    expect(find.widgetWithText(PircOptionRow, 'desktop'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byKey(_menuKey), findsNothing);
    expect(find.text('Host'), findsOneWidget);
    expect(find.text('desktop'), findsNothing);
    expect(
      FocusManager.instance.primaryFocus?.context
          ?.findAncestorWidgetOfExactType<PircSelectField<String>>(),
      isNotNull,
    );

    await tester.tap(field);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(PircOptionRow, 'desktop'));
    await tester.pumpAndSettle();
    expect(find.byKey(_menuKey), findsNothing);
    expect(find.text('desktop'), findsOneWidget);
    expect(
      tester.getSemantics(field),
      isSemantics(
        label: 'Host',
        value: 'desktop',
        isButton: true,
        hasEnabledState: true,
        isEnabled: true,
        hasTapAction: true,
      ),
    );
    expect(
      FocusManager.instance.primaryFocus?.context
          ?.findAncestorWidgetOfExactType<PircSelectField<String>>(),
      isNotNull,
    );
    semantics.dispose();
    await tester.enterText(find.byKey(const Key('project-name')), 'app');
    await tester.enterText(find.byKey(const Key('project-path')), '~/code/app');
    await tester.pump();
    await tester.tap(find.byKey(const Key('project-create')));
    await tester.pumpAndSettle();
    expect(g.sent('POST', '/api/workspaces').single.json, {
      'nodeId': 'desktop',
      'displayName': 'app',
      'path': '~/code/app',
    });
  });
}
