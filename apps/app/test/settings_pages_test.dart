import 'dart:async';
import 'dart:ui' show SemanticsRole;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/settings/management_access.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/harness.dart';

/// Already holds a grant for [capabilities].
class _Granted extends ManagementAccess {
  _Granted(this.capabilities);
  final List<String> capabilities;

  @override
  AccessState build() =>
      AccessState(phase: AccessPhase.granted, capabilities: capabilities);
}

Future<FakeGateway> _page(
  WidgetTester tester,
  String path,
  void Function(FakeGateway g) routes, {
  List<String> granted = const [],
  bool settle = true,
  bool web = false,
  bool reduceMotion = false,
}) async {
  final gateway = FakeGateway();
  routes(gateway);
  await pumpApp(
    tester,
    gateway: gateway,
    location: '/settings/$path',
    settle: settle,
    web: web,
    reduceMotion: reduceMotion,
    overrides: [
      if (granted.isNotEmpty)
        managementAccessProvider.overrideWith(() => _Granted(granted)),
    ],
  );
  if (!settle) {
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }
  return gateway;
}

final _snapshot = {
  'providers': [
    {
      'id': 'openrouter',
      'name': 'OpenRouter',
      'source': 'ui',
      'readOnly': false,
      'api': 'openai-chat',
      'baseUrl': 'https://openrouter.ai/api/v1',
      'hasApiKey': true,
      'models': [
        {'id': 'm1', 'name': 'Model one'},
        {'id': 'm2', 'name': 'Model two'},
      ],
    },
  ],
  'oauthProviders': [
    {
      'id': 'openai-codex',
      'name': 'ChatGPT',
      'providerId': 'oauth:openai-codex',
      'connected': true,
      'requiresPolicyConsent': false,
    },
  ],
  'defaultModel': {'provider': 'openrouter', 'id': 'm1'},
};

