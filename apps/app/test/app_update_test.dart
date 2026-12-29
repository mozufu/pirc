// P70: the app installs its own update. Which release it takes, the download
// and hand-over, and what About and updates shows at each step.
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pirc_app/src/build_variant.dart';
import 'package:pirc_app/src/connection/connection.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/platform/app_installer.dart';
import 'package:pirc_app/src/platform/links.dart';
import 'package:pirc_app/src/settings/settings_widgets.dart' show appVersion;
import 'package:pirc_app/src/updates/apk_download.dart';
import 'package:pirc_app/src/updates/apk_store.dart';
import 'package:pirc_app/src/updates/app_update.dart';
import 'package:pirc_app/src/updates/updates.dart' show appReleaseVersion;
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/apk_fixture.dart';
import 'support/harness.dart';
import 'support/updates_fixture.dart';

final _installed = appReleaseVersion;

final _apk = testApk(40000);

UpdatesReport _report({
  List<Map<String, Object?>>? assets,
  Map<String, Object?> Function(Map<String, Object?> file)? file,
  void Function(Map<String, Object?> json)? edit,
  String latestStatus = 'supported',
  String freshness = 'current',
}) {
  final releaseFile = releaseFileJson(assets: assets ?? [apkAssetJson(_apk)]);
  final json = updatesJson(
    releases: [if (file == null) releaseFile else file(releaseFile)],
    latestStatus: latestStatus,
    freshness: freshness,
  );
  edit?.call(json);
  // A pre-release has a pre-release version.
  final offers = json['offers']! as List;
  final prerelease = offers.isEmpty
      ? null
      : (offers.first as Map)['prerelease'];
  return UpdatesReport.fromJson(
    prerelease == true
        ? jsonDecode(jsonEncode(json).replaceAll('0.12.2', '0.12.3-rc.1'))
        : json,
  );
}

/// What the Gateway reported, with a pre-release flag set in the index
/// and the offer.
void _prerelease(Map<String, Object?> json, {required bool offered}) {
  final index = json['index']! as Map<String, Object?>;
  for (final entry in (index['releases']! as List).cast<Map>()) {
    if (entry['version'] == '0.12.2') entry['prerelease'] = true;
  }
  for (final offer in (json['offers']! as List).cast<Map>()) {
    offer['prerelease'] = true;
  }
  for (final release in (json['releases']! as List).cast<Map>()) {
    (release['github']! as Map)['prerelease'] = true;
  }
  (json['settings']! as Map<String, Object?>)['alsoOfferPrereleases'] = offered;
}

/// A server that answers the one download with [body].
class _Download {
  _Download(this.body, {this.status = 200});

  final Stream<List<int>> body;
  final int status;
  final requests = <http.BaseRequest>[];

  http.Client client() => MockClient.streaming((request, _) async {
    requests.add(request);
    return http.StreamedResponse(body, status);
  });
}

