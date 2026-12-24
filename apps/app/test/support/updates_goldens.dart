import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/platform/shell_worker.dart';
import 'package:pirc_app/src/platform/web_page.dart';
import 'package:pirc_app/src/settings/settings_widgets.dart' show appVersion;

import 'chat_fixtures.dart';
import 'fonts.dart';
import 'harness.dart';
import 'updates_fixture.dart';

FakeGateway _withUpdates(FakeGateway gateway, {String? gatewayVersion}) {
  gateway.json['GET /api/updates'] = (_) => updatesJson(
    gatewayVersion: gatewayVersion ?? appVersion,
    advisories: [
      advisoryJson('PIRC-1', components: ['gateway', 'node']),
    ],
  );
  return gateway;
}

/// plans/updates.md step 2: the About page, the banner on the Chat tab and
/// the 426 page, at the four golden widths, in [language]. [textFont] is
/// the default family ([loadGoldenFonts]).
void updatesGoldens(String language, {String? textFont}) {
  final screens = <String, (String?, FakeGateway Function())>{
    'updates_about': ('/settings/about', () => _withUpdates(FakeGateway())),
    'updates_banner': ('/chat', () => _withUpdates(ChatFixture().install())),
    'updates_upgrade': (
      null,
      () =>
          // A newer Gateway on a listed stable release, so the page names it
          // and links its release whatever version the app itself is.
          _withUpdates(FakeGateway(), gatewayVersion: '0.12.2')
            ..capabilities = capabilitiesJson(apiVersion: 3),
    ),
  };
  for (final MapEntry(key: name, value: (location, gateway))
      in screens.entries) {
    for (final width in goldenWidths) {
      appTest('$name ${width.toInt()} $language', (tester) async {
        await tester.runAsync(
          () => textFont == null
              ? loadGoldenFonts()
              : loadGoldenFonts(textFont: textFont),
        );
        await pumpApp(
          tester,
          gateway: gateway(),
          saved: Saved(
            prefs: {
              PrefKeys.gatewayUrl: 'https://gateway.test/',
              PrefKeys.language: language,
            },
          ),
          width: width,
          height: goldenHeight(width),
          location: location,
          overrides: [clockProvider.overrideWithValue(() => updatesNow)],
          reduceMotion: true,
        );
        await tester.pumpAndSettle();
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/${name}_${width.toInt()}_$language.png'),
        );
      });
    }
  }
}

/// The About page of the macOS app once the Gateway runs a release the app
/// does not have yet: the row that names it and links its page (M11 step 13),
/// at phone and desktop width, light and dark.
void macReleaseGoldens(String language, {String? textFont}) {
  for (final width in [375.0, 1300.0]) {
    for (final dark in [false, true]) {
      final name =
          'updates_about_mac_${width.toInt()}_$language'
          '${dark ? '_dark' : ''}';
      appTest(
        name.replaceAll('_', ' '),
        (tester) async {
          await tester.runAsync(
            () => textFont == null
                ? loadGoldenFonts()
                : loadGoldenFonts(textFont: textFont),
          );
          tester.platformDispatcher.platformBrightnessTestValue = dark
              ? Brightness.dark
              : Brightness.light;
          addTearDown(
            tester.platformDispatcher.clearPlatformBrightnessTestValue,
          );
          final gateway = FakeGateway();
          gateway.json['GET /api/updates'] = (_) => updatesJson(
            offers: false,
            gatewayVersion: '0.12.2',
            releases: [
              releaseFileJson(
                assets: [
                  apkAssetJson(
                    const [0],
                    name: 'pirc-app-v0.12.2-macos-arm64.zip',
                    platform: 'macos-app',
                  ),
                ],
              ),
            ],
          );
          await pumpApp(
            tester,
            gateway: gateway,
            saved: Saved(
              prefs: {
                PrefKeys.gatewayUrl: 'https://gateway.test/',
                PrefKeys.language: language,
              },
            ),
            width: width,
            height: goldenHeight(width),
            location: '/settings/about',
            overrides: [clockProvider.overrideWithValue(() => updatesNow)],
            reduceMotion: true,
          );
          await tester.pumpAndSettle();
          await expectLater(
            find.byType(MaterialApp),
            matchesGoldenFile('goldens/$name.png'),
          );
        },
        variant: TargetPlatformVariant.only(TargetPlatform.macOS),
      );
    }
  }
}

/// Reload of the Web build at phone width: the "too old" page while the new
/// build comes and after it failed, and the banner after it failed.
void reloadGoldens(String language, {required bool dark, String? textFont}) {
  const width = 375.0;
  for (final (name, banner, fails) in [
    ('reload_upgrade_working', false, false),
    ('reload_upgrade_failed', false, true),
    ('reload_banner_failed', true, true),
  ]) {
    appTest('$name $language', (tester) async {
      await tester.runAsync(
        () => textFont == null
            ? loadGoldenFonts()
            : loadGoldenFonts(textFont: textFont),
      );
      tester.platformDispatcher.platformBrightnessTestValue = dark
          ? Brightness.dark
          : Brightness.light;
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      final worker = FakeBuildWorker();
      final registration = FakeShellRegistration()..installing = worker;
      final gateway = banner
          ? (ChatFixture().install()
              ..json['GET /api/updates'] = (_) => updatesJson(
                gatewayVersion: appVersion,
                advisories: [
                  advisoryJson('PIRC-1', components: ['app-web']),
                ],
              ))
          : (_withUpdates(FakeGateway(), gatewayVersion: '0.12.2')
              ..capabilities = capabilitiesJson(apiVersion: 3));
      await pumpApp(
        tester,
        gateway: gateway,
        saved: Saved(
          prefs: {
            PrefKeys.gatewayUrl: 'https://gateway.test/',
            PrefKeys.language: language,
          },
        ),
        width: width,
        height: goldenHeight(width),
        location: banner ? '/chat' : null,
        web: true,
        overrides: [
          clockProvider.overrideWithValue(() => updatesNow),
          webPageProvider.overrideWithValue(FakeWebPage()),
          shellWorkerProvider.overrideWithValue(
            FakeShellWorker(found: registration),
          ),
        ],
        reduceMotion: true,
      );
      await tester.tap(
        find.byKey(Key(banner ? 'update-banner-reload' : 'upgrade-reload')),
      );
      await tester.pump();
      if (fails) {
        registration.installing = null;
        worker.state = BuildWorkerState.redundant;
      }
      await tester.pumpAndSettle();
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile(
          'goldens/updates_${name}_${width.toInt()}_$language'
          '${dark ? '_dark' : ''}.png',
        ),
      );
      // Let the abandoned wait and its timer end.
      await tester.pump(const Duration(minutes: 7));
    });
  }
}

