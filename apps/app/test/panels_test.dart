import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/connection/connection.dart';
import 'package:pirc_app/src/connection/connection_screens.dart';
import 'package:pirc_app/src/connection/hints.dart';
import 'package:pirc_app/src/platform/files.dart';
import 'package:pirc_app/src/platform/media.dart';
import 'package:pirc_app/src/router.dart';
import 'package:pirc_app/src/work/panels/browser_panel.dart';
import 'package:pirc_app/src/work/panels/files_panel.dart';
import 'package:pirc_app/src/work/panels/panel_container.dart';
import 'package:pirc_app/src/work/panels/terminal_panel.dart';
import 'package:pirc_app/src/work/work_conversation.dart';
import 'package:pirc_app/src/work/session_controller.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/fonts.dart';
import 'support/harness.dart';
import 'support/session_fixture.dart';

const _base = '/api/sessions/s2';
const _menuKey = ValueKey<String>('pirc-select-menu');

Iterable<FakeEventSocket> _browserSockets(dynamic s) =>
    (s.gateway!.sockets as List<FakeEventSocket>).where(
      (socket) => socket.target.path == '$_base/browser/stream',
    );

/// Panel replies with content.
final _full = <String, Object?>{
  'files': {
    'path': '',
    'entries': [
      {'name': 'lib', 'kind': 'dir'},
      {'name': 'README.md', 'kind': 'file', 'size': 12},
    ],
    'truncated': false,
  },
  'git/status': {
    'repo': true,
    'root': '',
    'branch': 'main',
    'upstream': 'origin/main',
    'ahead': 1,
    'behind': 0,
    'files': [
      {'path': 'a.dart', 'index': 'M', 'worktree': ' '},
      {'path': 'new.txt', 'index': '?', 'worktree': '?'},
    ],
    'truncated': false,
  },
  'terminals': {
    'terminals': [
      {
        'id': 'ab12cd34',
        'sessionId': 's2',
        'title': 'zsh',
        'cwd': '/w',
        'cols': 80,
        'rows': 24,
        'createdAt': 1,
        'exitCode': null,
        'exited': false,
      },
    ],
  },
  'panel/state': {
    'agentRunning': true,
    'backgroundTasks': [
      {'id': 't1', 'command': 'npm run dev', 'status': 'running'},
    ],
    'team': {'agents': <Object?>[]},
  },
  'panel/context': {
    'agentRunning': true,
    'source': 'live',
    'snapshot': {
      'model': {'provider': 'anthropic', 'id': 'opus', 'contextWindow': 200000},
      'sections': [
        {
          'id': 's',
          'title': 'System prompt',
          'text': 'You are pi.',
          'estimatedTokens': 5,
        },
      ],
      'tools': <Object?>[],
      'usage': {
        'estimatedInput': 1200,
        'buckets': {'system': 5},
      },
    },
  },
  'checkpoints': {
    'version': 1,
    'enabled': true,
    'captures': [
      {
        'id': 'cap1',
        'coverage': 'full',
        'pinned': false,
        'created': 1,
        'operations': [
          {'id': 'op1', 'path': 'a.dart', 'tool': 'edit', 'state': 'observed'},
        ],
      },
    ],
    'jobs': <Object?>[],
    'more': false,
  },
};

/// Empty replies.
final _empty = <String, Object?>{
  'files': {'path': '', 'entries': <Object?>[], 'truncated': false},
  'git/status': {'repo': true, 'files': <Object?>[], 'ahead': 0, 'behind': 0},
  'terminals': {'terminals': <Object?>[]},
  'panel/state': {
    'backgroundTasks': <Object?>[],
    'team': {'agents': <Object?>[]},
  },
  'panel/context': null,
  'checkpoints': {
    'enabled': true,
    'captures': <Object?>[],
    'jobs': <Object?>[],
  },
};

/// The route each panel reads first, and its empty text.
const _panels = {
  PanelSection.files: ('files', 'This folder is empty.'),
  PanelSection.git: ('git/status', 'No changes.'),
  PanelSection.terminal: ('terminals', 'No terminals.'),
  PanelSection.tasks: ('panel/state', 'No background tasks or teammates.'),
  PanelSection.context: (
    'panel/context',
    'Send a message first to see its context.',
  ),
  PanelSection.checkpoints: ('checkpoints', 'No checkpoints yet.'),
};

Future<FixtureSession> _open(
  WidgetTester tester,
  PanelSection section, {
  Map<String, Object?>? replies,
  Map<String, Object?>? lease,
  double width = 1300,
  List overrides = const [],
  FutureOr<ApiResponse?> Function(ApiRequest request)? route,
  bool settle = true,
  Map<String, Object> socketErrors = const {},
  MediaPlayers? media,
  FilesPlatform? files,
  double height = 900,
  Saved? saved,
}) async {
  final s = FixtureSession('joined-mid-stream.json')..lease = lease;
  final gateway = s.install();
  gateway.connectErrors.addAll(socketErrors);
  s.gateway = gateway;
  if (route != null) gateway.routes.add(route);
  gateway.routes.add((request) {
    if (!request.path.startsWith('$_base/')) return null;
    final rest = request.path.substring(_base.length + 1);
    final data = (replies ?? _full);
    if (!data.containsKey(rest)) return null;
    final value = data[rest];
    if (rest == 'panel/context' && value == null) {
      return apiError(404, 'no_context', 'Send a message first');
    }
    return reply(200, value);
  });
  await pumpApp(
    tester,
    gateway: gateway,
    width: width,
    height: height,
    location: '/work?open=s2&side=panel:${section.name}',
    saved: saved,
    overrides: [
      terminalPollProvider.overrideWithValue(const Duration(milliseconds: 10)),
      ...overrides,
    ],
    settle: settle,
    media: media,
    files: files,
  );
  if (!settle) {
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }
  return s;
}

Uri _panelLocation(ProviderContainer container) =>
    container.read(routerProvider).routeInformationProvider.value.uri;

bool _workInputFocused(WidgetTester tester) {
  final field = find.byKey(const Key('composer-field'), skipOffstage: false);
  final editable = find.descendant(
    of: field,
    matching: find.byType(EditableText, skipOffstage: false),
    skipOffstage: false,
  );
  if (editable.evaluate().isEmpty) return false;
  return tester.widget<EditableText>(editable.first).focusNode.hasFocus;
}

void _expectHiddenWorkInput(WidgetTester tester) {
  final field = find.byKey(const Key('composer-field'), skipOffstage: false);
  expect(field, findsOneWidget, reason: 'the work composer stays mounted');
  bool any<T extends Widget>(bool Function(T) test) => tester
      .widgetList<T>(
        find.ancestor(of: field, matching: find.byType(T, skipOffstage: false)),
      )
      .any(test);
  expect(
    any<ExcludeSemantics>((widget) => widget.excluding),
    isTrue,
    reason: 'hidden input is excluded from semantics',
  );
  expect(
    any<ExcludeFocus>((widget) => widget.excluding),
    isTrue,
    reason: 'hidden input cannot take focus',
  );
  expect(
    any<IgnorePointer>((widget) => widget.ignoring),
    isTrue,
    reason: 'hidden input cannot take a tap',
  );
}

