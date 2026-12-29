/// The app updates itself on Android (P70, plans/updates.md "After M10, before
/// 0.11.0"; P71): which release and asset the Gateway's report offers this app,
/// and the download and the hand-over to Android's package installer. The macOS
/// app takes its release by the same rules and only links it (P74).
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:pirc_client/pirc_client.dart';

import '../build_variant.dart';
import '../connection/connection.dart';
import '../platform/app_installer.dart';
import 'apk_download.dart';
import 'apk_store.dart';
import 'updates.dart';

/// The platform of the APK asset in a release file. Since P70 it means
/// `arm64-v8a`.
const androidAssetPlatform = 'android';

/// The platform of the macOS app's zip in a release file.
const macosAssetPlatform = 'macos-app';

/// A release with a newer build of this app: the release the Gateway reported,
/// and the one asset for this app its release file lists, the APK or the macOS
/// zip.
@immutable
class AppUpdate {
  const AppUpdate({
    required this.version,
    required this.tag,
    required this.asset,
    required this.publishedAt,
    required this.waitHours,
    required this.prerelease,
  });

  final ReleaseVersion version;
  final String tag;
  final ReleaseAsset asset;
  final bool prerelease;

  /// GitHub's `published_at`.
  final DateTime publishedAt;

  /// The waiting period before an update is offered as ready: the offer's own
  /// (24 hours for a security fix), else the usual [waitHours].
  final int waitHours;

  /// When the waiting period ends.
  DateTime get readyAt => publishedAt.add(Duration(hours: waitHours));

  /// The waiting period is over at [now].
  bool ready(DateTime now) => !now.isBefore(readyAt);
}

/// The release the app takes (P71): the newest release in the Gateway's
/// report whose release file has the API version this Gateway serves, that is
/// newer than [installed], with one asset of [platform] (the APK unless said
/// otherwise). It may be newer than the Gateway
/// itself (an app-only patch release), or the Gateway's own version when the
/// app is older. A release with another API version is never taken: the app
/// and that release would not work with this Gateway.
///
/// Everything the app already shows about updates holds here too: a version
/// the index withdrew or does not list is never taken, a pre-release only
/// while the Gateway's **Also offer pre-releases** is on ([releaseUrl]), and
/// the release file must agree with the index entry and GitHub's answer
/// ([checkConsistency], as the Gateway checks an offer). Whether the check is
/// recent enough to install from ([UpdateCheck.installAllowed]) and the
/// waiting period ([AppUpdate.ready]) are for the caller to show.
AppUpdate? appUpdateFor(
  UpdatesReport? report, {
  required ReleaseVersion installed,
  String platform = androidAssetPlatform,
}) {
  final index = report?.index?.index;
  final gatewayApi = report?.gateway.apiVersion;
  if (report == null || index == null || gatewayApi == null) return null;
  final entries = [
    for (final entry in index.releases)
      if (entry.version.compareTo(installed) > 0) entry,
  ]..sort((a, b) => b.version.compareTo(a.version));
  for (final entry in entries) {
    if (releaseUrl(report, entry.version) == null) continue;
    final file = report.releaseFiles[entry.tag];
    final github = report.releaseGithub[entry.tag];
    if (file == null || github == null) continue;
    if (checkConsistency(
          entry,
          ReleaseFacts(tag: entry.tag, file: file, github: github),
        ) !=
        null) {
      continue;
    }
    if (file.apiVersion != gatewayApi) continue;
    final assets = [
      for (final asset in file.assets)
        if (asset.platform == platform) asset,
    ];
    // Exactly one; an APK needs a name and size this app accepts, as it
    // downloads and installs it itself.
    if (assets.length != 1) continue;
    final asset = assets.single;
    if (platform == androidAssetPlatform &&
        (!isApkName(asset.name) ||
            asset.size <= 0 ||
            asset.size > maxApkBytes)) {
      continue;
    }
    final offer = report.offers.where((offer) => offer.tag == entry.tag);
    return AppUpdate(
      version: entry.version,
      tag: entry.tag,
      asset: asset,
      publishedAt: github.publishedAt,
      waitHours: _appWaitHours(
        report,
        entry,
        installed,
        offer.isEmpty ? waitHours : offer.first.waitHours,
      ),
      prerelease: entry.prerelease,
    );
  }
  return null;
}

/// The app's wait for [entry]: [usual], shortened when it fixes a security
/// advisory that reaches this install. The Gateway's offer does not count
/// the app, and there is none once the Gateway runs the release itself.
int _appWaitHours(
  UpdatesReport report,
  ReleaseEntry entry,
  ReleaseVersion installed,
  int usual,
) {
  const components = [
    ReleaseComponent.gateway,
    ReleaseComponent.node,
    ReleaseComponent.chat,
    ReleaseComponent.appAndroid,
    ReleaseComponent.appMacos,
  ];
  final index = report.index!.index;
  final fixes = matchingAdvisories(index, components, installed).any(
    (advisory) =>
        advisory.kind == AdvisoryKind.security &&
        advisory.fixedIn != null &&
        entry.version.compareTo(advisory.fixedIn!) >= 0 &&
        !advisory.affected.any((range) => range.contains(entry.version)),
  );
  return fixes && usual > securityWaitHours ? securityWaitHours : usual;
}