void main() {
  group('while loading, each page shows progress and nothing else', () {
    for (final (page, path, granted) in [
      ('providers', '/api/providers', ['providers']),
      ('notifications', '/api/push', <String>[]),
      ('calendar', '/api/calendar/permissions', <String>[]),
      ('modes', '/api/modes', <String>[]),
    ]) {
      appTest(page, (tester) async {
        final never = Completer<ApiResponse?>();
        await _page(
          tester,
          page,
          (g) {
            g.routes.add((r) => r.path == path ? never.future : null);
          },
          granted: granted,
          settle: false,
        );
        final handle = tester.ensureSemantics();
        final data = tester
            .getSemantics(find.byType(PircProgress))
            .getSemanticsData();
        expect(data.role, SemanticsRole.loadingSpinner);
        expect(data.label, isEmpty);
        handle.dispose();
        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(
          tester.widget<PircProgress>(find.byType(PircProgress)).size,
          PircProgressSize.block,
        );
        expect(find.text('The list could not be loaded.'), findsNothing);
        never.complete(apiError(500, 'internal'));
        await tester.pumpAndSettle();
        expect(find.text('The list could not be loaded.'), findsOneWidget);
      });
    }

    appTest('loading progress stays static with reduced motion', (
      tester,
    ) async {
      final never = Completer<ApiResponse?>();
      await _page(
        tester,
        'providers',
        (g) {
          g.routes.add((r) => r.path == '/api/providers' ? never.future : null);
        },
        granted: ['providers'],
        settle: false,
        reduceMotion: true,
      );
      final progress = find.byType(PircProgress);
      expect(progress, findsOneWidget);
      PircProgressPainter painter() =>
          tester
                  .widget<CustomPaint>(
                    find.descendant(
                      of: progress,
                      matching: find.byType(CustomPaint),
                    ),
                  )
                  .painter!
              as PircProgressPainter;
      expect(painter().turn, 0);
      expect(painter().fullCircle, isTrue);
      await tester.pump(PircMotion.ringLap);
      expect(painter().turn, 0);
      expect(painter().fullCircle, isTrue);
      never.complete(apiError(500, 'internal'));
      await tester.pumpAndSettle();
    });
  });

  group('providers', () {
    appTest('without the grant, it asks for access', (tester) async {
      await _page(tester, 'providers', (_) {});
      expect(
        find.text('Change model providers and their credentials'),
        findsOneWidget,
      );
      expect(find.text('Approval needed'), findsNothing);
    });

    appTest('lists providers and accounts; sets the default model', (
      tester,
    ) async {
      final g = await _page(tester, 'providers', (g) {
        g.json['GET /api/providers'] = (_) => _snapshot;
        g.json['PUT /api/providers/default-model'] = (_) => _snapshot;
      }, granted: ['providers']);
      expect(find.text('OpenRouter'), findsOneWidget);
      expect(find.text('OpenAI (ChatGPT subscription)'), findsOneWidget);
      expect(find.text('Signed in'), findsOneWidget);
      await tester.tap(find.byKey(const Key('default-model')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Model two').last);
      await tester.pumpAndSettle();
      expect(g.sent('PUT', '/api/providers/default-model').single.json, {
        'provider': 'openrouter',
        'id': 'm2',
      });
    });

    appTest('signing out of an account removes oauth:<id>', (tester) async {
      final g = await _page(tester, 'providers', (g) {
        g.json['GET /api/providers'] = (_) => _snapshot;
        g.json['DELETE /api/providers/oauth%3Aopenai-codex'] = (_) => _snapshot;
      }, granted: ['providers']);
      await tester.tap(find.text('Sign out'));
      await tester.pumpAndSettle();
      expect(
        g.sent('DELETE', '/api/providers/oauth%3Aopenai-codex'),
        hasLength(1),
      );
    });

    appTest('on the Web the browser needs no grant', (tester) async {
      await _page(tester, 'providers', (g) {
        g.json['GET /api/providers'] = (_) => _snapshot;
      }, web: true);
      expect(
        find.text('Change model providers and their credentials'),
        findsNothing,
      );
      expect(find.text('OpenRouter'), findsOneWidget);
    });

    appTest('failed, then retried from the grouped error row', (tester) async {
      var fail = true;
      final g = await _page(tester, 'providers', (g) {
        g.json['GET /api/providers'] = (_) =>
            fail ? apiError(500, 'internal') : _snapshot;
      }, granted: ['providers']);
      expect(find.text('The list could not be loaded.'), findsOneWidget);
      expect(find.text('Try again'), findsOneWidget);
      fail = false;
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(find.text('The list could not be loaded.'), findsNothing);
      expect(find.text('OpenRouter'), findsOneWidget);
      expect(g.sent('GET', '/api/providers'), hasLength(2));
    });
  });

  group('devices', () {
    appTest('failed, then retried from the grouped error row', (tester) async {
      var fail = true;
      final g = await _page(tester, 'devices', (g) {
        g.json['GET /api/devices'] = (_) => fail
            ? apiError(500, 'internal')
            : {'devices': <Object?>[], 'pendingRevocations': <Object?>[]};
      }, granted: ['devices:read', 'devices:revoke']);
      expect(find.text('The list could not be loaded.'), findsOneWidget);
      expect(find.text('Try again'), findsOneWidget);
      fail = false;
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(find.text('The list could not be loaded.'), findsNothing);
      expect(g.sent('GET', '/api/devices'), hasLength(2));
    });
  });

  group('the chat node', () {
    for (final web in [true, false]) {
      appTest('is shown, and released ${web ? 'in a browser' : 'only there'}', (
        tester,
      ) async {
        String? bound = 'home-server';
        final g = await _page(tester, 'devices', web: web, (g) {
          g.json['GET /api/assistant/node'] = (_) => {
            'nodeId': bound,
            'online': false,
          };
          g.json['POST /api/assistant/node/release'] = (_) {
            bound = null;
            return {'nodeId': null, 'online': false};
          };
        });
        expect(find.text('home-server'), findsOneWidget);
        final release = find.byKey(const ValueKey('chat-node-release'));
        if (!web) {
          expect(release, findsNothing);
          expect(
            find.textContaining('Release it from pirc in a browser.'),
            findsOneWidget,
          );
          return;
        }
        await tester.tap(release);
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('confirm-chat-node-release')),
        );
        await tester.pumpAndSettle();
        expect(g.sent('POST', '/api/assistant/node/release').single.json, {
          'nodeId': 'home-server',
        });
        expect(find.byKey(const ValueKey('chat-node')), findsNothing);
      });
    }
  });

  group('memory', () {
    final view = {
      'user': [
        {'id': 'e1', 'kind': 'user', 'content': 'Prefers short answers'},
      ],
      'notes': <Object?>[],
      'removed': [
        {'id': 'e2', 'kind': 'user', 'content': 'Old fact'},
      ],
      'proposals': [
        {'id': 'p1', 'action': 'add', 'content': 'Lives in Taipei'},
      ],
    };

    appTest('loading', (tester) async {
      final never = Completer<ApiResponse?>();
      await _page(tester, 'memory', (g) {
        g.routes.add((r) => r.path == '/api/memory' ? never.future : null);
      }, settle: false);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(
        tester.widget<PircProgress>(find.byType(PircProgress)).size,
        PircProgressSize.block,
      );
      never.complete(reply(200, view));
      await tester.pumpAndSettle();
    });

    appTest('approve a proposal, forget and restore entries', (tester) async {
      final g = await _page(tester, 'memory', (g) {
        g.json['GET /api/memory'] = (_) => view;
        for (final path in [
          '/api/memory/proposals/p1/approve',
          '/api/memory/entries/e1/forget',
          '/api/memory/entries/e2/restore',
        ]) {
          g.json['POST $path'] = (_) => view;
        }
      });
      await tester.tap(find.text('Approve'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Forget'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Restore'));
      await tester.pumpAndSettle();
      expect(
        [for (final r in g.requests.where((r) => r.method == 'POST')) r.path],
        [
          '/api/memory/proposals/p1/approve',
          '/api/memory/entries/e1/forget',
          '/api/memory/entries/e2/restore',
        ],
      );
    });

    for (final action in ['replace', 'remove']) {
      appTest('a $action proposal shows the entry and sends its version', (
        tester,
      ) async {
        Map<String, Object?> shown(String old, int revision) => {
          ...view,
          'proposals': [
            {
              'id': 'p1',
              'action': action,
              'content': action == 'replace' ? 'Lives in Tainan' : null,
              'quote': 'I moved south',
              'sessionId': 's-1',
              'target': {'id': 'e1', 'content': old, 'revision': revision},
            },
          ],
          'sessions': {'s-1': 'Moving house'},
        };
        var now = shown('Lives in Taipei', 3);
        final g = await _page(tester, 'memory', (g) {
          g.json['GET /api/memory'] = (_) => now;
          g.json['POST /api/memory/proposals/p1/approve'] = (request) {
            if ((request.json! as Map)['targetRevision'] == 4) return now;
            // Changed elsewhere since it was shown.
            now = shown('Lives in Kaohsiung', 4);
            return apiError(409, 'conflict', 'USER entry e1 changed');
          };
        });
        expect(find.text('Lives in Taipei'), findsOneWidget);
        expect(
          find.text('Lives in Tainan'),
          action == 'replace' ? findsOneWidget : findsNothing,
        );
        expect(find.text('Your words in "Moving house"'), findsOneWidget);
        expect(find.text('I moved south'), findsOneWidget);
        await tester.tap(find.text('Approve'));
        await tester.pumpAndSettle();
        expect(
          find.text(
            'The entry changed or was removed since it was shown. Check it '
            'and decide again.',
          ),
          findsOneWidget,
        );
        expect(find.text('Lives in Kaohsiung'), findsOneWidget);
        await tester.tap(find.text('Approve'));
        await tester.pumpAndSettle();
        expect(
          [
            for (final r in g.requests.where((r) => r.method == 'POST'))
              (r.json! as Map)['targetRevision'],
          ],
          [3, 4],
        );
      });
    }

    appTest('failed, then retried', (tester) async {
      var fail = true;
      await _page(tester, 'memory', (g) {
        g.json['GET /api/memory'] = (_) =>
            fail ? apiError(500, 'internal') : view;
      });
      expect(find.text('The list could not be loaded.'), findsOneWidget);
      fail = false;
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(find.text('Prefers short answers'), findsOneWidget);
    });

    appTest('a failed memory change stays in place and only checks if unknown', (
      tester,
    ) async {
      var unknown = true;
      final g = await _page(tester, 'memory', (g) {
        g.json['GET /api/memory'] = (_) => view;
        g.json['POST /api/memory/proposals/p1/approve'] = (_) => unknown
            ? throw const TransportException('response lost')
            : apiError(500, 'internal', 'secret raw');
      });
      await tester.tap(find.text('Approve'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('memory-action-error')), findsOneWidget);
      expect(
        find.text(
          'Not sure the memory change reached the Gateway. The current entries '
          'were read again.',
        ),
        findsOneWidget,
      );
      expect(find.text('Check status'), findsOneWidget);
      expect(find.byType(SnackBar), findsNothing);
      final posts = g.sent('POST', '/api/memory/proposals/p1/approve').length;
      expect(posts, 1);
      final reads = g.sent('GET', '/api/memory').length;
      await tester.tap(find.byKey(const ValueKey('memory-action-check')));
      await tester.pumpAndSettle();
      expect(g.sent('GET', '/api/memory').length, greaterThan(reads));
      expect(g.sent('POST', '/api/memory/proposals/p1/approve').length, posts);
      expect(find.byKey(const ValueKey('memory-action-error')), findsNothing);
      unknown = false;
      await tester.tap(find.text('Approve'));
      await tester.pumpAndSettle();
      expect(
        find.text(
          'The memory change did not go through. The current entries are '
          'shown; check them and try again.',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('secret raw'), findsNothing);
      expect(g.sent('POST', '/api/memory/proposals/p1/approve'), hasLength(2));
    });

    appTest(
      'an unknown memory change keeps its notice while a delayed or failed check resolves',
      (tester) async {
        Completer<ApiResponse?>? heldRead;
        final g = await _page(tester, 'memory', (g) {
          g.routes.insert(0, (request) {
            if (request.method == 'GET' && request.path == '/api/memory') {
              final held = heldRead;
              return held != null ? held.future : reply(200, view);
            }
            return null;
          });
          g.json['POST /api/memory/proposals/p1/approve'] = (_) =>
              throw const TransportException('response lost');
        });
        await tester.tap(find.text('Approve'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('memory-action-error')),
          findsOneWidget,
        );
        final posts = g.sent('POST', '/api/memory/proposals/p1/approve').length;
        expect(posts, 1);
        final reads = g.sent('GET', '/api/memory').length;

        final pending = Completer<ApiResponse?>();
        heldRead = pending;
        await tester.tap(find.byKey(const ValueKey('memory-action-check')));
        await tester.pump();
        expect(g.sent('GET', '/api/memory').length, reads + 1);
        expect(
          find.byKey(const ValueKey('memory-action-error')),
          findsOneWidget,
        );
        expect(
          tester
              .widget<TextButton>(
                find.byKey(const ValueKey('memory-action-check')),
              )
              .onPressed,
          isNull,
        );
        expect(
          tester
              .widget<FilledButton>(
                find.widgetWithText(FilledButton, 'Approve'),
              )
              .onPressed,
          isNull,
        );
        await tester.tap(
          find.byKey(const ValueKey('memory-action-check')),
          warnIfMissed: false,
        );
        await tester.pump();
        expect(g.sent('GET', '/api/memory').length, reads + 1);
        expect(
          g.sent('POST', '/api/memory/proposals/p1/approve').length,
          posts,
        );

        final failed = pending;
        heldRead = null;
        failed.completeError(const TransportException('still lost'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('memory-action-error')),
          findsOneWidget,
        );
        expect(
          tester
              .widget<TextButton>(
                find.byKey(const ValueKey('memory-action-check')),
              )
              .onPressed,
          isNotNull,
        );
        expect(
          tester
              .widget<FilledButton>(
                find.widgetWithText(FilledButton, 'Approve'),
              )
              .onPressed,
          isNull,
        );
        expect(
          g.sent('POST', '/api/memory/proposals/p1/approve').length,
          posts,
        );

        await tester.tap(find.byKey(const ValueKey('memory-action-check')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('memory-action-error')), findsNothing);
        expect(
          tester
              .widget<FilledButton>(
                find.widgetWithText(FilledButton, 'Approve'),
              )
              .onPressed,
          isNotNull,
        );
        expect(
          g.sent('POST', '/api/memory/proposals/p1/approve').length,
          posts,
        );
      },
    );

    for (final fails in [false, true]) {
      appTest('a memory change disposed while pending ignores the '
          '${fails ? 'failure' : 'success'} safely', (tester) async {
        final pending = Completer<ApiResponse?>();
        final g = await _page(tester, 'memory', (g) {
          g.json['GET /api/memory'] = (_) => view;
          g.routes.insert(0, (request) {
            if (request.method == 'POST' &&
                request.path == '/api/memory/proposals/p1/approve') {
              return pending.future;
            }
            return null;
          });
        });
        await tester.tap(find.text('Approve'));
        await tester.pump();
        expect(
          g.sent('POST', '/api/memory/proposals/p1/approve'),
          hasLength(1),
        );
        await disposeApp(tester);
        if (fails) {
          pending.completeError(const TransportException('response lost'));
        } else {
          pending.complete(reply(200, view));
        }
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(
          g.sent('POST', '/api/memory/proposals/p1/approve'),
          hasLength(1),
        );
      });
    }
  });

  group('notifications', () {
    final status = {
      'publicKey': 'k',
      'subscriptions': [
        {'id': 'sub1', 'kind': 'web', 'name': 'Firefox', 'failing': false},
      ],
    };

    appTest('lists targets; remove and send a test', (tester) async {
      final g = await _page(tester, 'notifications', (g) {
        g.json['GET /api/push'] = (_) => status;
        g.json['DELETE /api/push/subscriptions'] = (_) => reply(204);
        g.json['POST /api/push/test'] = (_) => {'delivered': 1};
      });
      expect(find.text('Firefox'), findsOneWidget);
      await tester.tap(find.text('Send a test'));
      await tester.pumpAndSettle();
      expect(find.text('Sent to 1 targets.'), findsOneWidget);
      await tester.tap(find.text('Remove'));
      await tester.pumpAndSettle();
      expect(g.sent('DELETE', '/api/push/subscriptions').single.json, {
        'id': 'sub1',
      });
    });

    appTest('failed', (tester) async {
      await _page(tester, 'notifications', (g) {
        g.json['GET /api/push'] = (_) => apiError(500, 'internal');
      });
      expect(find.text('The list could not be loaded.'), findsOneWidget);
    });
  });

  group('calendar and agent access', () {
    appTest('switches send both values', (tester) async {
      var current = {'allowRead': false, 'allowPropose': false};
      final g = await _page(tester, 'calendar', (g) {
        g.json['GET /api/calendar/permissions'] = (_) => current;
        g.json['PATCH /api/calendar/permissions'] = (r) {
          current = (r.json! as Map).cast();
          return current;
        };
      });
      final propose = tester.widget<GroupedSwitchRow>(
        find.byKey(const ValueKey('calendar-allow-propose')),
      );
      expect(propose.onChanged, isNull, reason: 'needs read first');
      await tester.tap(find.text('Agents may read the calendar'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Agents may propose changes'));
      await tester.pumpAndSettle();
      expect(
        [for (final r in g.sent('PATCH', '/api/calendar/permissions')) r.json],
        [
          {'allowRead': true, 'allowPropose': false},
          {'allowRead': true, 'allowPropose': true},
        ],
      );
    });

    appTest('failed', (tester) async {
      await _page(tester, 'calendar', (g) {
        g.json['GET /api/calendar/permissions'] = (_) =>
            apiError(500, 'internal');
      });
      expect(find.text('The list could not be loaded.'), findsOneWidget);
    });

    appTest(
      'an unknown calendar access change only reads the permission again',
      (tester) async {
        final g = await _page(tester, 'calendar', (g) {
          g.json['GET /api/calendar/permissions'] = (_) => {
            'allowRead': false,
            'allowPropose': false,
          };
          g.json['PATCH /api/calendar/permissions'] = (_) =>
              throw const TransportException('response lost');
        });
        await tester.tap(find.text('Agents may read the calendar'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('calendar-access-error')),
          findsOneWidget,
        );
        expect(
          find.text(
            'Not sure the setting change reached the Gateway. The current '
            'values were read again.',
          ),
          findsOneWidget,
        );
        expect(find.byType(SnackBar), findsNothing);
        final patches = g.sent('PATCH', '/api/calendar/permissions').length;
        expect(patches, 1);
        final reads = g.sent('GET', '/api/calendar/permissions').length;
        await tester.tap(find.byKey(const ValueKey('calendar-access-check')));
        await tester.pumpAndSettle();
        expect(
          g.sent('GET', '/api/calendar/permissions').length,
          greaterThan(reads),
        );
        expect(g.sent('PATCH', '/api/calendar/permissions').length, patches);
        expect(
          find.byKey(const ValueKey('calendar-access-error')),
          findsNothing,
        );
      },
    );

    appTest(
      'an unknown calendar change keeps its notice while a delayed or failed check resolves',
      (tester) async {
        Completer<ApiResponse?>? heldRead;
        final g = await _page(tester, 'calendar', (g) {
          g.routes.insert(0, (request) {
            if (request.method == 'GET' &&
                request.path == '/api/calendar/permissions') {
              final held = heldRead;
              return held != null
                  ? held.future
                  : reply(200, {'allowRead': false, 'allowPropose': false});
            }
            return null;
          });
          g.json['PATCH /api/calendar/permissions'] = (_) =>
              throw const TransportException('response lost');
        });
        await tester.tap(find.text('Agents may read the calendar'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('calendar-access-error')),
          findsOneWidget,
        );
        final patches = g.sent('PATCH', '/api/calendar/permissions').length;
        expect(patches, 1);
        final reads = g.sent('GET', '/api/calendar/permissions').length;

        final pending = Completer<ApiResponse?>();
        heldRead = pending;
        await tester.tap(find.byKey(const ValueKey('calendar-access-check')));
        await tester.pump();
        expect(g.sent('GET', '/api/calendar/permissions').length, reads + 1);
        expect(
          find.byKey(const ValueKey('calendar-access-error')),
          findsOneWidget,
        );
        expect(
          tester
              .widget<TextButton>(
                find.byKey(const ValueKey('calendar-access-check')),
              )
              .onPressed,
          isNull,
        );
        expect(
          tester
              .widget<GroupedSwitchRow>(
                find.byKey(const ValueKey('calendar-allow-read')),
              )
              .onChanged,
          isNull,
        );
        await tester.tap(
          find.byKey(const ValueKey('calendar-access-check')),
          warnIfMissed: false,
        );
        await tester.pump();
        expect(g.sent('GET', '/api/calendar/permissions').length, reads + 1);
        expect(g.sent('PATCH', '/api/calendar/permissions').length, patches);

        final failed = pending;
        heldRead = null;
        failed.completeError(const TransportException('still lost'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('calendar-access-error')),
          findsOneWidget,
        );
        expect(
          tester
              .widget<TextButton>(
                find.byKey(const ValueKey('calendar-access-check')),
              )
              .onPressed,
          isNotNull,
        );
        expect(
          tester
              .widget<GroupedSwitchRow>(
                find.byKey(const ValueKey('calendar-allow-read')),
              )
              .onChanged,
          isNull,
        );
        expect(g.sent('PATCH', '/api/calendar/permissions').length, patches);

        await tester.tap(find.byKey(const ValueKey('calendar-access-check')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('calendar-access-error')),
          findsNothing,
        );
        expect(
          tester
              .widget<GroupedSwitchRow>(
                find.byKey(const ValueKey('calendar-allow-read')),
              )
              .onChanged,
          isNotNull,
        );
        expect(g.sent('PATCH', '/api/calendar/permissions').length, patches);
      },
    );

    for (final fails in [false, true]) {
      appTest('a calendar change disposed while pending ignores the '
          '${fails ? 'failure' : 'success'} safely', (tester) async {
        final pending = Completer<ApiResponse?>();
        final g = await _page(tester, 'calendar', (g) {
          g.json['GET /api/calendar/permissions'] = (_) => {
            'allowRead': false,
            'allowPropose': false,
          };
          g.routes.insert(0, (request) {
            if (request.method == 'PATCH' &&
                request.path == '/api/calendar/permissions') {
              return pending.future;
            }
            return null;
          });
        });
        await tester.tap(find.text('Agents may read the calendar'));
        await tester.pump();
        expect(g.sent('PATCH', '/api/calendar/permissions'), hasLength(1));
        await disposeApp(tester);
        if (fails) {
          pending.completeError(const TransportException('response lost'));
        } else {
          pending.complete(
            reply(200, {'allowRead': true, 'allowPropose': false}),
          );
        }
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(g.sent('PATCH', '/api/calendar/permissions'), hasLength(1));
      });
    }

    appTest('a calendar switch only buzzes on success or explicit refusal', (
      tester,
    ) async {
      final calls = <MethodCall>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'HapticFeedback.vibrate') calls.add(call);
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      var current = {'allowRead': false, 'allowPropose': false};
      var mode = 'unknown';
      await _page(tester, 'calendar', (g) {
        g.json['GET /api/calendar/permissions'] = (_) => current;
        g.json['PATCH /api/calendar/permissions'] = (request) {
          switch (mode) {
            case 'unknown':
              throw const TransportException('response lost');
            case 'refusal':
              return apiError(500, 'internal', 'secret raw');
            default:
              current = (request.json! as Map).cast();
              return current;
          }
        };
      });
      await tester.tap(find.text('Agents may read the calendar'));
      await tester.pumpAndSettle();
      expect(calls, isEmpty);
      expect(
        find.byKey(const ValueKey('calendar-access-error')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('calendar-access-check')));
      await tester.pumpAndSettle();
      mode = 'refusal';
      await tester.tap(find.text('Agents may read the calendar'));
      await tester.pumpAndSettle();
      expect(calls, hasLength(1));
      mode = 'success';
      await tester.tap(find.text('Agents may read the calendar'));
      await tester.pumpAndSettle();
      expect(calls, hasLength(2));
      expect(find.byKey(const ValueKey('calendar-access-error')), findsNothing);
    });
  });

  group('modes', () {
    appTest('lists each mode, read only', (tester) async {
      await _page(tester, 'modes', (g) {
        g.json['GET /api/modes'] = (_) => {
          'modes': [
            {'id': 'default', 'label': 'Coding', 'description': 'Edits code'},
          ],
        };
      });
      expect(find.text('Coding'), findsOneWidget);
      expect(find.text('default · Edits code'), findsOneWidget);
    });

    appTest('failed', (tester) async {
      await _page(tester, 'modes', (g) {
        g.json['GET /api/modes'] = (_) => apiError(500, 'internal');
      });
      expect(find.text('The list could not be loaded.'), findsOneWidget);
    });
  });
}