void _installFiles(FakeGateway gateway, int extraFiles) {
  gateway.routes.add((request) {
    if (request.path == '$_base/files') {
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
      return reply(200, {
        'path': '',
        'entries': [
          {'name': 'lib', 'kind': 'dir'},
          {'name': 'README.md', 'kind': 'file', 'size': 12},
          for (var i = 0; i < extraFiles; i++)
            {'name': 'note-$i.txt', 'kind': 'file', 'size': 12},
        ],
        'truncated': false,
      });
    }
    if (request.path == '$_base/files/content') {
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
}

Future<(FixtureSession, ProviderContainer)> _openFiles(
  WidgetTester tester, {
  required double width,
  required double height,
  int extraFiles = 40,
}) async {
  final s = FixtureSession('joined-mid-stream.json');
  final gateway = s.install();
  s.gateway = gateway;
  _installFiles(gateway, extraFiles);
  final container = await pumpApp(
    tester,
    gateway: gateway,
    width: width,
    height: height,
    location: '/work?open=s2&side=panel:files',
  );
  return (s, container);
}

Future<ProviderContainer> _openWork(
  WidgetTester tester, {
  required double width,
  double height = 900,
  int extraFiles = 4,
}) async {
  final s = FixtureSession('joined-mid-stream.json');
  final gateway = s.install();
  _installFiles(gateway, extraFiles);
  return pumpApp(
    tester,
    gateway: gateway,
    width: width,
    height: height,
    location: '/work?open=s2',
  );
}

void main() {
  group('the container', () {
    for (final (width, beside) in [
      (375.0, false),
      (700.0, false),
      (1000.0, false),
      (1300.0, true),
    ]) {
      appTest(
        '$width wide: ${beside ? 'beside' : 'in place of'} the conversation',
        (tester) async {
          await _open(tester, PanelSection.files, width: width);
          final panels = tester.getRect(find.byType(PanelContainer));
          expect(panels.width, beside ? 400 : greaterThan(width * 0.6));
          expect(find.text('README.md'), findsOneWidget);
          // Tabs switch the section; "More" holds Context and Checkpoints.
          await tester.tap(find.text('Git'));
          await tester.pumpAndSettle();
          expect(find.text('main'), findsOneWidget);
          await tester.tap(find.byTooltip('More'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Context').last);
          await tester.pumpAndSettle();
          expect(find.text('System prompt'), findsOneWidget);
          await tester.tap(find.byTooltip('Close'));
          await tester.pumpAndSettle();
          expect(find.byType(PanelContainer), findsNothing);
        },
      );
    }

    for (final (width, bodyWidth) in [(375.0, 375.0), (700.0, 623.0)]) {
      appTest('$width wide: work side stays a full page with no barrier or '
          'scrim over the rail', (tester) async {
        final container = await _openWork(tester, width: width, extraFiles: 4);
        const composerKey = Key('composer-field');
        final composer = find.byKey(composerKey);
        await tester.tap(composer);
        await tester.enterText(composer, 'Hidden work draft');
        await tester.pump();
        expect(_workInputFocused(tester), isTrue);
        await tester.tap(find.byTooltip('Panels'));
        await tester.pumpAndSettle();
        expect(_panelLocation(container).queryParameters, {
          'open': 's2',
          'side': 'panel:files',
        });
        expect(find.byType(PanelContainer), findsOneWidget);
        expect(
          tester.getSize(find.byType(PanelContainer)).width,
          closeTo(bodyWidth, 1),
          reason: 'the panel fills the page, not the 440 side width',
        );
        expect(find.byKey(PircSideKeys.barrier), findsNothing);
        expect(find.byKey(PircSideKeys.scrim), findsNothing);
        final scaffold = tester.widget<AdaptiveScaffold>(
          find.byType(AdaptiveScaffold),
        );
        expect(scaffold.sideFullPage, isTrue);
        expect(scaffold.onSideDismiss, isNull);
        _expectHiddenWorkInput(tester);
        expect(
          _workInputFocused(tester),
          isFalse,
          reason: 'the hidden input loses focus',
        );
        expect(
          tester
              .widget<TextField>(find.byKey(composerKey, skipOffstage: false))
              .controller!
              .text,
          'Hidden work draft',
        );
        await tester.tap(find.byTooltip('Close'));
        await tester.pumpAndSettle();
        expect(find.byType(PanelContainer), findsNothing);
        expect(find.byKey(composerKey), findsOneWidget);
        expect(
          tester.widget<TextField>(find.byKey(composerKey)).controller!.text,
          'Hidden work draft',
        );
      });
    }

    appTest('files read the new folder after an environment switch', (
      tester,
    ) async {
      final (fixture, container) = await _openFiles(
        tester,
        width: 1300,
        height: 900,
        extraFiles: 0,
      );
      Map<String, Object?> binding(int generation) => {
        'version': 1,
        'membership': {'revision': 1, 'legacyWorkspaceId': 'laptop:pirc'},
        'execution': {
          'generation': generation,
          'workspaceId': 'laptop:pirc',
          'nodeId': 'laptop',
          'modeId': 'default',
        },
      };
      final session = fixture.snapshot['session']! as Map<String, Object?>;
      Future<void> reload(int generation) async {
        session['binding'] = binding(generation);
        await container.read(sessionControllerProvider('s2').notifier).reload();
        await tester.pumpAndSettle();
      }

      await reload(1);
      await tester.tap(find.text('lib'));
      await tester.pumpAndSettle();
      expect(find.text('/ lib'), findsOneWidget);
      final gateway = fixture.gateway!;
      int roots() => gateway.requests
          .where((r) => r.path == '$_base/files' && r.query['path'] == null)
          .length;
      final before = roots();
      await reload(2);
      expect(find.text('/ lib'), findsNothing);
      expect(roots(), greaterThan(before));
    });

    appTest('files: folder path, listing scroll, opened file and content '
        'survive 700→1000→1300→700', (tester) async {
      final (_, container) = await _openFiles(
        tester,
        width: 700,
        height: 600,
        extraFiles: 40,
      );
      expect(find.byType(PanelContainer), findsOneWidget);
      expect(
        tester.getSize(find.byType(PanelContainer)).width,
        closeTo(623, 1),
      );
      await tester.tap(find.text('lib'));
      await tester.pumpAndSettle();
      expect(find.text('/ lib'), findsOneWidget);
      final listing = find.descendant(
        of: find.byType(FilesPanel),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Scrollable &&
              widget.axisDirection == AxisDirection.down,
        ),
      );
      expect(listing, findsOneWidget);
      await tester.drag(listing, const Offset(0, -240));
      await tester.pumpAndSettle();
      final listingState = tester.state<ScrollableState>(listing);
      final listingPixels = listingState.position.pixels;
      expect(listingPixels, greaterThan(0));
      expect(_panelLocation(container).queryParameters, {
        'open': 's2',
        'side': 'panel:files',
      });

      for (final (width, panelWidth) in [
        (1000.0, 602.0),
        (1300.0, 400.0),
        (700.0, 623.0),
      ]) {
        tester.view.physicalSize = Size(width, 600);
        await tester.pumpAndSettle();
        expect(_panelLocation(container).queryParameters, {
          'open': 's2',
          'side': 'panel:files',
        }, reason: '$width location');
        expect(tester.takeException(), isNull, reason: '$width');
        expect(
          tester.getSize(find.byType(PanelContainer)).width,
          closeTo(panelWidth, 1),
          reason: '$width panel width',
        );
        expect(find.text('/ lib'), findsOneWidget, reason: '$width path');
        expect(
          identical(tester.state<ScrollableState>(listing), listingState),
          isTrue,
          reason: '$width listing element',
        );
        expect(
          listingState.position.pixels,
          closeTo(listingPixels, 0.5),
          reason: '$width listing scroll',
        );
      }

      // Open a file from the folder and check its path and content over the
      // same width changes.
      await tester.drag(listing, const Offset(0, 300));
      await tester.pumpAndSettle();
      await tester.tap(find.text('main.dart'));
      await tester.pumpAndSettle();
      expect(find.text('void main() {}'), findsOneWidget);
      expect(find.text('/ lib'), findsOneWidget);
      for (final width in [1000.0, 1300.0, 700.0]) {
        tester.view.physicalSize = Size(width, 600);
        await tester.pumpAndSettle();
        expect(_panelLocation(container).queryParameters, {
          'open': 's2',
          'side': 'panel:files',
        }, reason: '$width location');
        expect(find.text('void main() {}'), findsOneWidget, reason: '$width');
        expect(find.text('/ lib'), findsOneWidget, reason: '$width path');
      }
    });
  });

  appTest('the panel tabs are in Chinese', (tester) async {
    await _open(
      tester,
      PanelSection.files,
      saved: Saved(
        prefs: {
          PrefKeys.gatewayUrl: 'https://gateway.test/',
          PrefKeys.language: 'zh-TW',
        },
      ),
    );
    expect(find.text('任務'), findsOneWidget);
    await tester.tap(find.byTooltip('更多'));
    await tester.pumpAndSettle();
    expect(find.text('上下文'), findsOneWidget);
  });

  group('tab labels', () {
    for (final language in ['en', 'zh-TW']) {
      for (final width in [375.0, 768.0, 1000.0, 1300.0]) {
        appTest('are whole with Checkpoints open at $width in $language', (
          tester,
        ) async {
          await tester.runAsync(loadReadingFonts);
          await _open(
            tester,
            PanelSection.checkpoints,
            width: width,
            saved: Saved(
              prefs: {
                PrefKeys.gatewayUrl: 'https://gateway.test/',
                PrefKeys.language: language,
              },
            ),
            replies: const {
              'checkpoints': {
                'enabled': true,
                'captures': <Object>[],
                'jobs': <Object>[],
              },
            },
          );
          final tabs = find.byType(PanelTabs<PanelSection>);
          final labels = find.descendant(
            of: tabs,
            matching: find.byType(RichText),
          );
          for (final element in labels.evaluate()) {
            final paragraph = element.renderObject! as RenderParagraph;
            expect(
              paragraph.didExceedMaxLines,
              isFalse,
              reason: paragraph.text.toPlainText(),
            );
          }
        });
      }
    }
  });

  group('states', () {
    for (final MapEntry(key: section, value: (rest, emptyText))
        in _panels.entries) {
      appTest('${section.name}: loading', (tester) async {
        final never = Completer<ApiResponse?>();
        await _open(
          tester,
          section,
          route: (r) => r.path == '$_base/$rest' ? never.future : null,
          settle: false,
        );
        expect(
          find.descendant(
            of: find.byType(PanelContainer),
            matching: find.byType(PircProgress),
          ),
          findsOneWidget,
        );
        expect(
          tester.widget<PircProgress>(find.byType(PircProgress)).size,
          PircProgressSize.block,
        );
        never.complete(reply(200, _full[rest]));
        await tester.pumpAndSettle();
      });

      appTest('${section.name}: empty', (tester) async {
        await _open(tester, section, replies: _empty);
        expect(find.text(emptyText), findsOneWidget);
      });

      appTest('${section.name}: failed, then retried', (tester) async {
        var fail = true;
        final s = await _open(
          tester,
          section,
          route: (r) => r.path == '$_base/$rest' && fail
              ? apiError(500, 'internal', 'boom')
              : null,
        );
        expect(find.text('This panel could not be loaded.'), findsOneWidget);
        fail = false;
        await tester.tap(find.text('Try again'));
        await tester.pumpAndSettle();
        expect(find.text('This panel could not be loaded.'), findsNothing);
        expect(s.gateway!.sent('GET', '$_base/$rest').length, greaterThan(1));
      });

      appTest('${section.name}: offline', (tester) async {
        final never = Completer<ApiResponse?>();
        await _open(
          tester,
          section,
          route: (r) => r.path == '$_base/$rest' ? never.future : null,
          settle: false,
          overrides: [
            appConnectionStateProvider.overrideWithValue(
              AppConnectionState.offline,
            ),
          ],
        );
        expect(
          find.text('Offline. This panel loads when the Gateway is reachable.'),
          findsOneWidget,
        );
        never.complete(reply(200, _full[rest]));
        await tester.pumpAndSettle();
      });
    }

    appTest('terminal: read-only without the lease', (tester) async {
      await _open(
        tester,
        PanelSection.terminal,
        lease: {'clientId': 'other-phone', 'generation': 3},
      );
      expect(
        find.text('Read only: another device controls this work.'),
        findsOneWidget,
      );
      final create = tester.widget<FilledButton>(
        find.ancestor(
          of: find.text('New terminal'),
          matching: find.byType(FilledButton),
        ),
      );
      expect(create.onPressed, isNull);
    });

    appTest('tasks: read-only without the lease; Stop is disabled', (
      tester,
    ) async {
      await _open(
        tester,
        PanelSection.tasks,
        lease: {'clientId': 'other-phone', 'generation': 3},
        route: (r) => r.path == '$_base/panel/background/t1'
            ? reply(200, {
                'task': {'id': 't1', 'status': 'running'},
                'output': 'listening on :5173',
              })
            : null,
      );
      await tester.tap(find.text('npm run dev'));
      await tester.pumpAndSettle();
      expect(find.text('listening on :5173'), findsOneWidget);
      expect(
        find.text('Read only: another device controls this work.'),
        findsOneWidget,
      );
      final stop = tester.widget<TextButton>(
        find.ancestor(
          of: find.text('Stop'),
          matching: find.byWidgetPredicate((w) => w is TextButton),
        ),
      );
      expect(stop.onPressed, isNull);
    });

    appTest(
      'tasks: an unknown stop says so, checks the task and never stops twice',
      (tester) async {
        final s = await _open(
          tester,
          PanelSection.tasks,
          route: (r) {
            if (r.path == '$_base/panel/background/t1') {
              return reply(200, {
                'task': {'id': 't1', 'status': 'running'},
                'output': 'listening on :5173',
              });
            }
            if (r.method == 'POST' &&
                r.path == '$_base/panel/background/t1/stop') {
              throw const TransportException('response lost');
            }
            return null;
          },
        );
        await tester.tap(find.text('npm run dev'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Stop'));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('task-stop-error')), findsOneWidget);
        expect(
          find.text(
            'Not sure the stop reached the host. Check the task\'s current '
            'state; it was not stopped again.',
          ),
          findsOneWidget,
        );
        expect(find.text('Check status'), findsOneWidget);
        expect(find.text('Try again'), findsNothing);
        expect(find.byType(SnackBar), findsNothing);
        final posts = s.gateway!
            .sent('POST', '$_base/panel/background/t1/stop')
            .length;
        expect(posts, 1);
        final reads = s.gateway!
            .sent('GET', '$_base/panel/background/t1')
            .length;
        await tester.tap(find.byKey(const ValueKey('task-stop-action')));
        await tester.pumpAndSettle();
        expect(
          s.gateway!.sent('GET', '$_base/panel/background/t1').length,
          greaterThan(reads),
        );
        expect(
          s.gateway!.sent('POST', '$_base/panel/background/t1/stop').length,
          posts,
        );
        expect(find.byKey(const ValueKey('task-stop-error')), findsNothing);
        expect(find.text('Stop'), findsOneWidget);
      },
    );

    appTest(
      'tasks: a delayed or failed check keeps the unknown stop and never stops again',
      (tester) async {
        Completer<ApiResponse?>? heldRead;
        final s = await _open(
          tester,
          PanelSection.tasks,
          route: (r) {
            if (r.path == '$_base/panel/background/t1') {
              final held = heldRead;
              return held != null
                  ? held.future
                  : reply(200, {
                      'task': {'id': 't1', 'status': 'running'},
                      'output': 'listening on :5173',
                    });
            }
            if (r.method == 'POST' &&
                r.path == '$_base/panel/background/t1/stop') {
              throw const TransportException('response lost');
            }
            return null;
          },
        );
        await tester.tap(find.text('npm run dev'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Stop'));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('task-stop-error')), findsOneWidget);
        final posts = s.gateway!
            .sent('POST', '$_base/panel/background/t1/stop')
            .length;
        expect(posts, 1);
        Finder stop() => find.ancestor(
          of: find.text('Stop'),
          matching: find.byType(TextButton),
        );
        expect(tester.widget<TextButton>(stop()).onPressed, isNull);

        final pending = Completer<ApiResponse?>();
        heldRead = pending;
        final reads = s.gateway!
            .sent('GET', '$_base/panel/background/t1')
            .length;
        await tester.tap(find.byKey(const ValueKey('task-stop-action')));
        await tester.pump();
        expect(
          s.gateway!.sent('GET', '$_base/panel/background/t1').length,
          reads + 1,
        );
        expect(find.byKey(const ValueKey('task-stop-error')), findsOneWidget);
        expect(
          tester
              .widget<TextButton>(
                find.byKey(const ValueKey('task-stop-action')),
              )
              .onPressed,
          isNull,
        );
        expect(tester.widget<TextButton>(stop()).onPressed, isNull);

        pending.completeError(const TransportException('still lost'));
        heldRead = null;
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('task-stop-error')), findsOneWidget);
        expect(
          find.text(
            'Not sure the stop reached the host. Check the task\'s current '
            'state; it was not stopped again.',
          ),
          findsOneWidget,
        );
        expect(
          tester
              .widget<TextButton>(
                find.byKey(const ValueKey('task-stop-action')),
              )
              .onPressed,
          isNotNull,
        );
        expect(tester.widget<TextButton>(stop()).onPressed, isNull);
        expect(
          s.gateway!.sent('POST', '$_base/panel/background/t1/stop').length,
          posts,
        );

        await tester.tap(find.byKey(const ValueKey('task-stop-action')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('task-stop-error')), findsNothing);
        expect(tester.widget<TextButton>(stop()).onPressed, isNotNull);
        expect(
          s.gateway!.sent('POST', '$_base/panel/background/t1/stop').length,
          posts,
        );
      },
    );

    appTest('tasks: a pending stop ignores another tap and disposal', (
      tester,
    ) async {
      final pending = Completer<ApiResponse?>();
      final s = await _open(
        tester,
        PanelSection.tasks,
        route: (r) {
          if (r.path == '$_base/panel/background/t1') {
            return reply(200, {
              'task': {'id': 't1', 'status': 'running'},
              'output': 'listening on :5173',
            });
          }
          if (r.method == 'POST' &&
              r.path == '$_base/panel/background/t1/stop') {
            return pending.future;
          }
          return null;
        },
      );
      await tester.tap(find.text('npm run dev'));
      await tester.pumpAndSettle();
      final stop = find.ancestor(
        of: find.text('Stop'),
        matching: find.byType(TextButton),
      );
      await tester.tap(stop);
      await tester.pump();
      expect(
        s.gateway!.sent('POST', '$_base/panel/background/t1/stop'),
        hasLength(1),
      );
      await tester.tap(stop, warnIfMissed: false);
      await tester.pump();
      expect(
        s.gateway!.sent('POST', '$_base/panel/background/t1/stop'),
        hasLength(1),
      );
      await disposeApp(tester);
      pending.completeError(const TransportException('response lost'));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(
        s.gateway!.sent('POST', '$_base/panel/background/t1/stop'),
        hasLength(1),
      );
    });

    appTest('checkpoints: read-only without the lease; Recover is disabled', (
      tester,
    ) async {
      final s = await _open(
        tester,
        PanelSection.checkpoints,
        lease: {'clientId': 'other-phone', 'generation': 3},
        route: (r) => r.path == '$_base/checkpoints/cap1/preview'
            ? reply(200, {
                'version': 1,
                'revision': 'rev1',
                'copiedBytes': 10,
                'exclusions': <String, Object?>{},
              })
            : null,
      );
      await tester.tap(find.textContaining('1 files'));
      await tester.pumpAndSettle();
      expect(
        find.text('Read only: another device controls this work.'),
        findsOneWidget,
      );
      // A preview only reads, so it stays open to every device.
      await tester.tap(find.text('Preview').last);
      await tester.pumpAndSettle();
      final recover = tester.widget<FilledButton>(
        find.ancestor(
          of: find.text('Recover'),
          matching: find.byType(FilledButton),
        ),
      );
      expect(recover.onPressed, isNull);
      expect(
        s.gateway!.sent('POST', '$_base/checkpoints/cap1/recoveries'),
        isEmpty,
      );
    });

    appTest('browser: before any state, nothing is open', (tester) async {
      await _open(tester, PanelSection.browser);
      // The socket opened but sent no state yet.
      expect(find.text('No browser is open for this work.'), findsOneWidget);
    });

    appTest('browser: a refusing stream says the browser is unavailable', (
      tester,
    ) async {
      final s = await _open(tester, PanelSection.browser);
      s.gateway!.socket('$_base/browser/stream')!.serverClose(4403);
      await tester.pumpAndSettle();
      expect(
        find.text('The browser is not available on this host.'),
        findsOneWidget,
      );
    });

    appTest('browser: a cut stream says so and attaches again', (tester) async {
      final s = await _open(tester, PanelSection.browser);
      s.gateway!.socket('$_base/browser/stream')!.serverClose(1011);
      await tester.pump(const Duration(milliseconds: 10));
      await tester.pump();
      expect(find.text('Disconnected. Reconnecting…'), findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
      s.gateway!.socket('$_base/browser/stream')!.push({
        'type': 'state',
        'state': {'url': 'about:blank', 'mode': 'agent'},
      });
      await tester.pumpAndSettle();
      expect(find.text('Disconnected. Reconnecting…'), findsNothing);
    });

    appTest('browser: a refused stream shows the reason', (tester) async {
      await _open(
        tester,
        PanelSection.browser,
        socketErrors: {
          '$_base/browser/stream': const ApiError(
            503,
            'node_offline',
            'Host is offline',
          ),
        },
      );
      expect(find.text('Host is offline'), findsOneWidget);
    });

    for (final (status, panel, text) in [
      (403, PanelSection.browser, 'The browser is not available on this host.'),
      (404, PanelSection.browser, 'The browser is not available on this host.'),
    ]) {
      appTest('browser: a $status on the stream is not tried again', (
        tester,
      ) async {
        final s = await _open(
          tester,
          panel,
          socketErrors: {
            '$_base/browser/stream': EventSocketRefused(
              status,
              'Event socket refused ($status)',
            ),
          },
        );
        expect(find.text(text), findsOneWidget);
        expect(find.text('Disconnected. Reconnecting…'), findsNothing);
        s.gateway!.connectErrors.clear();
        await tester.pump(const Duration(minutes: 1));
        await tester.pumpAndSettle();
        expect(_browserSockets(s), isEmpty);
      });
    }

    appTest('browser: no answer and a server error are tried again', (
      tester,
    ) async {
      final s = await _open(
        tester,
        PanelSection.browser,
        socketErrors: {
          '$_base/browser/stream': const EventSocketRefused(
            502,
            'Event socket refused (502)',
          ),
        },
      );
      expect(find.text('Disconnected. Reconnecting…'), findsOneWidget);
      s.gateway!.connectErrors.clear();
      await tester.pump(const Duration(minutes: 1));
      await tester.pump();
      expect(_browserSockets(s), hasLength(1));
    });

    appTest('browser: an attempt with no answer is given up and repeated', (
      tester,
    ) async {
      final s = await _open(tester, PanelSection.browser);
      s.gateway!.connectGate = Completer<void>();
      s.gateway!.socket('$_base/browser/stream')!.serverClose(1011);
      await tester.pump(const Duration(seconds: 2));
      expect(_browserSockets(s), hasLength(2));
      await tester.pump(const Duration(seconds: 15));
      await tester.pump(const Duration(seconds: 40));
      expect(_browserSockets(s).length, greaterThan(2));
      s.gateway!.connectGate!.complete();
      s.gateway!.connectGate = null;
      await tester.pumpAndSettle();
    });

    appTest('browser: coming back to the app tries at once', (tester) async {
      final s = await _open(tester, PanelSection.browser);
      s.gateway!.connectErrors['$_base/browser/stream'] =
          const EventSocketRefused(503, 'Event socket refused (503)');
      s.gateway!.socket('$_base/browser/stream')!.serverClose(1011);
      await tester.pump();
      // Long enough for the backoff to grow past the next step.
      await tester.pump(const Duration(minutes: 2));
      await tester.pump(const Duration(minutes: 2));
      s.gateway!.connectErrors.clear();
      final before = _browserSockets(s).length;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(_browserSockets(s).length, before + 1);
    });

    appTest('browser: a 401 on the stream opens pairing', (tester) async {
      await _open(
        tester,
        PanelSection.browser,
        socketErrors: {
          '$_base/browser/stream': const EventSocketRefused(
            401,
            'Event socket refused (401)',
          ),
        },
      );
      expect(find.byType(PairingScreen), findsOneWidget);
    });

    appTest('terminal: a 426 on the stream opens the update screen', (
      tester,
    ) async {
      final terminal = (_full['terminals']! as Map)['terminals'][0];
      await _open(
        tester,
        PanelSection.terminal,
        route: (r) => r.method == 'POST' && r.path == '$_base/terminals'
            ? reply(200, {'terminal': terminal})
            : null,
        socketErrors: {
          '$_base/terminals/ab12cd34/stream': const EventSocketRefused(
            426,
            'Event socket refused (426)',
          ),
        },
      );
      await tester.tap(find.text('New terminal'));
      await tester.pumpAndSettle();
      expect(find.byType(UpgradeScreen), findsOneWidget);
    });

    appTest('browser: open, waiting for the first frame', (tester) async {
      final s = await _open(tester, PanelSection.browser);
      s.gateway!.socket('$_base/browser/stream')!.push({
        'type': 'state',
        'state': {'active': true, 'url': 'https://example.test/'},
      });
      await tester.pumpAndSettle();
      expect(find.text('Waiting for the page…'), findsOneWidget);
    });

    appTest('browser: an error frame is shown', (tester) async {
      final s = await _open(tester, PanelSection.browser);
      final stream = s.gateway!.socket('$_base/browser/stream')!;
      stream
        ..push({
          'type': 'state',
          'state': {'active': true, 'url': 'https://example.test/'},
        })
        ..push({'type': 'error', 'message': 'Navigation failed'});
      await tester.pumpAndSettle();
      expect(find.text('Navigation failed'), findsOneWidget);
    });

    appTest('browser: read-only without the lease', (tester) async {
      final s = await _open(
        tester,
        PanelSection.browser,
        lease: {'clientId': 'other-phone', 'generation': 3},
      );
      s.gateway!.socket('$_base/browser/stream')!.push({
        'type': 'state',
        'state': {
          'active': true,
          'url': 'https://example.test/',
          'mode': 'agent',
        },
      });
      await tester.pumpAndSettle();
      expect(
        find.text('Read only: another device controls this work.'),
        findsOneWidget,
      );
      final take = tester.widget<FilledButton>(
        find.byKey(const Key('browser-control')),
      );
      expect(take.onPressed, isNull);
      expect(find.text('Take control'), findsOneWidget);
    });
  });

  appTest('panel_changed for a section reads that panel again', (tester) async {
    final s = await _open(tester, PanelSection.context);
    final before = s.gateway!.sent('GET', '$_base/panel/context').length;
    s.gateway!.socket('/api/events')!.push({
      'sessionId': 's2',
      'epoch': 1,
      'sequence': 5,
      'type': 'pi_event',
      'timestamp': 1,
      'data': {
        'type': 'panel_changed',
        'sections': ['context'],
      },
    });
    await tester.pumpAndSettle();
    expect(s.gateway!.sent('GET', '$_base/panel/context').length, before + 1);
  });

  for (final (section, route) in [
    (PanelSection.files, 'files'),
    (PanelSection.git, 'git/status'),
    (PanelSection.terminal, 'terminals'),
  ]) {
    appTest('${section.name} reads again on any panel_changed and run end', (
      tester,
    ) async {
      final s = await _open(tester, section);
      int count() => s.gateway!.sent('GET', '$_base/$route').length;
      final before = count();
      final events = s.gateway!.socket('/api/events')!;
      events.push({
        'sessionId': 's2',
        'epoch': 1,
        'sequence': 5,
        'type': 'pi_event',
        'timestamp': 1,
        'data': {
          'type': 'panel_changed',
          'sections': ['background'],
        },
      });
      await tester.pumpAndSettle();
      expect(count(), before + 1);
      events.push({
        'sessionId': 's2',
        'epoch': 1,
        'sequence': 6,
        'type': 'pi_event',
        'timestamp': 2,
        'data': {'type': 'agent_settled'},
      });
      await tester.pumpAndSettle();
      expect(count(), greaterThanOrEqualTo(before + 2));
    });
  }

  appTest('files: a folder opens, then a file', (tester) async {
    final s = await _open(
      tester,
      PanelSection.files,
      route: (r) {
        if (r.path == '$_base/files' && r.query['path'] == 'lib') {
          return reply(200, {
            'path': 'lib',
            'entries': [
              {'name': 'main.dart', 'kind': 'file', 'size': 20},
            ],
          });
        }
        if (r.path == '$_base/files/content') {
          return reply(200, {
            'path': r.query['path'],
            'size': 20,
            'binary': false,
            'truncated': false,
            'content': 'void main() {}',
          });
        }
        return null;
      },
    );
    await tester.tap(find.text('lib'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('main.dart'));
    await tester.pumpAndSettle();
    expect(find.text('void main() {}'), findsOneWidget);
    expect(s.gateway!.sent('GET', '$_base/files/content').single.query, {
      'path': 'lib/main.dart',
    });
  });

  appTest('files: Back leaves the file, then the folder, then the panel', (
    tester,
  ) async {
    await _open(
      tester,
      PanelSection.files,
      width: 375,
      route: (r) {
        if (r.path == '$_base/files' && r.query['path'] == 'lib') {
          return reply(200, {
            'path': 'lib',
            'entries': [
              {'name': 'main.dart', 'kind': 'file', 'size': 20},
            ],
          });
        }
        if (r.path == '$_base/files/content') {
          return reply(200, {
            'path': r.query['path'],
            'size': 20,
            'binary': false,
            'truncated': false,
            'content': 'void main() {}',
          });
        }
        return null;
      },
    );
    await tester.tap(find.text('lib'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('main.dart'));
    await tester.pumpAndSettle();
    expect(find.text('void main() {}'), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('void main() {}'), findsNothing);
    expect(find.text('main.dart'), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('README.md'), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(PanelContainer), findsNothing);
    expect(find.byType(WorkConversation), findsOneWidget);
  });

  for (final (code, message) in [
    (
      'isolated_terminal_unavailable',
      'This Node cannot start an isolated work terminal. No command was '
          'started.',
    ),
    (
      'work_environment_failed',
      'The terminal did not start '
          '(work_environment_failed).',
    ),
  ]) {
    appTest('terminal: a refused start says why ($code)', (tester) async {
      await _open(
        tester,
        PanelSection.terminal,
        route: (r) => r.method == 'POST' && r.path == '$_base/terminals'
            ? reply(202, {
                'workRequest': {'state': 'not_started', 'errorCode': code},
                'terminal': null,
              })
            : null,
      );
      await tester.tap(find.text('New terminal'));
      await tester.pumpAndSettle();
      expect(find.text(message), findsOneWidget);
      expect(find.byType(TerminalPage), findsNothing);
    });
  }

  appTest(
    'terminal: an outcome_unknown start says so, checks status and never posts again',
    (tester) async {
      final s = await _open(
        tester,
        PanelSection.terminal,
        route: (r) {
          if (r.method == 'POST' && r.path == '$_base/terminals') {
            return reply(202, {
              'workRequest': {'state': 'outcome_unknown'},
              'terminal': null,
            });
          }
          if (r.method == 'GET' &&
              r.path == '$_base/terminals' &&
              r.query.containsKey('workRequestId')) {
            return reply(200, {
              'workRequest': {'state': 'outcome_unknown'},
              'terminal': null,
            });
          }
          return null;
        },
      );
      await tester.tap(find.text('New terminal'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('terminal-error')), findsOneWidget);
      expect(
        find.text(
          'Not sure the terminal started. Check its status; no new terminal '
          'was requested.',
        ),
        findsOneWidget,
      );
      expect(find.text('Check status'), findsOneWidget);
      expect(find.text('Try again'), findsNothing);
      expect(find.byType(SnackBar), findsNothing);
      expect(find.byType(TerminalPage), findsNothing);
      final posts = s.gateway!.sent('POST', '$_base/terminals').length;
      expect(posts, 1);
      final reads = s.gateway!.sent('GET', '$_base/terminals').length;
      await tester.tap(find.byKey(const ValueKey('terminal-error-action')));
      await tester.pumpAndSettle();
      expect(
        s.gateway!.sent('GET', '$_base/terminals').length,
        greaterThan(reads),
      );
      expect(s.gateway!.sent('POST', '$_base/terminals').length, posts);
      expect(find.byType(TerminalPage), findsNothing);
    },
  );

  appTest(
    'terminal: a lost create response checks status and never posts again',
    (tester) async {
      final s = await _open(
        tester,
        PanelSection.terminal,
        route: (r) {
          if (r.method == 'POST' && r.path == '$_base/terminals') {
            throw const TransportException('response lost');
          }
          if (r.method == 'GET' &&
              r.path == '$_base/terminals' &&
              r.query.containsKey('workRequestId')) {
            return reply(200, {
              'workRequest': {'state': 'outcome_unknown'},
              'terminal': null,
            });
          }
          return null;
        },
      );
      await tester.tap(find.text('New terminal'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('terminal-error')), findsOneWidget);
      expect(
        find.text(
          'Not sure the terminal started. Check its status; no new terminal '
          'was requested.',
        ),
        findsOneWidget,
      );
      expect(find.byType(SnackBar), findsNothing);
      final posts = s.gateway!.sent('POST', '$_base/terminals').length;
      expect(posts, 1);
      await tester.tap(find.byKey(const ValueKey('terminal-error-action')));
      await tester.pumpAndSettle();
      expect(s.gateway!.sent('POST', '$_base/terminals').length, posts);
      expect(find.text('Check status'), findsOneWidget);
    },
  );

  appTest('terminal: a start the host never received can be tried again', (
    tester,
  ) async {
    var posts = 0;
    final s = await _open(
      tester,
      PanelSection.terminal,
      route: (r) {
        if (r.method == 'POST' && r.path == '$_base/terminals') {
          if (posts++ == 0) throw const TransportException('request lost');
          return reply(200, {
            'terminal': {'id': 'new1', 'title': 'zsh'},
          });
        }
        if (r.method == 'GET' &&
            r.path == '$_base/terminals' &&
            r.query.containsKey('workRequestId')) {
          return apiError(
            404,
            'terminal_request_not_found',
            'No terminal request with this ID was admitted for this session',
          );
        }
        return null;
      },
    );
    await tester.tap(find.text('New terminal'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('terminal-error-action')));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'The host never received the request, so no terminal was started.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(s.gateway!.sent('POST', '$_base/terminals'), hasLength(2));
    expect(find.byType(TerminalPage), findsOneWidget);
  });

  appTest(
    'terminal: a delayed or failed status check keeps the unknown start and never posts again',
    (tester) async {
      Completer<ApiResponse?>? heldRead;
      final s = await _open(
        tester,
        PanelSection.terminal,
        route: (r) {
          if (r.method == 'POST' && r.path == '$_base/terminals') {
            return reply(202, {
              'workRequest': {'state': 'outcome_unknown'},
              'terminal': null,
            });
          }
          if (r.method == 'GET' &&
              r.path == '$_base/terminals' &&
              r.query.containsKey('workRequestId')) {
            final held = heldRead;
            return held != null
                ? held.future
                : reply(200, {
                    'workRequest': {'state': 'outcome_unknown'},
                    'terminal': null,
                  });
          }
          return null;
        },
      );
      await tester.tap(find.text('New terminal'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('terminal-error')), findsOneWidget);
      final posts = s.gateway!.sent('POST', '$_base/terminals').length;
      expect(posts, 1);
      Finder createButton() => find.descendant(
        of: find.byType(TerminalsPanel),
        matching: find.byType(FilledButton),
      );
      expect(tester.widget<FilledButton>(createButton()).onPressed, isNull);

      final pending = Completer<ApiResponse?>();
      heldRead = pending;
      final reads = s.gateway!.sent('GET', '$_base/terminals').length;
      await tester.tap(find.byKey(const ValueKey('terminal-error-action')));
      await tester.pump();
      expect(s.gateway!.sent('GET', '$_base/terminals').length, reads + 1);
      expect(find.byKey(const ValueKey('terminal-error')), findsOneWidget);
      expect(
        tester
            .widget<TextButton>(
              find.byKey(const ValueKey('terminal-error-action')),
            )
            .onPressed,
        isNull,
      );
      expect(tester.widget<FilledButton>(createButton()).onPressed, isNull);

      pending.completeError(const TransportException('still lost'));
      heldRead = null;
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('terminal-error')), findsOneWidget);
      expect(
        find.text(
          'Not sure the terminal started. Check its status; no new terminal '
          'was requested.',
        ),
        findsOneWidget,
      );
      expect(
        tester
            .widget<TextButton>(
              find.byKey(const ValueKey('terminal-error-action')),
            )
            .onPressed,
        isNotNull,
      );
      expect(tester.widget<FilledButton>(createButton()).onPressed, isNull);
      expect(s.gateway!.sent('POST', '$_base/terminals').length, posts);

      await tester.tap(find.byKey(const ValueKey('terminal-error-action')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('terminal-error')), findsOneWidget);
      expect(s.gateway!.sent('POST', '$_base/terminals').length, posts);
    },
  );

  appTest('terminal: a pending start ignores another tap and disposal', (
    tester,
  ) async {
    final pending = Completer<ApiResponse?>();
    final s = await _open(
      tester,
      PanelSection.terminal,
      route: (r) {
        if (r.method == 'POST' && r.path == '$_base/terminals') {
          return pending.future;
        }
        return null;
      },
    );
    final create = find.descendant(
      of: find.byType(TerminalsPanel),
      matching: find.byType(FilledButton),
    );
    await tester.tap(find.text('New terminal'));
    await tester.pump();
    expect(s.gateway!.sent('POST', '$_base/terminals'), hasLength(1));
    await tester.tap(create, warnIfMissed: false);
    await tester.pump();
    expect(s.gateway!.sent('POST', '$_base/terminals'), hasLength(1));
    await disposeApp(tester);
    pending.completeError(const TransportException('response lost'));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(s.gateway!.sent('POST', '$_base/terminals'), hasLength(1));
  });

  appTest('git: a staged file asks for the staged diff', (tester) async {
    final s = await _open(
      tester,
      PanelSection.git,
      route: (r) => r.path == '$_base/git/diff'
          ? reply(200, {'diff': '+added\n-removed', 'truncated': false})
          : null,
    );
    await tester.tap(find.text('a.dart'));
    await tester.pumpAndSettle();
    expect(find.text('+added'), findsOneWidget);
    expect(s.gateway!.sent('GET', '$_base/git/diff').single.query, {
      'path': 'a.dart',
      'staged': '1',
    });
  });

  appTest('terminal: a new one waits while prepared, then streams', (
    tester,
  ) async {
    var reads = 0;
    final s = await _open(
      tester,
      PanelSection.terminal,
      route: (r) {
        final terminal = (_full['terminals']! as Map)['terminals'][0];
        if (r.method == 'POST' && r.path == '$_base/terminals') {
          return reply(202, {
            'workRequest': {'state': 'preparing'},
            'terminal': null,
          });
        }
        if (r.method == 'GET' &&
            r.path == '$_base/terminals' &&
            r.query.containsKey('workRequestId')) {
          reads++;
          return reply(200, {
            'workRequest': {'state': reads < 2 ? 'preparing' : 'running'},
            'terminal': reads < 2 ? null : terminal,
          });
        }
        return null;
      },
    );
    await tester.tap(find.text('New terminal'));
    await tester.pumpAndSettle();
    final create =
        s.gateway!.sent('POST', '$_base/terminals').single.json! as Map;
    expect(create['executionPath'], 'isolated_work');
    expect(create['clientId'], isNotEmpty);
    expect(find.byType(TerminalPage), findsOneWidget);
    final stream = s.gateway!.socket('$_base/terminals/ab12cd34/stream')!;
    stream.push({'type': 'ready', 'terminal': {}, 'replay': r'$ '});
    await tester.pump();
    await tester.tap(find.text('Esc'));
    await tester.pump();
    final input = stream.sent.whereType<Map>().firstWhere(
      (m) => m['type'] == 'input',
    );
    expect(input['data'], '\x1b');
    expect(input['clientId'], isNotEmpty);
    expect(input['generation'], 1);
    stream.push({'type': 'exit', 'exitCode': 0});
    await tester.pumpAndSettle();
    expect(find.text('Exited (0)'), findsOneWidget);
  });

  appTest('browser: frames show; Take control sends takeover with the lease', (
    tester,
  ) async {
    final s = await _open(tester, PanelSection.browser);
    final stream = s.gateway!.socket('$_base/browser/stream')!;
    stream.push({
      'type': 'state',
      'state': {
        'active': true,
        'url': 'https://example.test/',
        'mode': 'agent',
      },
    });
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('browser-control')));
    await tester.pump();
    final takeover = stream.sent.whereType<Map>().single;
    expect(takeover['type'], 'takeover');
    expect(takeover['generation'], 1);
  });

  appTest('browser: the typing field neither changes nor learns the text', (
    tester,
  ) async {
    final s = await _open(tester, PanelSection.browser);
    final stream = s.gateway!.socket('$_base/browser/stream')!;
    stream.push({
      'type': 'state',
      'state': {'active': true, 'url': 'https://example.test/', 'mode': 'user'},
    });
    await tester.pumpAndSettle();
    final field = tester.widget<TextField>(
      find.byKey(const Key('browser-text')),
    );
    expect(field.autocorrect, isFalse);
    expect(field.enableSuggestions, isFalse);
    expect(field.enableIMEPersonalizedLearning, isFalse);
    expect(field.smartDashesType, SmartDashesType.disabled);
    expect(field.smartQuotesType, SmartQuotesType.disabled);
  });

  appTest('browser: a saved recording loads from the recording route', (
    tester,
  ) async {
    final s = await _open(
      tester,
      PanelSection.browser,
      route: (r) => r.path == '$_base/browser/recording'
          ? (r.query['path'] == '.pirc/recordings/a.webm'
                ? ApiResponse(200, List.filled(3 * 1024 * 1024, 7))
                : apiError(404, 'not_found'))
          : null,
    );
    final stream = s.gateway!.socket('$_base/browser/stream')!;
    stream
      ..push({
        'type': 'state',
        'state': {'active': true, 'url': 'https://example.test/'},
      })
      ..push({
        'type': 'log',
        'entries': [
          {'action': 'Saved recording .pirc/recordings/a.webm'},
          {'action': 'Saved recording ../secret.webm'},
          {'action': 'Clicked'},
        ],
      })
      ..push({
        'type': 'log_entry',
        'entry': {'action': 'Saved recording .pirc/recordings/b.webm'},
      });
    await tester.pumpAndSettle();
    expect(find.text('Recordings'), findsOneWidget);
    expect(find.text('a.webm'), findsOneWidget);
    expect(find.text('b.webm'), findsOneWidget);
    expect(find.text('secret.webm'), findsNothing);
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('recording:.pirc/recordings/a.webm')),
        matching: find.text('Load'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('3.0 MB'), findsOneWidget);
    expect(find.byTooltip('Open in another app'), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('recording:.pirc/recordings/b.webm')),
        matching: find.text('Load'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('The recording could not be loaded.'), findsOneWidget);
  });

  appTest('browser: on Android a recording opens in another app through the '
      'files channel', (tester) async {
    final files = FakeFilesPlatform();
    final s = await _open(
      tester,
      PanelSection.browser,
      files: files,
      route: (r) => r.path == '$_base/browser/recording'
          ? ApiResponse(200, List.filled(1024, 7))
          : null,
    );
    s.gateway!.socket('$_base/browser/stream')!
      ..push({
        'type': 'state',
        'state': {'active': true, 'url': 'https://example.test/'},
      })
      ..push({
        'type': 'log',
        'entries': [
          {'action': 'Saved recording .pirc/recordings/a.webm'},
        ],
      });
    await tester.pumpAndSettle();
    await tester.tap(find.text('Load'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Open in another app'));
    await tester.pumpAndSettle();
    final (name, mimeType, bytes) = files.sharedFiles.single;
    expect((name, mimeType, bytes.length), ('a.webm', 'video/webm', 1024));
  });

  appTest('browser: a failed share stays beside the recording and can retry', (
    tester,
  ) async {
    final files = _RetryShareFiles();
    final s = await _open(
      tester,
      PanelSection.browser,
      files: files,
      route: (r) => r.path == '$_base/browser/recording'
          ? ApiResponse(200, List.filled(1024, 7))
          : null,
    );
    s.gateway!.socket('$_base/browser/stream')!
      ..push({
        'type': 'state',
        'state': {'active': true, 'url': 'https://example.test/'},
      })
      ..push({
        'type': 'log',
        'entries': [
          {'action': 'Saved recording .pirc/recordings/a.webm'},
        ],
      });
    await tester.pumpAndSettle();
    await tester.tap(find.text('Load'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Open in another app'));
    await tester.pumpAndSettle();
    const path = '.pirc/recordings/a.webm';
    expect(
      find.byKey(const ValueKey('recording-share-error:$path')),
      findsOneWidget,
    );
    expect(find.text('This could not be shared.'), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);
    expect(files.sharedFiles, isEmpty);
    files.fail = false;
    await tester.tap(find.byKey(const ValueKey('recording-share-retry:$path')));
    await tester.pumpAndSettle();
    expect(files.sharedFiles, hasLength(1));
    expect(
      find.byKey(const ValueKey('recording-share-error:$path')),
      findsNothing,
    );
  });

  group('browser: recordings play in the app on Android', () {
    final recording = List.filled(3 * 1024 * 1024, 7);

    /// Taps [finder] after scrolling it into the recordings area.
    Future<void> tap(WidgetTester tester, Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.pump();
      await tester.tap(finder);
    }

    /// Opens the browser panel with one loaded recording, `a.webm`.
    Future<void> load(
      WidgetTester tester,
      FakeMediaPlayers media, {
      double height = 900,
    }) async {
      final s = await _open(
        tester,
        PanelSection.browser,
        media: media,
        height: height,
        route: (r) => r.path == '$_base/browser/recording'
            ? ApiResponse(200, recording)
            : null,
      );
      s.gateway!.socket('$_base/browser/stream')!
        ..push({
          'type': 'state',
          'state': {'active': true, 'url': 'https://example.test/'},
        })
        ..push({
          'type': 'log',
          'entries': [
            {'action': 'Saved recording .pirc/recordings/a.webm'},
          ],
        });
      await tester.pumpAndSettle();
      await tester.tap(find.text('Load'));
      await tester.pumpAndSettle();
      // Android keeps the share sheet next to the in-app player.
      expect(find.byTooltip('Open in another app'), findsOneWidget);
      await tester.tap(find.byTooltip('Play in the app'));
      await tester.pumpAndSettle();
    }

    appTest('play, seek, speed and save', (tester) async {
      final media = FakeMediaPlayers();
      await load(tester, media);

      final id = media.players.keys.single;
      expect(media.opened[id], recording);
      expect(tester.widget<Texture>(find.byType(Texture)).textureId, id);
      expect(find.text('0:00 / 0:10'), findsOneWidget);

      await tap(tester, find.byTooltip('Play'));
      await tester.pump();
      expect(find.byTooltip('Pause'), findsOneWidget);

      await tester.ensureVisible(find.byKey(const Key('recording-seek')));
      await tester.pump();
      await tester.drag(
        find.byKey(const Key('recording-seek')),
        const Offset(400, 0),
      );
      await tester.pump();
      expect(media.actions.last, startsWith('seek '));
      expect(media.players[id]!.position, greaterThan(Duration.zero));

      await tap(tester, find.byKey(const Key('recording-speed')));
      await tester.pumpAndSettle();
      expect(find.text('0.25×'), findsOneWidget);
      await tester.tap(find.text('1.5×').last);
      await tester.pumpAndSettle();
      expect(media.actions.last, 'rate 1.5');
      expect(find.text('1.5×'), findsOneWidget);

      await tap(tester, find.byTooltip('Save to Downloads'));
      await tester.pump();
      expect(find.text('Saved to Downloads as a.webm.'), findsOneWidget);
      expect(media.saved['a.webm'], recording);

      await tap(tester, find.byTooltip('Close the player'));
      await tester.pump();
      expect(find.byType(Texture), findsNothing);
      expect(media.players, isEmpty);
    });

    appTest('speed menu cancels without moving progress, returns focus and '
        'selects once', (tester) async {
      final media = FakeMediaPlayers();
      await load(tester, media);
      final id = media.players.keys.single;
      final seek = find.byKey(const Key('recording-seek'));
      final seekContext = tester.element(seek);
      final sliderTheme = SliderTheme.of(seekContext);
      final expectedSlider = PircTheme.of(
        Theme.of(seekContext).brightness,
      ).sliderTheme;
      expect(sliderTheme.trackHeight, expectedSlider.trackHeight);
      expect(sliderTheme.activeTrackColor, expectedSlider.activeTrackColor);
      expect(sliderTheme.inactiveTrackColor, expectedSlider.inactiveTrackColor);
      expect(sliderTheme.thumbColor, expectedSlider.thumbColor);
      await tester.ensureVisible(seek);
      await tester.pump();
      await tester.drag(seek, const Offset(400, 0));
      await tester.pumpAndSettle();
      final position = media.players[id]!.position;
      final actionsBefore = media.actions.length;
      final progress = tester
          .widget<Text>(find.textContaining(' / ').first)
          .data!;
      final semantics = tester.ensureSemantics();
      expect(find.bySemanticsLabel('Playback speed'), findsOneWidget);
      await tap(tester, find.byKey(const Key('recording-speed')));
      await tester.pumpAndSettle();
      expect(find.byKey(_menuKey), findsOneWidget);
      expect(find.widgetWithText(PircOptionRow, '1×'), findsOneWidget);
      expect(
        tester.getSemantics(find.widgetWithText(PircOptionRow, '1×')),
        isSemantics(
          label: '1×',
          isButton: true,
          isEnabled: true,
          isSelected: true,
          isInMutuallyExclusiveGroup: true,
          hasTapAction: true,
        ),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byKey(_menuKey), findsNothing);
      expect(media.actions.length, actionsBefore);
      expect(media.players[id]!.position, position);
      expect(find.text(progress), findsOneWidget);
      expect(
        FocusManager.instance.primaryFocus?.context
            ?.findAncestorWidgetOfExactType<PircActionMenu<double>>(),
        isNotNull,
      );

      await tap(tester, find.byKey(const Key('recording-speed')));
      await tester.pumpAndSettle();
      expect(find.byKey(_menuKey), findsOneWidget);
      await tester.tap(find.widgetWithText(PircOptionRow, '0.5×'));
      await tester.pumpAndSettle();
      expect(find.byKey(_menuKey), findsNothing);
      expect(
        media.actions.skip(actionsBefore).where((a) => a.startsWith('rate ')),
        ['rate 0.5'],
      );
      expect(media.players[id]!.position, position);
      expect(find.text(progress), findsOneWidget);
      expect(find.text('0.5×'), findsOneWidget);
      expect(
        FocusManager.instance.primaryFocus?.context
            ?.findAncestorWidgetOfExactType<PircActionMenu<double>>(),
        isNotNull,
      );
      semantics.dispose();
    });

    appTest('the seek bar reads out the position', (tester) async {
      final media = FakeMediaPlayers();
      await load(tester, media);
      final semantics = tester.ensureSemantics();
      await tester.ensureVisible(find.byKey(const Key('recording-seek')));
      await tester.pump();
      final values = <String>[];
      void walk(SemanticsNode node) {
        values.add(node.value);
        node.visitChildren((child) {
          walk(child);
          return true;
        });
      }

      walk(tester.getSemantics(find.byKey(const Key('recording-seek'))));
      expect(values, contains('0:00 of 0:10'));
      semantics.dispose();
    });

    appTest('a player that goes away stops being read', (tester) async {
      final media = FakeMediaPlayers();
      await load(tester, media);
      await tap(tester, find.byTooltip('Play'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(media.statusReads, greaterThan(0));
      // A decoder error, a seek timeout or unpairing closed it on Android.
      await media.closeAll();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      expect(find.text('The recording could not be played.'), findsOneWidget);
      final reads = media.statusReads;
      await tester.pump(const Duration(seconds: 2));
      expect(media.statusReads, reads);
    });

    appTest('a short screen scrolls the recordings', (tester) async {
      final media = FakeMediaPlayers();
      await load(tester, media, height: 480);
      expect(tester.takeException(), isNull);
      expect(find.byType(Texture), findsOneWidget);
      final area = find.ancestor(
        of: find.byType(Texture),
        matching: find.byType(SingleChildScrollView),
      );
      final panel = find.ancestor(
        of: area.first,
        matching: find.byType(BrowserPanel),
      );
      expect(
        tester.getSize(area.first).height,
        lessThanOrEqualTo(tester.getSize(panel).height / 3 + 0.5),
      );
    });

    appTest('a WebM file without a length has no seek bar', (tester) async {
      final media = FakeMediaPlayers(duration: Duration.zero);
      await load(tester, media);
      expect(find.byType(Texture), findsOneWidget);
      expect(find.byKey(const Key('recording-seek')), findsNothing);
      expect(find.text('0:00'), findsOneWidget);
      await tap(tester, find.byTooltip('Play'));
      await tester.pump();
      expect(find.byTooltip('Pause'), findsOneWidget);
    });

    appTest('a file Android cannot play says so', (tester) async {
      final media = FakeMediaPlayers()..failNextOpen = true;
      await load(tester, media);
      expect(find.byType(Texture), findsNothing);
      expect(find.text('The recording could not be played.'), findsOneWidget);
    });

    appTest('play in the background is refused quietly', (tester) async {
      final media = FakeMediaPlayers()..background = true;
      await load(tester, media);
      await tap(tester, find.byTooltip('Play'));
      await tester.pump();
      expect(find.byTooltip('Play'), findsOneWidget);
      expect(find.text('The recording could not be played.'), findsNothing);
    });

    appTest('unpairing closes the players', (tester) async {
      final media = FakeMediaPlayers();
      await load(tester, media);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(BrowserPanel)),
      );
      await container.read(connectionProvider.notifier).unpair();
      await tester.pumpAndSettle();
      expect(media.closedAll, 1);
      expect(media.players, isEmpty);
    });
  });

  appTest('context expand uses the pirc expansion tile theme', (tester) async {
    await _open(tester, PanelSection.context);
    final tile = find.byType(PircExpansionTile);
    expect(tile, findsOneWidget);
    expect(find.byType(ExpansionTile), findsNothing);
    final context = tester.element(tile);
    final actual = ExpansionTileTheme.of(context);
    final expected = PircTheme.of(
      Theme.of(context).brightness,
    ).expansionTileTheme;
    expect(actual.iconColor, expected.iconColor);
    expect(actual.collapsedIconColor, expected.collapsedIconColor);
    expect(actual.tilePadding, expected.tilePadding);
    expect(actual.childrenPadding, expected.childrenPadding);
    expect(actual.backgroundColor, expected.backgroundColor);
    expect(actual.collapsedBackgroundColor, expected.collapsedBackgroundColor);
    await tester.tap(find.text('System prompt'));
    await tester.pumpAndSettle();
    expect(find.text('You are pi.'), findsOneWidget);
  });

  appTest('checkpoint checkboxes use the pirc theme and toggle once', (
    tester,
  ) async {
    await _open(tester, PanelSection.checkpoints);
    await tester.tap(find.textContaining('1 files'));
    await tester.pumpAndSettle();
    final row = find.byType(CheckboxListTile);
    expect(row, findsOneWidget);
    final context = tester.element(row);
    final actual = CheckboxTheme.of(context);
    final expected = PircTheme.of(Theme.of(context).brightness).checkboxTheme;
    expect(
      actual.fillColor!.resolve({WidgetState.selected}),
      expected.fillColor!.resolve({WidgetState.selected}),
    );
    expect(actual.fillColor!.resolve({}), expected.fillColor!.resolve({}));
    expect(
      actual.checkColor!.resolve({WidgetState.selected}),
      expected.checkColor!.resolve({WidgetState.selected}),
    );
    expect(actual.side, expected.side);
    expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isTrue);
    await tester.tap(find.byType(Checkbox));
    await tester.pump();
    expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isFalse);
  });

  appTest('tasks: statuses are words, not codes', (tester) async {
    await _open(
      tester,
      PanelSection.tasks,
      replies: {
        ..._full,
        'panel/state': {
          'backgroundTasks': [
            {'id': 't1', 'command': 'npm run dev', 'status': 'running'},
            {'id': 't2', 'command': 'npm test', 'status': 'timed_out'},
            {'id': 't3', 'command': 'make', 'status': 'some_new_state'},
          ],
          'team': {
            'agents': [
              {'id': 'a1', 'name': 'Reviewer', 'status': 'in_progress'},
            ],
          },
        },
      },
    );
    expect(find.text('Running'), findsWidgets);
    expect(find.text('Timed out'), findsOneWidget);
    expect(find.text('some_new_state'), findsOneWidget);
    expect(find.text('In progress'), findsOneWidget);
    expect(find.text('timed_out'), findsNothing);
  });

  appTest('checkpoints: preview, recover with the lease, continue', (
    tester,
  ) async {
    final s = await _open(
      tester,
      PanelSection.checkpoints,
      route: (r) => switch (r.path) {
        '$_base/checkpoints/cap1/preview' => reply(200, {
          'version': 1,
          'revision': 'rev1',
          'copiedBytes': 10,
          'exclusions': <String, Object?>{},
          'coverage': 'full',
        }),
        '$_base/checkpoints/cap1/recoveries' => reply(200, {
          'id': 'job1',
          'state': 'ready',
          'revision': 2,
          'manifest': {'paths': <Object?>[]},
        }),
        '$_base/checkpoints/cap1/recoveries/job1/continue' => reply(200, {
          'session': {'id': 's-recovered', 'workspaceId': 'n:w', 'name': 'r'},
          'workspaceId': 'n:w',
        }),
        _ => null,
      },
    );
    await tester.tap(find.textContaining('1 files'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Preview').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Recover'));
    await tester.pumpAndSettle();
    final recover =
        s.gateway!
                .sent('POST', '$_base/checkpoints/cap1/recoveries')
                .single
                .json!
            as Map;
    expect(recover['previewRevision'], 'rev1');
    expect(recover['operations'], ['op1']);
    expect(recover['reviewObservational'], isTrue);
    expect(recover['generation'], 1);
    // States are words, not codes.
    expect(find.text('Recovery: Ready'), findsOneWidget);
    expect(find.text('edit · Recorded'), findsOneWidget);
    await tester.tap(find.text('Continue in a new conversation'));
    await tester.pumpAndSettle();
    final cont =
        s.gateway!
                .sent(
                  'POST',
                  '$_base/checkpoints/cap1/recoveries/job1/continue',
                )
                .single
                .json!
            as Map;
    expect(cont['revision'], 2);
  });

  test('every panel route is under the session', () {
    expect(appHintKinds, contains('sessions'));
  });
}

/// Fails to share a recording once, then succeeds.
class _RetryShareFiles extends FakeFilesPlatform {
  bool fail = true;

  @override
  Future<void> shareFile(
    Uint8List bytes, {
    required String name,
    required String mimeType,
  }) async {
    if (fail) throw const FilesFailure(FilesError.files);
    return super.shareFile(bytes, name: name, mimeType: mimeType);
  }
}