/// Whether this app can install its own update: Android, not Web, and the
/// standard build. The release ships the standard APK only (until M14), and
/// Android installs it over an app of the same package alone.
final appUpdateSupportedProvider = Provider<bool>(
  (ref) =>
      !ref.watch(isWebProvider) &&
      defaultTargetPlatform == TargetPlatform.android &&
      ref.watch(buildVariantProvider) == BuildVariant.standard &&
      ref.watch(appInstallerProvider) != null,
);

/// The update to offer in **About and updates**; null where this app cannot
/// install one or no release qualifies.
final appUpdateProvider = Provider<AppUpdate?>((ref) {
  if (!ref.watch(appUpdateSupportedProvider)) return null;
  return appUpdateFor(
    ref.watch(updatesProvider).value,
    installed: appReleaseVersion,
  );
});

/// The newer release of the macOS app; null on the other platforms. macOS has
/// no in-app update (P74): About names the version and links its release, also
/// once the Gateway has it and offers itself nothing.
final macosReleaseProvider = Provider<AppUpdate?>((ref) {
  if (ref.watch(isWebProvider) ||
      defaultTargetPlatform != TargetPlatform.macOS) {
    return null;
  }
  return appUpdateFor(
    ref.watch(updatesProvider).value,
    installed: appReleaseVersion,
    platform: macosAssetPlatform,
  );
});

/// Makes the HTTP client of one download. Not the Gateway's client: it
/// carries no token and talks to GitHub only.
final apkHttpClientProvider = Provider<http.Client Function()>(
  (ref) => http.Client.new,
);

final apkDownloaderProvider = Provider<ApkDownloader>(
  (ref) => ApkDownloader(ref.watch(apkHttpClientProvider)),
);

enum AppUpdatePhase {
  idle,

  /// "Install unknown apps" is off for pirc; the system setting is the next
  /// step, and the update goes on when the user is back.
  needsPermission,
  downloading,

  /// Handed to the installer; the system dialog is up or Android is
  /// installing.
  installing,
  failed,
}

/// Why an update failed.
enum AppUpdateProblem {
  network,
  http,
  tooLarge,
  mismatch,
  foreignHost,
  storage,
  invalid,
  signature,
  incompatible,
  failed,
}

@immutable
class AppUpdateState {
  const AppUpdateState({
    this.phase = AppUpdatePhase.idle,
    this.update,
    this.received = 0,
    this.problem,
  });

  final AppUpdatePhase phase;
  final AppUpdate? update;

  /// Bytes downloaded so far.
  final int received;
  final AppUpdateProblem? problem;

  /// A download or an install is going on.
  bool get working =>
      phase == AppUpdatePhase.downloading || phase == AppUpdatePhase.installing;

  /// 0 to 1 while downloading.
  double get progress {
    final size = update?.asset.size ?? 0;
    return size <= 0 ? 0 : (received / size).clamp(0, 1).toDouble();
  }
}

/// The download and install of one update. Everything the user sees about it
/// is [AppUpdateState].
final appUpdateControllerProvider =
    NotifierProvider<AppUpdateController, AppUpdateState>(
      AppUpdateController.new,
    );

class AppUpdateController extends Notifier<AppUpdateState> {
  ApkCancel? _cancel;

  @override
  AppUpdateState build() {
    final subscription = ref
        .watch(appInstallerProvider)
        ?.status
        .listen(_installerAnswered);
    ref.onDispose(() {
      unawaited(subscription?.cancel());
      _cancel?.cancel();
    });
    return const AppUpdateState();
  }

  /// Downloads [update], checks it against its release file and hands it to
  /// the installer. Does nothing while another run is going.
  Future<void> start(AppUpdate update) async {
    final installer = ref.read(appInstallerProvider);
    if (installer == null || state.working) return;
    state = AppUpdateState(phase: AppUpdatePhase.downloading, update: update);
    try {
      if (!await installer.canInstall()) {
        _set(
          AppUpdateState(phase: AppUpdatePhase.needsPermission, update: update),
        );
        return;
      }
    } on Exception {
      _fail(update, AppUpdateProblem.failed);
      return;
    }
    await _download(installer, update);
  }

  /// Opens the system setting that allows installing apps from pirc.
  Future<void> openInstallSettings() async {
    try {
      await ref.read(appInstallerProvider)?.openInstallSettings();
    } on Exception {
      // Nothing to open; the user sets it from the system settings.
    }
  }