void main() {
  group('which release the app takes', () {
    test('the offered release with an APK, newer than the app', () {
      final update = appUpdateFor(_report(), installed: _installed)!;
      expect(update.version.text, '0.12.2');
      expect(update.tag, 'v0.12.2');
      expect(update.asset.name, 'pirc-0.12.2-beta.apk');
      expect(update.asset.size, _apk.length);
      // 24 hours after GitHub's published_at, the offer's own wait.
      expect(update.publishedAt, DateTime.utc(2026, 12, 19, 7, 40));
      expect(update.waitHours, 24);
      expect(update.ready(DateTime.utc(2026, 12, 20, 7, 39)), isFalse);
      expect(update.ready(DateTime.utc(2026, 12, 20, 7, 40)), isTrue);
    });

    test('nothing when the report is missing or the app is not older', () {
      expect(appUpdateFor(null, installed: _installed), isNull);
      for (final installed in ['0.12.2', '0.12.3', '1.0.0']) {
        expect(
          appUpdateFor(_report(), installed: ReleaseVersion.parse(installed)),
          isNull,
          reason: installed,
        );
      }
      // A pre-release is older than its release.
      expect(
        appUpdateFor(_report(), installed: ReleaseVersion.parse('0.12.2-rc.1')),
        isNotNull,
      );
    });

    test('never a withdrawn version', () {
      expect(
        appUpdateFor(_report(latestStatus: 'withdrawn'), installed: _installed),
        isNull,
      );
      expect(
        appUpdateFor(
          _report(latestStatus: 'deprecated'),
          installed: _installed,
        ),
        isNotNull,
      );
      // Not listed by the index at all.
      expect(
        appUpdateFor(
          _report(
            edit: (json) {
              final index = json['index']! as Map<String, Object?>;
              (index['releases']! as List).removeWhere(
                (entry) => (entry as Map)['version'] == '0.12.2',
              );
            },
          ),
          installed: _installed,
        ),
        isNull,
      );
    });

    test('a pre-release only while the Gateway offers pre-releases', () {
      expect(
        appUpdateFor(
          _report(edit: (json) => _prerelease(json, offered: false)),
          installed: _installed,
        ),
        isNull,
      );
      expect(
        appUpdateFor(
          _report(edit: (json) => _prerelease(json, offered: true)),
          installed: _installed,
        )?.version.text,
        '0.12.3-rc.1',
      );
    });

    test('exactly one APK, with a plain name and a usable size', () {
      final other = apkAssetJson(testApk(10), name: 'pirc-other.apk');
      for (final assets in <List<Map<String, Object?>>>[
        [],
        [apkAssetJson(_apk, platform: 'linux-x86_64')],
        [apkAssetJson(_apk), other],
        [apkAssetJson(_apk, name: 'pirc.zip')],
        [apkAssetJson(_apk, name: 'a b.apk')],
        [
          {...apkAssetJson(_apk), 'size': 0},
        ],
        [
          {...apkAssetJson(_apk), 'size': maxApkBytes + 1},
        ],
      ]) {
        expect(
          appUpdateFor(_report(assets: assets), installed: _installed),
          isNull,
          reason: '$assets',
        );
      }
    });

    test('never the macOS app, which every release has', () {
      final app = apkAssetJson(
        testApk(10),
        name: 'pirc-app-v0.12.2-macos-arm64.zip',
        platform: 'macos-app',
      );
      expect(
        appUpdateFor(_report(assets: [app]), installed: _installed),
        isNull,
      );
      // Listed first, it is still passed over for the APK.
      expect(
        appUpdateFor(
          _report(assets: [app, apkAssetJson(_apk)]),
          installed: _installed,
        )?.asset.name,
        'pirc-0.12.2-beta.apk',
      );
    });

    test('the release file must be the offer\'s own', () {
      for (final change in <String, Object?>{
        'tag': 'v0.12.3',
        'version': '0.12.3',
      }.entries) {
        final report = _report(
          file: (file) {
            (file['file']! as Map<String, Object?>)[change.key] = change.value;
            return file;
          },
        );
        expect(appUpdateFor(report, installed: _installed), isNull);
      }
    });

    test('the newest release that has an APK', () {
      // 0.12.3 (the newest, with no APK) and 0.12.2 (with one).
      final older = releaseFileJson(assets: [apkAssetJson(_apk)]);
      final newer =
          jsonDecode(jsonEncode(releaseFileJson())) as Map<String, Object?>;
      newer['tag'] = 'v0.12.3';
      (newer['file']! as Map<String, Object?>)
        ..['tag'] = 'v0.12.3'
        ..['version'] = '0.12.3'
        ..['url'] = 'https://github.com/mozufu/pirc/releases/tag/v0.12.3';
      final json = updatesJson(releases: [older, newer]);
      final offer = ((json['offers']! as List).first as Map)
          .cast<String, Object?>();
      json['offers'] = [
        {...offer, 'version': '0.12.3', 'tag': 'v0.12.3'},
        offer,
      ];
      final index = json['index']! as Map<String, Object?>;
      final releases = (index['releases']! as List)
          .cast<Map<String, Object?>>();
      index['releases'] = [
        ...releases,
        {...releases.last, 'version': '0.12.3', 'tag': 'v0.12.3'},
      ];
      final update = appUpdateFor(
        UpdatesReport.fromJson(json),
        installed: _installed,
      );
      expect(update?.version.text, '0.12.2');
    });
  });

  group('the release for the Gateway\'s API version (P71)', () {
    /// A report of a Gateway on [gateway] (API version [api]) that lists the
    /// releases of [versions] with the given API version and an APK.
    UpdatesReport report(
      String gateway,
      Map<String, int> versions, {
      int api = 2,
      bool offers = false,
    }) {
      final json = updatesJson(gatewayVersion: gateway, offers: offers);
      (json['gateway']! as Map<String, Object?>)['apiVersion'] = api;
      final index = json['index']! as Map<String, Object?>;
      final entries = <Map<String, Object?>>[
        (index['releases']! as List).cast<Map<String, Object?>>().first,
      ];
      final files = <Map<String, Object?>>[];
      for (final MapEntry(key: version, value: fileApi) in versions.entries) {
        entries.add({
          'version': version,
          'tag': 'v$version',
          'publishedAt': '2026-12-19T07:40:00Z',
          'status': 'supported',
          'prerelease': false,
          'summary': {'en': 'Version $version'},
        });
        final release =
            jsonDecode(
                  jsonEncode(
                    releaseFileJson(
                      apiVersion: fileApi,
                      assets: [
                        apkAssetJson(_apk, name: 'pirc-$version-beta.apk'),
                      ],
                    ),
                  ),
                )
                as Map<String, Object?>;
        release['tag'] = 'v$version';
        (release['file']! as Map<String, Object?>)
          ..['tag'] = 'v$version'
          ..['version'] = version
          ..['url'] = 'https://github.com/mozufu/pirc/releases/tag/v$version';
        files.add(release);
      }
      index['releases'] = entries;
      json['releases'] = files;
      return UpdatesReport.fromJson(json);
    }

    test(
      'an app older than its Gateway is offered the Gateway\'s own release',
      () {
        // The Gateway runs 0.12.2 and offers nothing; the app is on 0.11.0-dev.2.
        final update = appUpdateFor(
          report('0.12.2', {'0.12.2': 2}),
          installed: _installed,
        );
        expect(update?.version.text, '0.12.2');
        expect(update?.asset.name, 'pirc-0.12.2-beta.apk');
      },
    );

    test(
      'a release newer than the Gateway is taken when its API version is the Gateway\'s',
      () {
        // An app-only patch release: the Gateway need not install it.
        final report0 = report('0.12.2', {
          '0.12.2': 2,
          '0.12.3': 2,
        }, offers: true);
        expect(
          appUpdateFor(report0, installed: _installed)?.version.text,
          '0.12.3',
        );
        expect(
          appUpdateFor(
            report0,
            installed: ReleaseVersion.parse('0.12.2'),
          )?.version.text,
          '0.12.3',
        );
      },
    );

    test('a security fix for the app alone shortens its wait', () {
      for (final (advisory, hours) in [
        (advisoryJson('PIRC-1', components: ['app-android']), 24),
        // After the Gateway was updated no offer is left to say so.
        (advisoryJson('PIRC-1'), 24),
        (advisoryJson('PIRC-1', kind: null), 48),
      ]) {
        final update = appUpdateFor(
          _report(
            edit: (json) {
              (json['index']! as Map<String, Object?>)['advisories'] = [
                advisory,
              ];
              json['offers'] = <Object?>[];
            },
          ),
          installed: _installed,
        );
        expect(update?.waitHours, hours, reason: '$advisory');
      }
    });

    test('a release for another API version is never taken', () {
      // 0.13.0 speaks API 3; the Gateway serves API 2.
      final mixed = report('0.12.2', {'0.12.2': 2, '0.13.0': 3});
      expect(
        appUpdateFor(mixed, installed: _installed)?.version.text,
        '0.12.2',
      );
      expect(
        appUpdateFor(report('0.12.2', {'0.13.0': 3}), installed: _installed),
        isNull,
      );
      // And the other way: a Gateway on API 3 takes 0.13.0 only.
      expect(
        appUpdateFor(
          report('0.13.0', {'0.12.2': 2, '0.13.0': 3}, api: 3),
          installed: _installed,
        )?.version.text,
        '0.13.0',
      );
      // A Gateway that did not say its API version gives no answer.
      final json = updatesJson(
        releases: [
          releaseFileJson(assets: [apkAssetJson(_apk)]),
        ],
      );
      (json['gateway']! as Map<String, Object?>).remove('apiVersion');
      expect(
        appUpdateFor(UpdatesReport.fromJson(json), installed: _installed),
        isNull,
      );
    });

    test('the newest release is the app\'s own: nothing to install', () {
      final current = report('0.12.2', {'0.12.2': 2, '0.12.3': 2});
      expect(
        appUpdateFor(current, installed: ReleaseVersion.parse('0.12.3')),
        isNull,
      );
      expect(
        appUpdateFor(current, installed: ReleaseVersion.parse('0.13.0')),
        isNull,
      );
    });

    test('a release that disagrees with GitHub or the index is refused', () {
      final json = updatesJson(
        releases: [
          releaseFileJson(assets: [apkAssetJson(_apk)]),
        ],
      );
      final release = (json['releases']! as List).first as Map<String, Object?>;
      (release['github']! as Map<String, Object?>)['immutable'] = false;
      expect(
        appUpdateFor(UpdatesReport.fromJson(json), installed: _installed),
        isNull,
      );
      (release['github']! as Map<String, Object?>)
        ..['immutable'] = true
        ..['publishedAt'] = '2026-12-19T08:00:00Z';
      expect(
        appUpdateFor(UpdatesReport.fromJson(json), installed: _installed),
        isNull,
      );
    });
  });

  group('the update controller', () {
    late FakeAppInstaller installer;
    late MemorySink sink;
    late _Download download;
    late ProviderContainer container;

    AppUpdate update() => appUpdateFor(_report(), installed: _installed)!;

    AppUpdateController controller() =>
        container.read(appUpdateControllerProvider.notifier);

    AppUpdateState state() => container.read(appUpdateControllerProvider);

    void setUpContainer(Stream<List<int>> body, {int status = 200}) {
      installer = FakeAppInstaller();
      sink = MemorySink('/cache/updates/pirc-0.12.2-beta.apk');
      download = _Download(body, status: status);
      container = ProviderContainer(
        overrides: [
          appInstallerProvider.overrideWithValue(installer),
          apkStoreProvider.overrideWithValue((directory, name) async {
            expect(directory, '/cache/updates');
            expect(name, 'pirc-0.12.2-beta.apk');
            return sink;
          }),
          apkHttpClientProvider.overrideWithValue(download.client),
        ],
      );
      addTearDown(container.dispose);
    }

    test(
      'downloads, checks, hands over, then waits for the installer',
      () async {
        setUpContainer(Stream.value(_apk));
        container.listen(appUpdateControllerProvider, (_, _) {});
        await controller().start(update());
        expect(installer.installed, ['/cache/updates/pirc-0.12.2-beta.apk']);
        expect(state().phase, AppUpdatePhase.installing);
        expect(sink.bytes.takeBytes(), _apk);
        // Kotlin deleted it; the app's own copy of the handle is let go too.
        expect(sink.discarded, isTrue);
        expect(download.requests.single.url.host, 'github.com');
        installer.answer(InstallOutcome.confirm);
        await pumpEventQueue();
        expect(state().phase, AppUpdatePhase.installing);
        installer.answer(InstallOutcome.cancelled);
        await pumpEventQueue();
        expect(state().phase, AppUpdatePhase.idle);
      },
    );

    test('a file that does not match is deleted and never installed', () async {
      final wrong = Uint8List.fromList(_apk)..[5] ^= 1;
      setUpContainer(Stream.value(wrong));
      await controller().start(update());
      expect(installer.installed, isEmpty);
      expect(sink.discarded, isTrue);
      expect(state().phase, AppUpdatePhase.failed);
      expect(state().problem, AppUpdateProblem.mismatch);
      controller().dismiss();
      expect(state().phase, AppUpdatePhase.idle);
    });

    test('more bytes than the release lists is refused', () async {
      setUpContainer(Stream.value(Uint8List.fromList([..._apk, 1])));
      await controller().start(update());
      expect(installer.installed, isEmpty);
      expect(state().problem, AppUpdateProblem.tooLarge);
    });

    test('GitHub\'s error and a refused host name their problems', () async {
      setUpContainer(const Stream.empty(), status: 404);
      await controller().start(update());
      expect(state().problem, AppUpdateProblem.http);
      expect(installer.installed, isEmpty);
    });

    test('nothing is downloaded while installing is not allowed', () async {
      setUpContainer(Stream.value(_apk));
      container.listen(appUpdateControllerProvider, (_, _) {});
      installer.allowed = false;
      await controller().start(update());
      expect(state().phase, AppUpdatePhase.needsPermission);
      expect(download.requests, isEmpty);
      await controller().openInstallSettings();
      expect(installer.settingsOpened, 1);
      // Back without having allowed it: still waiting.
      await controller().returned();
      expect(state().phase, AppUpdatePhase.needsPermission);
      expect(download.requests, isEmpty);
      // Back after allowing it: the update goes on by itself.
      installer.allowed = true;
      await controller().returned();
      expect(installer.installed, hasLength(1));
      expect(state().phase, AppUpdatePhase.installing);
    });

    test(
      'Android turning the permission down after the download asks again',
      () async {
        setUpContainer(Stream.value(_apk));
        installer.installFails = AppInstallError.notAllowed;
        await controller().start(update());
        expect(state().phase, AppUpdatePhase.needsPermission);
        expect(sink.discarded, isTrue);
      },
    );

    test('the installer\'s refusals are told apart', () async {
      for (final (outcome, problem) in [
        (InstallOutcome.signature, AppUpdateProblem.signature),
        (InstallOutcome.incompatible, AppUpdateProblem.incompatible),
        (InstallOutcome.storage, AppUpdateProblem.storage),
        (InstallOutcome.failed, AppUpdateProblem.failed),
      ]) {
        setUpContainer(Stream.value(_apk));
        container.listen(appUpdateControllerProvider, (_, _) {});
        await controller().start(update());
        installer.answer(outcome);
        await pumpEventQueue();
        expect(state().phase, AppUpdatePhase.failed, reason: '$outcome');
        expect(state().problem, problem);
        container.dispose();
      }
    });

    test('an installer that cannot take the file is a failure', () async {
      setUpContainer(Stream.value(_apk));
      installer.installFails = AppInstallError.failed;
      await controller().start(update());
      expect(state().problem, AppUpdateProblem.failed);
    });

    test('cancelling ends the download and returns to the offer', () async {
      final body = StreamController<List<int>>();
      addTearDown(body.close);
      setUpContainer(body.stream);
      final started = controller().start(update());
      body.add(_apk.sublist(0, 1000));
      await pumpEventQueue();
      expect(state().phase, AppUpdatePhase.downloading);
      expect(state().received, greaterThan(0));
      // A second start while one runs does nothing.
      await controller().start(update());
      expect(download.requests, hasLength(1));
      controller().cancel();
      await started;
      expect(state().phase, AppUpdatePhase.idle);
      expect(sink.discarded, isTrue);
      expect(installer.installed, isEmpty);
    });
  });

  group('About and updates', () {
    late FakeAppInstaller installer;
    late MemorySink sink;

    List overrides(
      _Download? download, {
      bool supported = true,
      BuildVariant variant = BuildVariant.standard,
      DateTime? now,
    }) => [
      clockProvider.overrideWithValue(() => now ?? updatesNow),
      appUpdateSupportedProvider.overrideWithValue(supported),
      buildVariantProvider.overrideWithValue(variant),
      appInstallerProvider.overrideWithValue(installer),
      apkStoreProvider.overrideWithValue((directory, name) async => sink),
      if (download != null)
        apkHttpClientProvider.overrideWithValue(download.client),
    ];

    FakeGateway gateway({
      String freshness = 'current',
      int? size,
      List<Map<String, Object?>>? assets,
    }) {
      final gateway = FakeGateway();
      gateway.json['GET /api/updates'] = (_) => updatesJson(
        freshness: freshness,
        releases: [
          releaseFileJson(
            assets:
                assets ??
                [
                  {...apkAssetJson(_apk), 'size': ?size},
                ],
          ),
        ],
      );
      return gateway;
    }

    setUp(() {
      installer = FakeAppInstaller();
      sink = MemorySink('/cache/updates/pirc-0.12.2-beta.apk');
    });

    Finder key(String name) => find.byKey(Key(name));

    Future<void> tap(WidgetTester tester, String name) async {
      // Mid-screen, so that a shorter state of the same tile stays built.
      await Scrollable.ensureVisible(tester.element(key(name)), alignment: 0.5);
      await tester.pump();
      await tester.tap(key(name));
      await tester.pump();
    }

    appTest('offers Update the app, with the version and size', (tester) async {
      await pumpApp(
        tester,
        gateway: gateway(size: 37748736),
        location: '/settings/about',
        overrides: overrides(null),
      );
      expect(key('app-update'), findsOneWidget);
      expect(find.text('pirc 0.12.2 · 36.0 MB'), findsOneWidget);
      expect(find.text('Update the app'), findsOneWidget);
      // The manual steps for the Gateway stay.
      expect(key('updates-newest'), findsOneWidget);
    });

    appTest('is not there on Web, in the Tailscale build or without an APK', (
      tester,
    ) async {
      for (final run
          in <
            ({
              String why,
              bool web,
              bool supported,
              BuildVariant variant,
              bool apk,
            })
          >[
            (
              why: 'web',
              web: true,
              supported: true,
              variant: BuildVariant.standard,
              apk: true,
            ),
            (
              why: 'unsupported platform',
              web: false,
              supported: false,
              variant: BuildVariant.standard,
              apk: true,
            ),
            (
              why: 'no APK',
              web: false,
              supported: true,
              variant: BuildVariant.standard,
              apk: false,
            ),
          ]) {
        await pumpApp(
          tester,
          web: run.web,
          gateway: gateway(assets: run.apk ? null : const []),
          location: '/settings/about',
          overrides: overrides(
            null,
            supported: run.supported && !run.web,
            variant: run.variant,
          ),
        );
        expect(key('updates-newest'), findsOneWidget, reason: run.why);
        expect(key('app-update'), findsNothing, reason: run.why);
        await disposeApp(tester);
      }
    });

    test('the default is Android, the standard build, with an installer', () {
      bool supported({
        bool web = false,
        BuildVariant variant = BuildVariant.standard,
        AppInstaller? installer,
        bool noInstaller = false,
      }) {
        final container = ProviderContainer(
          overrides: [
            isWebProvider.overrideWithValue(web),
            buildVariantProvider.overrideWithValue(variant),
            appInstallerProvider.overrideWithValue(
              noInstaller ? null : FakeAppInstaller(),
            ),
          ],
        );
        addTearDown(container.dispose);
        return container.read(appUpdateSupportedProvider);
      }

      // flutter_test runs as Android.
      expect(supported(), isTrue);
      expect(supported(web: true), isFalse);
      expect(supported(variant: BuildVariant.tailscale), isFalse);
      expect(supported(noInstaller: true), isFalse);
    });

    appTest('waits for a fresh check', (tester) async {
      await pumpApp(
        tester,
        gateway: gateway(freshness: 'stale'),
        location: '/settings/about',
        overrides: overrides(null),
      );
      expect(key('app-update'), findsOneWidget);
      expect(
        find.textContaining('Check now, then update the app.'),
        findsOneWidget,
      );
      expect(
        tester.widget<FilledButton>(key('app-update-start')).onPressed,
        isNull,
      );
    });

    appTest(
      'downloads with progress, checks, hands over and waits for Android',
      (tester) async {
        final body = StreamController<List<int>>();
        addTearDown(() => unawaited(body.close()));
        final download = _Download(body.stream);
        await pumpApp(
          tester,
          gateway: gateway(),
          location: '/settings/about',
          overrides: overrides(download),
        );
        await tap(tester, 'app-update-start');
        await tester.pump();
        expect(key('app-update-downloading'), findsOneWidget);
        expect(find.text('Downloading pirc 0.12.2…'), findsOneWidget);
        body.add(_apk.sublist(0, _apk.length ~/ 2));
        await tester.pump();
        await tester.pump();
        expect(find.text('50%'), findsOneWidget);
        expect(
          tester
              .widget<LinearProgressIndicator>(key('app-update-progress'))
              .value,
          closeTo(0.5, 0.01),
        );
        expect(installer.installed, isEmpty);
        body.add(_apk.sublist(_apk.length ~/ 2));
        unawaited(body.close());
        await tester.pump();
        await tester.pump();
        expect(installer.installed, ['/cache/updates/pirc-0.12.2-beta.apk']);
        expect(key('app-update-installing'), findsOneWidget);
        expect(find.text('Installing…'), findsOneWidget);
        expect(
          find.descendant(
            of: key('app-update-installing'),
            matching: find.byType(PircProgress),
          ),
          findsOneWidget,
        );
        expect(find.byType(CircularProgressIndicator), findsNothing);
        // The user turns the system dialog down: the offer is back.
        installer.answer(InstallOutcome.cancelled);
        await tester.pump();
        await tester.pump();
        expect(key('app-update'), findsOneWidget);
      },
    );

    appTest('Cancel stops the download', (tester) async {
      final body = StreamController<List<int>>();
      addTearDown(() => unawaited(body.close()));
      final download = _Download(body.stream);
      await pumpApp(
        tester,
        gateway: gateway(),
        location: '/settings/about',
        overrides: overrides(download),
      );
      await tap(tester, 'app-update-start');
      body.add(_apk.sublist(0, 100));
      await tester.pump();
      await tap(tester, 'app-update-cancel');
      await tester.pump();
      await tester.pump();
      expect(key('app-update'), findsOneWidget);
      expect(key('app-update-downloading'), findsNothing);
      expect(sink.discarded, isTrue);
      expect(installer.installed, isEmpty);
    });

    appTest('a file that does not match is refused with a message', (
      tester,
    ) async {
      final wrong = Uint8List.fromList(_apk)..[0] ^= 1;
      await pumpApp(
        tester,
        gateway: gateway(),
        location: '/settings/about',
        overrides: overrides(_Download(Stream.value(wrong))),
      );
      await tap(tester, 'app-update-start');
      await tester.pump();
      await tester.pump();
      expect(key('app-update-failed'), findsOneWidget);
      expect(
        find.text(
          'The download does not match what the release lists, so it was deleted and not installed.',
        ),
        findsOneWidget,
      );
      expect(installer.installed, isEmpty);
      expect(sink.discarded, isTrue);
      await tap(tester, 'app-update-dismiss');
      expect(key('app-update'), findsOneWidget);
    });

    appTest('a different signing key says to uninstall first', (tester) async {
      await pumpApp(
        tester,
        gateway: gateway(),
        location: '/settings/about',
        overrides: overrides(_Download(Stream.value(_apk))),
      );
      await tap(tester, 'app-update-start');
      await tester.pump();
      await tester.pump();
      installer.answer(InstallOutcome.signature);
      await tester.pump();
      await tester.pump();
      expect(
        find.textContaining('signed with a different key'),
        findsOneWidget,
      );
      expect(find.textContaining('Uninstall pirc'), findsOneWidget);
      // Trying again cannot help.
      expect(key('app-update-retry'), findsNothing);
    });

    appTest('inside the waiting period it asks first, naming the age', (
      tester,
    ) async {
      final download = _Download(Stream.value(_apk));
      await pumpApp(
        tester,
        gateway: gateway(),
        location: '/settings/about',
        // 12 hours after publishing; the offer waits 24.
        overrides: overrides(download, now: DateTime.utc(2026, 12, 19, 19, 40)),
      );
      await tap(tester, 'app-update-start');
      await tester.pumpAndSettle();
      expect(key('app-update-confirm'), findsOneWidget);
      expect(find.textContaining('published 12 hours ago'), findsOneWidget);
      expect(
        find.textContaining('Its waiting period is 24 hours'),
        findsOneWidget,
      );
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(download.requests, isEmpty);
      expect(key('app-update'), findsOneWidget);
      await tap(tester, 'app-update-start');
      await tester.pumpAndSettle();
      await tester.tap(key('app-update-confirm-yes'));
      await tester.pump();
      await tester.pump();
      await tester.pump();
      expect(download.requests, hasLength(1));
      expect(installer.installed, hasLength(1));
    });

    appTest(
      'sends the user to the system setting and goes on when they are back',
      (tester) async {
        installer.allowed = false;
        final download = _Download(Stream.value(_apk));
        await pumpApp(
          tester,
          gateway: gateway(),
          location: '/settings/about',
          overrides: overrides(download),
        );
        await tap(tester, 'app-update-start');
        await tester.pump();
        expect(key('app-update-allow'), findsOneWidget);
        expect(find.text('Allow pirc to install apps'), findsOneWidget);
        expect(download.requests, isEmpty);
        await tap(tester, 'app-update-open-settings');
        expect(installer.settingsOpened, 1);
        // Away to the settings, back.
        installer.allowed = true;
        for (final state in [
          AppLifecycleState.inactive,
          AppLifecycleState.hidden,
          AppLifecycleState.paused,
          AppLifecycleState.hidden,
          AppLifecycleState.inactive,
          AppLifecycleState.resumed,
        ]) {
          tester.binding.handleAppLifecycleStateChanged(state);
        }
        await tester.pump();
        await tester.pump();
        await tester.pump();
        expect(download.requests, hasLength(1));
        expect(installer.installed, hasLength(1));
        expect(key('app-update-installing'), findsOneWidget);
      },
    );
  });

  group('after a confirmation that was left', () {
    test('Install is offered again unless the installer is at work', () async {
      final installer = FakeAppInstaller();
      final sink = MemorySink('/cache/updates/pirc-0.12.2-beta.apk');
      final download = _Download(Stream.value(_apk));
      final container = ProviderContainer(
        overrides: [
          appInstallerProvider.overrideWithValue(installer),
          apkStoreProvider.overrideWithValue((directory, name) async => sink),
          apkHttpClientProvider.overrideWithValue(download.client),
        ],
      );
      addTearDown(container.dispose);
      container.listen(appUpdateControllerProvider, (_, _) {});
      final controller = container.read(appUpdateControllerProvider.notifier);
      AppUpdatePhase phase() =>
          container.read(appUpdateControllerProvider).phase;
      await controller.start(appUpdateFor(_report(), installed: _installed)!);
      installer.answer(InstallOutcome.confirm);
      installer.stillInstalling = true;
      await controller.returned();
      expect(phase(), AppUpdatePhase.installing);
      installer.stillInstalling = false;
      await controller.returned();
      expect(phase(), AppUpdatePhase.idle);
    });
  });

  group('the macOS app', () {
    final asset = apkAssetJson(
      testApk(10),
      name: 'pirc-app-v0.12.2-macos-arm64.zip',
      platform: 'macos-app',
    );
    final page = Uri.parse(
      'https://github.com/mozufu/pirc/releases/tag/v0.12.2',
    );
    final mac = TargetPlatformVariant.only(TargetPlatform.macOS);

    /// A Gateway that already runs 0.12.2, so it offers itself nothing, or
    /// one still behind it that offers it.
    FakeGateway gateway({
      required bool updated,
      List<Map<String, Object?>>? assets,
    }) {
      final gateway = FakeGateway();
      gateway.json['GET /api/updates'] = (_) => updatesJson(
        offers: !updated,
        gatewayVersion: updated ? '0.12.2' : appVersion,
        releases: [
          releaseFileJson(assets: assets ?? [apkAssetJson(_apk), asset]),
        ],
      );
      return gateway;
    }

    Future<FakeAppLinks> open(
      WidgetTester tester,
      FakeGateway gateway, {
      bool web = false,
      DateTime? now,
    }) async {
      final links = FakeAppLinks();
      await pumpApp(
        tester,
        gateway: gateway,
        location: '/settings/about',
        web: web,
        links: links,
        overrides: [clockProvider.overrideWithValue(() => now ?? updatesNow)],
      );
      return links;
    }

    Future<void> tap(WidgetTester tester, Key key) async {
      await tester.ensureVisible(find.byKey(key));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(key));
      await tester.pumpAndSettle();
    }

    appTest('names the newer release and opens its page once the Gateway has '
        'it', (tester) async {
      final links = await open(tester, gateway(updated: true));
      // The Gateway offers itself nothing, so this is the only way there.
      expect(find.byKey(const Key('updates-newest')), findsNothing);
      expect(find.text('pirc 0.12.2 for this Mac'), findsOneWidget);
      expect(
        find.textContaining('replace the app in Applications.'),
        findsOneWidget,
      );
      expect(find.byKey(const Key('app-update')), findsNothing);
      await tap(tester, const Key('app-download-release'));
      expect(links.opened, [page]);
    }, variant: mac);

    appTest(
      'shows the new version and its page while the Gateway is behind',
      (tester) async {
        // Published on 2026-12-19 at 07:40, so it waits until a day later.
        final links = await open(
          tester,
          gateway(updated: false),
          now: DateTime.utc(2026, 12, 20, 6),
        );
        expect(find.text('pirc 0.12.2 is available'), findsOneWidget);
        expect(find.text('pirc 0.12.2 for this Mac'), findsOneWidget);
        // Inside the waiting period, the row says until when.
        expect(
          find.descendant(
            of: find.byKey(const Key('app-download')),
            matching: find.textContaining('Waiting period until'),
          ),
          findsOneWidget,
        );
        await tap(tester, const Key('updates-view-release'));
        await tap(tester, const Key('app-download-release'));
        expect(links.opened, [page, page]);
      },
      variant: mac,
    );

    appTest('says nothing of a waiting period once it is over', (tester) async {
      // With no offer left to say otherwise, the usual 48 hours.
      await open(
        tester,
        gateway(updated: true),
        now: updatesNow.add(const Duration(days: 2)),
      );
      final row = find.byKey(const Key('app-download'));
      expect(row, findsOneWidget);
      expect(
        find.descendant(
          of: row,
          matching: find.textContaining('Waiting period'),
        ),
        findsNothing,
      );
    }, variant: mac);

    appTest('has no such row for a release without the app', (tester) async {
      await open(tester, gateway(updated: true, assets: [apkAssetJson(_apk)]));
      expect(find.byKey(const Key('app-download')), findsNothing);
    }, variant: mac);

    appTest('has no such row on Android or on Web', (tester) async {
      await open(tester, gateway(updated: true));
      expect(find.byKey(const Key('app-download')), findsNothing);
      await disposeApp(tester);
      await open(tester, gateway(updated: true), web: true);
      expect(find.byKey(const Key('app-download')), findsNothing);
    });
  });
}