/// Security advisories and their label, at phone and desktop width, light and
/// dark: **Known problems**, where a bug and a long title stand beside them,
/// and the update sheet's line of what the release fixes.
void securityGoldens(String language, {String? textFont}) {
  const id = 'upd_0123456789abcdef0123456789abcdef';
  final chinese = language == 'zh-TW';
  final report = updatesJson(
    gatewayVersion: appVersion,
    installKind: 'docker',
    advisories: [
      advisoryJson('PIRC-1'),
      advisoryJson('PIRC-2', severity: 'medium', kind: 'bug')
        ..['title'] = {'en': 'A schedule can run twice', 'zh-TW': '排程可能執行兩次'}
        ..['summary'] = {
          'en': 'After a restart, a due schedule can start again.',
          'zh-TW': '重新啟動後，到期的排程可能再執行一次。',
        },
      advisoryJson('PIRC-3', severity: 'low')
        ..['title'] = {
          'en': 'A removed device can keep reading conversations for a while',
          'zh-TW': '已移除的裝置在一段時間內可能仍然讀得到對話內容',
        }
        ..['summary'] = {
          'en': 'Removing a device does not end its open connections at once.',
          'zh-TW': '移除裝置不會立即結束它已開啟的連線。',
        },
    ],
  );
  final plan = {
    'plan': {
      'format': 1,
      'id': id,
      'action': 'update',
      'consent': 'bound_grant',
      'install': {'kind': 'compose', 'project': 'pirc', 'dir': '/srv/pirc'},
      'fromVersion': appVersion,
      'toVersion': '0.12.2',
      'release': {'tag': 'v0.12.2', 'publishedAt': '2026-12-20T07:00:00Z'},
      'changes': <Object?>[],
      'createdAt': '2026-12-20T11:58:00Z',
    },
    'digest': 'ab' * 32,
    'state': 'ready',
    'updatedAt': '2026-12-20T11:59:00Z',
    'note': '',
    'waitingUntil': '2026-12-21T07:00:00Z',
    'expiresAt': '2026-12-20T12:19:00Z',
    'consent': null,
    'drain': null,
    'summary': 'Update pirc from $appVersion to 0.12.2.\nPlan $id',
  };
  for (final (name, sheet) in [('advisories', false), ('sheet', true)]) {
    for (final width in [375.0, 1300.0]) {
      for (final dark in [false, true]) {
        // The sheet is kept as the reload images are: English light, Chinese
        // dark.
        if (sheet && dark != chinese) continue;
        appTest('security_$name ${width.toInt()} $language'
            '${dark ? ' dark' : ''}', (tester) async {
          await tester.runAsync(
            () => textFont == null
                ? loadGoldenFonts()
                : loadGoldenFonts(textFont: textFont),
          );
          tester.platformDispatcher.platformBrightnessTestValue = dark
              ? Brightness.dark
              : Brightness.light;
          addTearDown(
            tester.platformDispatcher.clearPlatformBrightnessTestValue,
          );
          final capabilities = capabilitiesJson();
          (capabilities['features']! as Map<String, Object?>)['updatePlan'] = {
            'supported': true,
            'enabled': sheet,
            'version': 1,
          };
          final gateway = FakeGateway(capabilities: capabilities);
          gateway.json['GET /api/updates'] = (_) => report;
          gateway.json['GET /api/updates/plan'] = (_) => {
            'available': true,
            'updaterVersion': '0.11.0',
            'active': plan,
            'last': null,
            'draining': false,
          };
          await pumpApp(
            tester,
            gateway: gateway,
            saved: Saved(
              prefs: {
                PrefKeys.gatewayUrl: 'https://gateway.test/',
                PrefKeys.language: language,
              },
            ),
            width: width,
            height: goldenHeight(width),
            location: '/settings/about',
            overrides: [clockProvider.overrideWithValue(() => updatesNow)],
            reduceMotion: true,
          );
          await tester.pumpAndSettle();
          final target = sheet
              ? find.byKey(const Key('update-plan-review'))
              : find.text(chinese ? '已知問題' : 'Known problems');
          await tester.scrollUntilVisible(
            target,
            200,
            scrollable: find.byType(Scrollable).first,
          );
          await Scrollable.ensureVisible(tester.element(target));
          if (sheet) {
            await tester.pumpAndSettle();
            await tester.tap(target);
          }
          await tester.pumpAndSettle();
          await expectLater(
            find.byType(MaterialApp),
            matchesGoldenFile(
              'goldens/updates_security_${name}_${width.toInt()}_$language'
              '${dark ? '_dark' : ''}.png',
            ),
          );
        });
      }
    }
  }
}