  /// How long after a return an install the user confirmed gets to replace
  /// the app, before it is taken to have been left.
  static const installerSettle = Duration(seconds: 3);

  /// The user is back in the app. From the system setting: goes on when it is
  /// allowed. From Android's confirmation, or a download that ended while
  /// away: when the installer does nothing, **Install** is offered again, as
  /// no answer may ever come.
  Future<void> returned() async {
    final installer = ref.read(appInstallerProvider);
    final update = state.update;
    if (installer == null || update == null) return;
    if (state.phase == AppUpdatePhase.installing) {
      await Future<void>.delayed(installerSettle);
      try {
        if (!ref.mounted || await installer.installing()) return;
      } on Exception {
        return;
      }
      if (ref.mounted &&
          state.phase == AppUpdatePhase.installing &&
          identical(state.update, update)) {
        state = const AppUpdateState();
      }
      return;
    }
    if (state.phase != AppUpdatePhase.needsPermission) return;
    try {
      if (!await installer.canInstall() || !ref.mounted) return;
    } on Exception {
      return;
    }
    if (state.phase == AppUpdatePhase.needsPermission) {
      state = AppUpdateState(phase: AppUpdatePhase.downloading, update: update);
      await _download(installer, update);
    }
  }

  /// Stops a download and deletes what it wrote.
  void cancel() => _cancel?.cancel();

  /// Back to the offer, after a failure or a refused permission.
  void dismiss() {
    if (!state.working) state = const AppUpdateState();
  }

  Future<void> _download(AppInstaller installer, AppUpdate update) async {
    final cancel = _cancel = ApkCancel();
    ApkSink? sink;
    var lastPercent = -1;
    try {
      final directory = await installer.directory();
      sink = await ref.read(apkStoreProvider)(directory, update.asset.name);
      await ref
          .read(apkDownloaderProvider)
          .download(
            tag: update.tag,
            name: update.asset.name,
            size: update.asset.size,
            sha256: update.asset.sha256,
            sink: sink,
            cancel: cancel,
            onProgress: (received) {
              final percent = received * 100 ~/ update.asset.size;
              if (percent == lastPercent || !ref.mounted) return;
              lastPercent = percent;
              state = AppUpdateState(
                phase: AppUpdatePhase.downloading,
                update: update,
                received: received,
              );
            },
          );
      // The file is whole and its size and SHA-256 are the release's. Only
      // now does the installer get it.
      _set(AppUpdateState(phase: AppUpdatePhase.installing, update: update));
      await installer.install(sink.path);
    } on ApkDownloadException catch (error) {
      if (error.failure == ApkFailure.cancelled) {
        _set(const AppUpdateState());
      } else {
        _fail(update, _problem(error.failure));
      }
    } on AppInstallFailure catch (error) {
      if (error.code == AppInstallError.notAllowed) {
        _set(
          AppUpdateState(phase: AppUpdatePhase.needsPermission, update: update),
        );
      } else {
        _fail(update, AppUpdateProblem.failed);
      }
    } on Exception {
      _fail(update, AppUpdateProblem.storage);
    } finally {
      _cancel = null;
      // Kotlin deleted it already after a hand-over; this covers every
      // other way out.
      await sink?.discard();
    }
  }

  void _installerAnswered(InstallOutcome outcome) {
    final update = state.update;
    if (update == null || state.phase != AppUpdatePhase.installing) return;
    switch (outcome) {
      case InstallOutcome.confirm:
        break;
      case InstallOutcome.success || InstallOutcome.cancelled:
        _set(const AppUpdateState());
      case InstallOutcome.signature:
        _fail(update, AppUpdateProblem.signature);
      case InstallOutcome.incompatible:
        _fail(update, AppUpdateProblem.incompatible);
      case InstallOutcome.storage:
        _fail(update, AppUpdateProblem.storage);
      case InstallOutcome.failed:
        _fail(update, AppUpdateProblem.failed);
    }
  }

  void _set(AppUpdateState next) {
    if (ref.mounted) state = next;
  }

  void _fail(AppUpdate update, AppUpdateProblem problem) => _set(
    AppUpdateState(
      phase: AppUpdatePhase.failed,
      update: update,
      problem: problem,
    ),
  );

  static AppUpdateProblem _problem(ApkFailure failure) => switch (failure) {
    ApkFailure.invalid => AppUpdateProblem.invalid,
    ApkFailure.foreignHost => AppUpdateProblem.foreignHost,
    ApkFailure.tooManyRedirects || ApkFailure.http => AppUpdateProblem.http,
    ApkFailure.tooLarge => AppUpdateProblem.tooLarge,
    ApkFailure.mismatch => AppUpdateProblem.mismatch,
    ApkFailure.network => AppUpdateProblem.network,
    ApkFailure.storage => AppUpdateProblem.storage,
    ApkFailure.cancelled => AppUpdateProblem.failed,
  };
}
