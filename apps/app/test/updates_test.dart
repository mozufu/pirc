// plans/updates.md step 2: the About and updates page, the advisory banner
// on the Chat and Work tabs, and the 426 page that names the release.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/connection.dart';
import 'package:pirc_app/src/connection/hints.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/platform/links.dart';
import 'package:pirc_app/src/platform/shell_worker.dart';
import 'package:pirc_app/src/platform/web_page.dart';
import 'package:pirc_app/src/settings/settings_widgets.dart' show appVersion;
import 'package:pirc_app/src/updates/updates.dart';
import 'package:pirc_app/src/updates/web_reload.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/harness.dart';
import 'support/updates_fixture.dart';

final _clock = clockProvider.overrideWithValue(() => updatesNow);

FakeGateway _gateway([Map<String, Object?>? report]) {
  final gateway = FakeGateway();
  if (report != null) gateway.json['GET /api/updates'] = (_) => report;
  return gateway;
}

/// Scrolls [finder] into view, lets the list settle, then taps it.
Future<void> _tapVisible(WidgetTester tester, Finder finder) async {
  // Mid-screen, so that what appears around it stays on screen.
  await Scrollable.ensureVisible(tester.element(finder), alignment: 0.5);
  await tester.pumpAndSettle();
  await tester.tap(finder);
}

Finder _state(String text) => find.descendant(
  of: find.byKey(const Key('updates-state')),
  matching: find.textContaining(text),
);

void main() {
  group('About and updates', () {
    appTest('versions of the app, the Gateway and each node', (tester) async {
      await pumpApp(
        tester,
        gateway: _gateway(updatesJson()),
        location: '/settings/about',
        overrides: [_clock],
      );
      expect(find.text('About and updates'), findsOneWidget);
      expect(find.text('Gateway version'), findsOneWidget);
      expect(find.text('linux-x86_64 · nix'), findsNWidgets(2));
      expect(find.text('Chat node chat'), findsOneWidget);
      // A node that reported nothing.
      expect(find.text('Node old'), findsOneWidget);
      expect(find.text('Version unknown'), findsOneWidget);
    });

    appTest('the newest release, its summary, wait and manual steps', (
      tester,
    ) async {
      final links = FakeAppLinks();
      await pumpApp(
        tester,
        gateway: _gateway(updatesJson()),
        location: '/settings/about',
        overrides: [_clock],
        links: links,
      );
      expect(_state('Checked '), findsOneWidget);
      expect(find.textContaining('Up to date'), findsNothing);
      expect(find.text('pirc 0.12.2 is available'), findsOneWidget);
      expect(find.text('Fixes the agent sandbox.'), findsOneWidget);
      expect(find.textContaining('Waiting period until'), findsOneWidget);
      expect(
        find.textContaining('Update the pirc flake input to the release tag'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Update the Gateway and every node together.'),
        findsOneWidget,
      );
      await _tapVisible(tester, find.byKey(const Key('updates-view-release')));
      await tester.pumpAndSettle();
      expect(links.opened, [
        Uri.parse('https://github.com/mozufu/pirc/releases/tag/v0.12.2'),
      ]);
    });

    appTest('a version without an upgrade path is named, not offered', (
      tester,
    ) async {
      await pumpApp(
        tester,
        gateway: _gateway({
          ...updatesJson(offers: false),
          'refused': [
            {'version': '0.13.0', 'reason': 'no_upgrade_path'},
          ],
        }),
        location: '/settings/about',
        overrides: [_clock],
      );
      expect(
        find.textContaining('pirc 0.13.0 cannot be installed'),
        findsOneWidget,
      );
      expect(find.textContaining('Up to date'), findsNothing);
    });

    appTest('each install kind has its own steps', (tester) async {
      for (final (kind, text) in [
        ('archive', 'Download the archive for linux-x86_64'),
        ('docker', "Pull the release's images"),
        ('source', 'Check out the release tag'),
      ]) {
        await pumpApp(
          tester,
          gateway: _gateway(updatesJson(installKind: kind)),
          location: '/settings/about',
          overrides: [_clock],
        );
        expect(find.textContaining(text), findsOneWidget, reason: kind);
        await disposeApp(tester);
      }
    });

    appTest('the check state is never "up to date" without a current check', (
      tester,
    ) async {
      for (final (report, text) in [
        (updatesJson(offers: false, nodes: sameVersionNodes), 'Up to date.'),
        // A node that reported no version is not up to date.
        (updatesJson(offers: false), 'Checked '),
        // Nor is an index this app cannot read.
        (
          updatesJson(offers: false, nodes: sameVersionNodes)
            ..['index'] = {'format': 2},
          'Checked ',
        ),
        (
          updatesJson(result: 'unreachable'),
          'Could not check for updates. Last good check:',
        ),
        (
          updatesJson(result: 'unreachable', freshness: 'no_data'),
          'No check has worked yet.',
        ),
        (
          updatesJson(
            offers: false,
            freshness: 'stale',
            lastGoodAt: updatesNow.subtract(const Duration(days: 8)),
          ),
          'may be out of date',
        ),
        (
          updatesJson(offers: false, result: null, freshness: 'no_data'),
          'has not checked for updates yet',
        ),
        (
          updatesJson(
            offers: false,
            result: null,
            freshness: 'no_data',
            checkForUpdates: false,
          ),
          'Automatic update checks are off.',
        ),
        (
          updatesJson(
            offers: false,
            nodes: sameVersionNodes,
            checkForUpdates: false,
          ),
          'Automatic update checks are off. Last good check:',
        ),
        // The Gateway said current, but that was nine days ago.
        (
          updatesJson(
            offers: false,
            nodes: sameVersionNodes,
            lastGoodAt: updatesNow.subtract(const Duration(days: 9)),
          ),
          'may be out of date',
        ),
        (null, 'does not report updates'),
      ]) {
        await pumpApp(
          tester,
          gateway: _gateway(report),
          location: '/settings/about',
          overrides: [_clock],
        );
        expect(_state(text), findsOneWidget, reason: text);
        if (text != 'Up to date.') {
          expect(find.textContaining('Up to date'), findsNothing);
        }
        await disposeApp(tester);
      }
    });

    appTest('advisories list what they affect and link the fix', (
      tester,
    ) async {
      final links = FakeAppLinks();
      await pumpApp(
        tester,
        gateway: _gateway(
          updatesJson(
            advisories: [
              advisoryJson(
                'PIRC-1',
                components: ['gateway', 'chat'],
                severity: 'medium',
                action: 'workaround',
              )..['workaround'] = {'en': 'Turn off pots.'},
            ],
          ),
        ),
        location: '/settings/about',
        overrides: [_clock],
        links: links,
      );
      expect(find.text('Known problems'), findsOneWidget);
      expect(find.text('The agent sandbox can be left'), findsOneWidget);
      expect(
        find.textContaining(
          'Affects the Gateway, node chat. Fixed in 0.12.2. '
          'What to do: Turn off pots.',
        ),
        findsOneWidget,
      );
      final view = find.descendant(
        of: find.byKey(const ValueKey('advisory-PIRC-1')),
        matching: find.text('View release'),
      );
      await _tapVisible(tester, view);
      await tester.pumpAndSettle();
      expect(links.opened.single.path, '/mozufu/pirc/releases/tag/v0.12.2');
    });

    appTest('an advisory for the Web app the install serves', (tester) async {
      final report = [
        advisoryJson('PIRC-1', components: ['app-web']),
      ];
      // Without the Web service it concerns neither this app nor the install.
      await pumpApp(
        tester,
        gateway: _gateway(updatesJson(advisories: report)),
        location: '/settings/about',
        overrides: [_clock],
      );
      expect(find.text('Known problems'), findsNothing);
      await disposeApp(tester);

      await pumpApp(
        tester,
        gateway: _gateway(updatesJson(advisories: report, webService: true)),
        location: '/settings/about',
        overrides: [_clock],
      );
      expect(find.text('The agent sandbox can be left'), findsOneWidget);
      expect(
        find.textContaining('Affects the Web app. Fixed in 0.12.2.'),
        findsOneWidget,
      );
      // Reload is for this app's own advisory only.
      expect(
        find.byKey(const ValueKey('advisory-reload-PIRC-1')),
        findsNothing,
      );
    });

    appTest('the Gateway settings and Check now', (tester) async {
      final gateway = _gateway(updatesJson());
      gateway.json['PATCH /api/updates/settings'] = (_) => {
        'settings': {
          'checkForUpdates': false,
          'alsoOfferPrereleases': false,
          'revision': 5,
        },
      };
      gateway.json['POST /api/updates/check'] = (_) =>
          apiError(429, 'too_many_requests');
      await pumpApp(
        tester,
        gateway: gateway,
        location: '/settings/about',
        overrides: [_clock],
      );
      final setting = find.byKey(const Key('updates-check-setting'));
      // The switch is the automatic check; Check now still asks once.
      expect(find.text('Check automatically'), findsOneWidget);
      expect(
        find.text(
          'The Gateway asks GitHub at start and every 12 hours. Check now '
          'still asks once when pressed, even when this is off.',
        ),
        findsOneWidget,
      );
      await _tapVisible(tester, setting);
      await tester.pumpAndSettle();
      expect(gateway.sent('PATCH', '/api/updates/settings').single.json, {
        'revision': 4,
        'checkForUpdates': false,
      });
      // The page reads again.
      expect(gateway.sent('GET', '/api/updates').length, greaterThan(1));
      final now = find.byKey(const Key('updates-check-now'));
      await _tapVisible(tester, now);
      await tester.pumpAndSettle();
      expect(gateway.sent('POST', '/api/updates/check'), hasLength(1));
      expect(
        find.text('Updates were checked less than a minute ago.'),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('updates-settings-error')),
        findsOneWidget,
      );
      expect(find.byType(SnackBar), findsNothing);
    });

    appTest('a refused check now explains it without a raw error', (
      tester,
    ) async {
      final gateway = _gateway(updatesJson());
      gateway.json['POST /api/updates/check'] = (_) =>
          apiError(500, 'internal', 'secret raw');
      await pumpApp(
        tester,
        gateway: gateway,
        location: '/settings/about',
        overrides: [_clock],
      );
      await _tapVisible(tester, find.byKey(const Key('updates-check-now')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('updates-settings-error')),
        findsOneWidget,
      );
      expect(
        find.text(
          'The update action did not go through. Check the update state and '
          'try again.',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('secret raw'), findsNothing);
      expect(find.byType(SnackBar), findsNothing);
      expect(gateway.sent('POST', '/api/updates/check'), hasLength(1));
      expect(find.text('Try again'), findsOneWidget);
      gateway.json['POST /api/updates/check'] = (_) => updatesJson();
      await _tapVisible(
        tester,
        find.byKey(const ValueKey('updates-settings-action')),
      );
      await tester.pumpAndSettle();
      expect(gateway.sent('POST', '/api/updates/check'), hasLength(2));
      expect(
        find.byKey(const ValueKey('updates-settings-error')),
        findsNothing,
      );
    });

    appTest('an unknown check now only reads updates and never checks twice', (
      tester,
    ) async {
      final gateway = _gateway(updatesJson());
      gateway.json['POST /api/updates/check'] = (_) =>
          throw const TransportException('response lost');
      await pumpApp(
        tester,
        gateway: gateway,
        location: '/settings/about',
        overrides: [_clock],
      );
      await _tapVisible(tester, find.byKey(const Key('updates-check-now')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('updates-settings-error')),
        findsOneWidget,
      );
      expect(
        find.text(
          'Not sure this reached the Gateway. The update state was read '
          'again.',
        ),
        findsOneWidget,
      );
      expect(find.text('Check status'), findsOneWidget);
      expect(find.text('Try again'), findsNothing);
      expect(find.byType(SnackBar), findsNothing);
      final posts = gateway.sent('POST', '/api/updates/check').length;
      expect(posts, 1);
      final reads = gateway.sent('GET', '/api/updates').length;
      await _tapVisible(
        tester,
        find.byKey(const ValueKey('updates-settings-action')),
      );
      await tester.pumpAndSettle();
      expect(gateway.sent('GET', '/api/updates').length, greaterThan(reads));
      expect(gateway.sent('POST', '/api/updates/check').length, posts);
      expect(
        find.byKey(const ValueKey('updates-settings-error')),
        findsNothing,
      );
    });

    appTest(
      'a delayed or failed update check retains unknown and never checks twice',
      (tester) async {
        final gateway = _gateway(updatesJson());
        final originalRead = gateway.json.remove('GET /api/updates')!;
        Completer<ApiResponse?>? heldRead;
        gateway.routes.insert(0, (request) {
          if (request.method == 'GET' && request.path == '/api/updates') {
            final held = heldRead;
            return held != null
                ? held.future
                : reply(200, originalRead(request));
          }
          return null;
        });
        gateway.json['POST /api/updates/check'] = (_) =>
            throw const TransportException('response lost');
        await pumpApp(
          tester,
          gateway: gateway,
          location: '/settings/about',
          overrides: [_clock],
        );
        await _tapVisible(tester, find.byKey(const Key('updates-check-now')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('updates-settings-error')),
          findsOneWidget,
        );
        final posts = gateway.sent('POST', '/api/updates/check').length;
        expect(posts, 1);
        expect(
          tester
              .widget<GroupedRow>(find.byKey(const Key('updates-check-now')))
              .enabled,
          isFalse,
        );

        final pending = Completer<ApiResponse?>();
        heldRead = pending;
        final reads = gateway.sent('GET', '/api/updates').length;
        await tester.tap(find.byKey(const ValueKey('updates-settings-action')));
        await tester.pump();
        expect(gateway.sent('GET', '/api/updates').length, reads + 1);
        expect(
          find.byKey(const ValueKey('updates-settings-error')),
          findsOneWidget,
        );
        expect(
          tester
              .widget<TextButton>(
                find.byKey(const ValueKey('updates-settings-action')),
              )
              .onPressed,
          isNull,
        );

        pending.completeError(const TransportException('still lost'));
        heldRead = null;
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('updates-settings-error')),
          findsOneWidget,
        );
        expect(
          find.text(
            'Not sure this reached the Gateway. The update state was read '
            'again.',
          ),
          findsOneWidget,
        );
        expect(
          tester
              .widget<TextButton>(
                find.byKey(const ValueKey('updates-settings-action')),
              )
              .onPressed,
          isNotNull,
        );
        expect(gateway.sent('POST', '/api/updates/check').length, posts);

        await _tapVisible(
          tester,
          find.byKey(const ValueKey('updates-settings-action')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('updates-settings-error')),
          findsNothing,
        );
        expect(gateway.sent('POST', '/api/updates/check').length, posts);
      },
    );

    appTest('an unknown update check does not buzz', (tester) async {
      final calls = <MethodCall>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'HapticFeedback.vibrate') calls.add(call);
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      final gateway = _gateway(updatesJson());
      gateway.json['POST /api/updates/check'] = (_) =>
          throw const TransportException('response lost');
      await pumpApp(
        tester,
        gateway: gateway,
        location: '/settings/about',
        overrides: [_clock],
      );
      await _tapVisible(tester, find.byKey(const Key('updates-check-now')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('updates-settings-error')),
        findsOneWidget,
      );
      expect(calls, isEmpty);
    });

    appTest('release texts follow the language', (tester) async {
      await pumpApp(
        tester,
        gateway: _gateway(updatesJson(advisories: [advisoryJson('PIRC-1')])),
        location: '/settings/about',
        overrides: [_clock],
        saved: Saved(
          prefs: {
            PrefKeys.gatewayUrl: 'https://gateway.test/',
            PrefKeys.language: 'zh-TW',
          },
        ),
      );
      expect(find.text('修正代理沙箱。'), findsOneWidget);
      expect(find.text('代理沙箱可能被跳出'), findsWidgets);
    });

    appTest('the page reads again on the updates hint', (tester) async {
      final gateway = _gateway(updatesJson(offers: false));
      final container = await pumpApp(
        tester,
        gateway: gateway,
        location: '/settings/about',
        overrides: [_clock],
      );
      expect(appHintKinds, contains('updates'));
      expect(find.text('pirc 0.12.2 is available'), findsNothing);
      gateway.json['GET /api/updates'] = (_) => updatesJson();
      gateway.socket('/api/hints')!.push({'type': 'updates_changed'});
      await tester.pumpAndSettle();
      expect(find.text('pirc 0.12.2 is available'), findsOneWidget);
      expect(container.read(updatesProvider).value!.offers, hasLength(1));
    });
  });

  group('About and updates, more cases', () {
    appTest('mixed or unknown versions are named', (tester) async {
      await pumpApp(
        tester,
        gateway: _gateway(updatesJson(offers: false)),
        location: '/settings/about',
        overrides: [_clock],
      );
      expect(find.byKey(const Key('updates-mixed')), findsOneWidget);
      await disposeApp(tester);
      await pumpApp(
        tester,
        gateway: _gateway(updatesJson(offers: false, nodes: sameVersionNodes)),
        location: '/settings/about',
        overrides: [_clock],
      );
      expect(find.byKey(const Key('updates-mixed')), findsNothing);
    });

    appTest(
      'a node whose Chromium is too old or unread says its browser is off',
      (tester) async {
        Map<String, Object?> node(String id, Map<String, Object?>? chromium) =>
            {
              'id': id,
              'role': 'node',
              'version': appVersion,
              'platform': 'linux-x86_64',
              'schema': 2104,
              'installKind': 'nix',
              'chromium': chromium,
            };
        await pumpApp(
          tester,
          gateway: _gateway(
            updatesJson(
              offers: false,
              nodes: [
                node('fine', {
                  'minimum': '131.0.6778.0',
                  'version': '131.0.6778.85',
                  'status': 'ok',
                }),
                node('old', {
                  'minimum': '131.0.6778.0',
                  'version': '120.0.6099.109',
                  'status': 'too_old',
                }),
                node('unread', {
                  'minimum': '131.0.6778.0',
                  'status': 'unknown',
                }),
                node('none', {
                  'minimum': '131.0.6778.0',
                  'status': 'unavailable',
                }),
                node('silent', null),
              ],
            ),
          ),
          location: '/settings/about',
          overrides: [_clock],
        );
        Finder tile(String id) => find.byKey(ValueKey('about-chromium-$id'));
        Finder within(String id, String text) =>
            find.descendant(of: tile(id), matching: find.textContaining(text));
        await tester.scrollUntilVisible(
          tile('old'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        // A Chromium that meets the minimum shows only its version.
        expect(within('fine', '131.0.6778.85'), findsOneWidget);
        expect(within('fine', 'browser tools'), findsNothing);
        // One that does not names the minimum and that the browser tools are off.
        expect(within('old', '120.0.6099.109'), findsOneWidget);
        expect(within('old', 'Older than 131.0.6778.0'), findsOneWidget);
        expect(
          within('old', 'page reads (web_read) on this node are off'),
          findsOneWidget,
        );
        expect(within('unread', 'could not be read'), findsOneWidget);
        expect(within('unread', '131.0.6778.0 or newer'), findsOneWidget);
        // Without a Chromium or a report there is nothing to show.
        expect(tile('none'), findsNothing);
        expect(tile('silent'), findsNothing);
      },
    );

    appTest(
      'a node with no updater on its host is updated by hand, from the release',
      (tester) async {
        Map<String, Object?> node(String id, bool participant, bool manual) => {
          'id': id,
          'role': 'node',
          'version': appVersion,
          'platform': 'linux-x86_64',
          'schema': 2104,
          'installKind': 'native',
          'participant': participant,
          'manualUpdate': manual,
        };
        final links = FakeAppLinks();
        await pumpApp(
          tester,
          gateway: _gateway(
            updatesJson(
              nodes: [node('gpu', true, false), node('lab', false, true)],
            ),
          ),
          location: '/settings/about',
          overrides: [_clock],
          links: links,
        );
        final manual = find.byKey(const ValueKey('about-node-manual-lab'));
        await tester.scrollUntilVisible(
          manual,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(
          find.descendant(
            of: manual,
            matching: find.text('Node lab is updated by hand'),
          ),
          findsOneWidget,
        );
        // A node whose updater takes part is updated by the plan.
        expect(
          find.byKey(const ValueKey('about-node-manual-gpu')),
          findsNothing,
        );
        await _tapVisible(
          tester,
          find.byKey(const ValueKey('about-node-release-lab')),
        );
        await tester.pumpAndSettle();
        expect(links.opened, [
          Uri.parse('https://github.com/mozufu/pirc/releases/tag/v0.12.2'),
        ]);
      },
    );

    appTest('a release for another client API says the app needs updating', (
      tester,
    ) async {
      for (final (api, shown) in [(3, true), (2, false)]) {
        await pumpApp(
          tester,
          gateway: _gateway(
            updatesJson(releases: [releaseFileJson(apiVersion: api)]),
          ),
          location: '/settings/about',
          overrides: [_clock],
        );
        expect(
          find.text('After this update, this app needs updating too.'),
          shown ? findsOneWidget : findsNothing,
          reason: '$api',
        );
        await disposeApp(tester);
      }
    });

    appTest('a withdrawn fix release is not linked', (tester) async {
      await pumpApp(
        tester,
        gateway: _gateway(
          updatesJson(
            offers: false,
            latestStatus: 'withdrawn',
            advisories: [advisoryJson('PIRC-1')],
          ),
        ),
        location: '/chat',
        overrides: [_clock],
      );
      expect(find.byKey(const Key('update-banner')), findsOneWidget);
      expect(find.byKey(const Key('update-banner-release')), findsNothing);
    });

    appTest('two quick changes send the revision of the first answer', (
      tester,
    ) async {
      final gateway = _gateway(updatesJson());
      var revision = 4;
      gateway.json['PATCH /api/updates/settings'] = (_) => {
        'settings': {
          'checkForUpdates': false,
          'alsoOfferPrereleases': false,
          'revision': ++revision,
        },
      };
      await pumpApp(
        tester,
        gateway: gateway,
        location: '/settings/about',
        overrides: [_clock],
      );
      for (final key in [
        'updates-check-setting',
        'updates-prerelease-setting',
      ]) {
        final finder = find.byKey(Key(key));
        await _tapVisible(tester, finder);
        await tester.pumpAndSettle();
      }
      expect(
        [
          for (final request in gateway.sent('PATCH', '/api/updates/settings'))
            (request.json! as Map)['revision'],
        ],
        [4, 5],
      );
    });

    appTest('offline, the last report and its banner stay', (tester) async {
      final gateway = _gateway(
        updatesJson(advisories: [advisoryJson('PIRC-1')]),
      );
      final container = await pumpApp(
        tester,
        gateway: gateway,
        location: '/chat',
        overrides: [_clock],
      );
      expect(find.byKey(const Key('update-banner')), findsOneWidget);
      gateway.sendError = const TransportException('offline');
      gateway.socket('/api/hints')!.serverClose(1006);
      container.invalidate(updatesProvider);
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const Key('update-banner')), findsOneWidget);
    });
  });

  group('a security advisory', () {
    Finder tagIn(String key) => find.descendant(
      of: find.byKey(ValueKey(key)),
      matching: find.widgetWithText(LogTag, 'Security'),
    );

    appTest('is labelled in Known problems, whatever its urgency; other kinds '
        'are not', (tester) async {
      final semantics = tester.ensureSemantics();
      await pumpApp(
        tester,
        gateway: _gateway(
          updatesJson(
            advisories: [
              advisoryJson('PIRC-1', severity: 'low'),
              advisoryJson('PIRC-2', severity: 'critical', kind: 'bug'),
              // A kind a newer index names.
              advisoryJson('PIRC-3', kind: 'telemetry'),
            ],
          ),
        ),
        location: '/settings/about',
        overrides: [_clock],
      );
      expect(tagIn('advisory-PIRC-1'), findsOneWidget);
      expect(find.byKey(const ValueKey('advisory-PIRC-2')), findsOneWidget);
      expect(tagIn('advisory-PIRC-2'), findsNothing);
      expect(find.byKey(const ValueKey('advisory-PIRC-3')), findsOneWidget);
      expect(tagIn('advisory-PIRC-3'), findsNothing);
      expect(find.byType(LogTag), findsOneWidget);
      expect(find.bySemanticsLabel('Security advisory'), findsOneWidget);
      semantics.dispose();
    });

    appTest('is labelled in Chinese', (tester) async {
      final semantics = tester.ensureSemantics();
      await pumpApp(
        tester,
        gateway: _gateway(updatesJson(advisories: [advisoryJson('PIRC-1')])),
        location: '/settings/about',
        overrides: [_clock],
        saved: Saved(
          prefs: {
            PrefKeys.gatewayUrl: 'https://gateway.test/',
            PrefKeys.language: 'zh-TW',
          },
        ),
      );
      expect(find.widgetWithText(LogTag, '安全'), findsOneWidget);
      expect(find.bySemanticsLabel('安全公告'), findsOneWidget);
      semantics.dispose();
    });

    // An index with an advisory of no kind is not read at all (P43, as the
    // Gateway's parser), so nothing of it is listed.
    appTest('without a kind, nothing is listed or labelled', (tester) async {
      await pumpApp(
        tester,
        gateway: _gateway(
          updatesJson(advisories: [advisoryJson('PIRC-1', kind: null)]),
        ),
        location: '/settings/about',
        overrides: [_clock],
      );
      expect(find.byKey(const ValueKey('advisory-PIRC-1')), findsNothing);
      expect(find.byType(LogTag), findsNothing);
    });

    appTest('is labelled in the banner, and a bug is not', (tester) async {
      for (final (kind, labelled) in [('security', true), ('bug', false)]) {
        await pumpApp(
          tester,
          gateway: _gateway(
            updatesJson(advisories: [advisoryJson('PIRC-1', kind: kind)]),
          ),
          overrides: [_clock],
        );
        expect(find.byKey(const Key('update-banner')), findsOneWidget);
        expect(
          tagIn('update-banner'),
          labelled ? findsOneWidget : findsNothing,
          reason: kind,
        );
      }
    });

    appTest('a release offered after 24 hours says it is a security fix', (
      tester,
    ) async {
      // 48 hours, or a Gateway that does not say: no such claim.
      for (final (hours, said) in [(24, true), (48, false), (null, false)]) {
        await pumpApp(
          tester,
          gateway: _gateway(updatesJson(waitHours: hours)),
          location: '/settings/about',
          overrides: [_clock],
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('updates-newest')),
            matching: find.textContaining('· Security fix'),
          ),
          said ? findsOneWidget : findsNothing,
          reason: '$hours',
        );
      }
    });
  });

  group('the banner', () {
    appTest('shows on Chat and Work for an urgent advisory', (tester) async {
      await pumpApp(
        tester,
        gateway: _gateway(updatesJson(advisories: [advisoryJson('PIRC-1')])),
        location: '/chat',
        overrides: [_clock],
        width: 375,
        height: 812,
      );
      expect(find.byKey(const Key('update-banner')), findsOneWidget);
      expect(
        tester.widget(find.byKey(const Key('update-banner'))),
        isA<PircStatusBanner>(),
      );
      expect(
        find.descendant(
          of: find.byKey(const Key('update-banner')),
          matching: find.text('The agent sandbox can be left'),
        ),
        findsOneWidget,
      );
      // Only View release: no install action in M10A.
      expect(find.byKey(const Key('update-banner-release')), findsOneWidget);
      expect(find.textContaining('Update now'), findsNothing);
      await disposeApp(tester);
      await pumpApp(
        tester,
        gateway: _gateway(updatesJson(advisories: [advisoryJson('PIRC-1')])),
        location: '/work',
        overrides: [_clock],
        width: 375,
        height: 812,
      );
      expect(find.byKey(const Key('update-banner')), findsOneWidget);
    });

    appTest('update_now shows a banner; low severities do not', (tester) async {
      for (final (advisory, shown) in [
        (advisoryJson('A', severity: 'low', action: 'update_now'), true),
        (advisoryJson('B', severity: 'critical'), true),
        (advisoryJson('C', severity: 'medium'), false),
        // Not affecting anything here.
        (advisoryJson('D', components: ['app-macos']), false),
        (advisoryJson('E', range: {'from': '0.11.0'}), false),
      ]) {
        await pumpApp(
          tester,
          gateway: _gateway(updatesJson(advisories: [advisory])),
          location: '/chat',
          overrides: [_clock],
        );
        expect(
          find.byKey(const Key('update-banner')),
          shown ? findsOneWidget : findsNothing,
          reason: '${advisory['id']}',
        );
        await disposeApp(tester);
      }
    });

    appTest('hidden per advisory; a new advisory shows again', (tester) async {
      final gateway = _gateway(
        updatesJson(advisories: [advisoryJson('PIRC-1')]),
      );
      await pumpApp(
        tester,
        gateway: gateway,
        location: '/chat',
        overrides: [_clock],
      );
      await tester.tap(find.byKey(const Key('update-banner-hide')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('update-banner')), findsNothing);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getStringList(PrefKeys.hiddenAdvisories), ['PIRC-1']);
      gateway.json['GET /api/updates'] = (_) => updatesJson(
        advisories: [advisoryJson('PIRC-1'), advisoryJson('PIRC-2')],
      );
      gateway.socket('/api/hints')!.push({'type': 'updates_changed'});
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('update-banner')), findsOneWidget);
      await disposeApp(tester);
      // Still hidden after a restart.
      await pumpApp(
        tester,
        gateway: _gateway(updatesJson(advisories: [advisoryJson('PIRC-1')])),
        location: '/chat',
        overrides: [_clock],
        saved: Saved(
          prefs: {
            PrefKeys.gatewayUrl: 'https://gateway.test/',
            PrefKeys.hiddenAdvisories: ['PIRC-1'],
          },
        ),
      );
      expect(find.byKey(const Key('update-banner')), findsNothing);
    });

    appTest('without a browser the release address is shown to copy', (
      tester,
    ) async {
      await pumpApp(
        tester,
        gateway: _gateway(updatesJson(advisories: [advisoryJson('PIRC-1')])),
        location: '/chat',
        overrides: [_clock],
      );
      await tester.tap(find.byKey(const Key('update-banner-release')));
      await tester.pumpAndSettle();
      expect(
        find.text('https://github.com/mozufu/pirc/releases/tag/v0.12.2'),
        findsOneWidget,
      );
      expect(find.text('Copy'), findsOneWidget);
    });

    appTest('the Web build opens a tab and reloads for its own advisory', (
      tester,
    ) async {
      final page = FakeWebPage();
      await pumpApp(
        tester,
        gateway: _gateway(
          updatesJson(
            advisories: [
              advisoryJson('PIRC-1', components: ['app-web']),
            ],
          ),
        ),
        location: '/chat',
        web: true,
        overrides: [_clock, webPageProvider.overrideWithValue(page)],
      );
      expect(find.textContaining('Affects this app'), findsOneWidget);
      await tester.tap(find.byKey(const Key('update-banner-release')));
      await tester.tap(find.byKey(const Key('update-banner-reload')));
      await tester.pumpAndSettle();
      expect(page.opened.single.path, '/mozufu/pirc/releases/tag/v0.12.2');
      expect(page.reloads, 1);
    });

    for (final location in ['/chat', '/settings/about']) {
      appTest('Reload on $location shows progress and then a failure', (
        tester,
      ) async {
        final page = FakeWebPage();
        final worker = FakeBuildWorker();
        final registration = FakeShellRegistration()..installing = worker;
        await pumpApp(
          tester,
          gateway: _gateway(
            updatesJson(
              advisories: [
                advisoryJson('PIRC-1', components: ['app-web']),
              ],
            ),
          ),
          location: location,
          web: true,
          overrides: [
            _clock,
            webPageProvider.overrideWithValue(page),
            shellWorkerProvider.overrideWithValue(
              FakeShellWorker(found: registration),
            ),
          ],
        );
        final button = location == '/chat'
            ? find.byKey(const Key('update-banner-reload'))
            : find.byKey(const ValueKey('advisory-reload-PIRC-1'));
        await _tapVisible(tester, button);
        await tester.pump();
        expect(find.text('Getting the new version\u2026'), findsWidgets);
        await tester.tap(button);
        await tester.pump();
        expect(registration.updates, 1);

        registration.installing = null;
        worker.state = BuildWorkerState.redundant;
        await tester.pumpAndSettle();
        expect(
          find.textContaining('The new version did not download.'),
          findsWidgets,
        );
        expect(
          find.descendant(of: button, matching: find.text('Try again')),
          findsOneWidget,
        );
        expect(page.reloads, 0);
      });
    }
  });

  group('426', () {
    appTest('names the release of the Gateway that speaks another API', (
      tester,
    ) async {
      final links = FakeAppLinks();
      final gateway = _gateway(updatesJson(gatewayVersion: '0.12.2'))
        ..capabilities = capabilitiesJson(apiVersion: 3);
      final container = await pumpApp(
        tester,
        gateway: gateway,
        overrides: [_clock],
        links: links,
      );
      expect(
        container.read(connectionProvider).phase,
        ConnectionPhase.upgradeRequired,
      );
      expect(
        find.text(
          'Your Gateway runs pirc 0.12.2. Install the app from that release '
          'to continue.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('upgrade-view-release')));
      await tester.pumpAndSettle();
      expect(links.opened.single.path, '/mozufu/pirc/releases/tag/v0.12.2');
    });

    appTest(
      'a newer Gateway on a pre-release links it while pre-releases are not offered',
      (tester) async {
        final links = FakeAppLinks();
        final json = updatesJson(gatewayVersion: '0.13.0-rc.1');
        ((json['index']! as Map<String, Object?>)['releases']! as List).add({
          'version': '0.13.0-rc.1',
          'tag': 'v0.13.0-rc.1',
          'publishedAt': '2026-12-19T09:00:00Z',
          'status': 'supported',
          'prerelease': true,
          'summary': {'en': 'A candidate.'},
        });
        expect(
          (json['settings']! as Map<String, Object?>)['alsoOfferPrereleases'],
          isFalse,
        );
        final gateway = _gateway(json)
          ..capabilities = capabilitiesJson(apiVersion: 3);
        await pumpApp(
          tester,
          gateway: gateway,
          overrides: [_clock],
          links: links,
        );
        expect(
          find.text(
            'Your Gateway runs pirc 0.13.0-rc.1. Install the app from that '
            'release to continue.',
          ),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const Key('upgrade-view-release')));
        await tester.pumpAndSettle();
        expect(
          links.opened.single.path,
          '/mozufu/pirc/releases/tag/v0.13.0-rc.1',
        );
      },
    );

    appTest('an older Gateway is told to update to this app\'s version', (
      tester,
    ) async {
      final links = FakeAppLinks();
      final gateway = _gateway(updatesJson(gatewayVersion: '0.9.0'))
        ..capabilities = capabilitiesJson(apiVersion: 1);
      await pumpApp(
        tester,
        gateway: gateway,
        overrides: [_clock],
        links: links,
      );
      expect(
        find.text(
          'Your Gateway runs pirc 0.9.0, which is older than this app. '
          'Update the Gateway to pirc $appVersion.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('upgrade-view-release')));
      await tester.pumpAndSettle();
      expect(
        links.opened.single.path,
        '/mozufu/pirc/releases/tag/v$appVersion',
      );
    });

    test(
      'a pre-release is linked only while they are offered, but never hides the app\'s own',
      () {
        Map<String, Object?> json({required bool offerPrereleases}) {
          final base = updatesJson();
          final index = base['index']! as Map<String, Object?>;
          (index['releases']! as List).add({
            'version': '0.13.0-rc.1',
            'tag': 'v0.13.0-rc.1',
            'publishedAt': '2026-12-19T07:40:00Z',
            'status': 'supported',
            'prerelease': true,
            'summary': {'en': 'A candidate.'},
          });
          (base['settings']! as Map<String, Object?>)['alsoOfferPrereleases'] =
              offerPrereleases;
          return base;
        }

        final candidate = ReleaseVersion.parse('0.13.0-rc.1');
        final off = UpdatesReport.fromJson(json(offerPrereleases: false));
        final on = UpdatesReport.fromJson(json(offerPrereleases: true));
        expect(releaseUrl(off, candidate), isNull);
        expect(releaseUrl(off, candidate, ownVersion: true), isNotNull);
        expect(releaseUrl(on, candidate), endsWith('/tag/v0.13.0-rc.1'));
        expect(releaseUrl(off, ReleaseVersion.parse('0.12.2')), isNotNull);
      },
    );

    appTest('without update information the page stays generic', (
      tester,
    ) async {
      final gateway = _gateway()
        ..capabilities = capabilitiesJson(apiVersion: 3);
      await pumpApp(tester, gateway: gateway, overrides: [_clock]);
      expect(
        find.text(
          'This version of the app is too old for your Gateway. Update it to '
          'continue.',
        ),
        findsOneWidget,
      );
      expect(find.byKey(const Key('upgrade-view-release')), findsNothing);
    });

    appTest('a Gateway upgraded under the running Web app offers the new '
        'version, and Reload starts it', (tester) async {
      var upgraded = false;
      final gateway = _gateway(updatesJson(gatewayVersion: '0.12.2'));
      // From the upgrade on the Gateway speaks another API and refuses this
      // build: its sockets and every request but the two it exempts.
      gateway.routes.add(
        (request) => upgraded ? apiError(426, 'client_upgrade_required') : null,
      );
      final page = FakeWebPage();
      final worker = FakeBuildWorker(BuildWorkerState.installed);
      final container = await pumpApp(
        tester,
        gateway: gateway,
        web: true,
        location: '/chat',
        overrides: [
          _clock,
          webPageProvider.overrideWithValue(page),
          shellWorkerProvider.overrideWithValue(
            FakeShellWorker(found: FakeShellRegistration()..waiting = worker),
          ),
        ],
      );
      expect(find.byKey(const Key('upgrade-reload')), findsNothing);

      upgraded = true;
      gateway.capabilities = capabilitiesJson(apiVersion: 3);
      gateway.connectError = const EventSocketRefused(426, 'upgrade');
      gateway.socket('/api/hints')!.serverClose(1001);
      await tester.pump(const Duration(seconds: 30));
      await tester.pumpAndSettle();
      expect(
        container.read(connectionProvider).phase,
        ConnectionPhase.upgradeRequired,
      );
      expect(
        find.textContaining(
          'Reload it to get the version your Gateway serves.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('upgrade-reload')));
      await tester.pump();
      expect(worker.takeOvers, 1);
      expect(page.reloads, 0);
      worker.state = BuildWorkerState.activated;
      await tester.pump();
      expect(page.reloads, 1);
    });

    appTest('the Web build reloads', (tester) async {
      final page = FakeWebPage();
      final gateway = _gateway(updatesJson())
        ..capabilities = capabilitiesJson(apiVersion: 3);
      await pumpApp(
        tester,
        gateway: gateway,
        web: true,
        overrides: [_clock, webPageProvider.overrideWithValue(page)],
      );
      await tester.tap(find.byKey(const Key('upgrade-reload')));
      expect(page.reloads, 1);
    });

    appTest('the Web build waits for the new build before it reloads', (
      tester,
    ) async {
      final page = FakeWebPage();
      final worker = FakeBuildWorker(BuildWorkerState.installed);
      final gateway = _gateway(updatesJson())
        ..capabilities = capabilitiesJson(apiVersion: 3);
      await pumpApp(
        tester,
        gateway: gateway,
        web: true,
        overrides: [
          _clock,
          webPageProvider.overrideWithValue(page),
          shellWorkerProvider.overrideWithValue(
            FakeShellWorker(found: FakeShellRegistration()..waiting = worker),
          ),
        ],
      );
      final button = find.byKey(const Key('upgrade-reload'));
      await tester.tap(button);
      await tester.pump();
      expect(find.text('Getting the new version\u2026'), findsOneWidget);
      expect(page.reloads, 0);
      await tester.tap(button);
      await tester.pump();
      expect(worker.takeOvers, 1);

      await tester.pump(takeOverTimeLimit);
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Close every tab of this app'),
        findsOneWidget,
      );
      await tester.tap(button);
      await tester.pump();
      worker.state = BuildWorkerState.activated;
      await tester.pump();
      expect(page.reloads, 1);
    });
  });
}
