/// The app updates itself on Android (P70, plans/updates.md "After M10, before
/// 0.11.0"): which release and asset the Gateway's report offers this app,
/// and the download and the hand-over to Android's package installer.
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

/// A release this app can install over itself: an offer the Gateway made, and
/// the one APK its release file lists.
@immutable
class AppUpdate {
  const AppUpdate({required this.offer, required this.asset});

  final UpdateOffer offer;
  final ReleaseAsset asset;

  ReleaseVersion get version => offer.version;
  String get tag => offer.tag;
}

/// The newest offered release that has an APK and is newer than [installed],
/// or null. Everything the app already shows about updates holds here too:
/// a version the index withdrew is never taken, a pre-release only while the
/// Gateway's **Also offer pre-releases** is on ([releaseUrl]), and the release
/// file must be the offer's own. Whether the check is recent enough to
/// install from ([UpdateCheck.installAllowed]) and the waiting period
/// ([UpdateOffer.ready]) are for the caller to show.
AppUpdate? appUpdateFor(
  UpdatesReport? report, {
  required ReleaseVersion installed,
}) {
  if (report == null) return null;
  // Newest first.
  for (final offer in report.offers) {
    if (offer.version.compareTo(installed) <= 0) continue;
    if (releaseUrl(report, offer.version) == null) continue;
    final file = report.releaseFiles[offer.tag];
    if (file == null ||
        file.tag != offer.tag ||
        file.version.compareTo(offer.version) != 0) {
      continue;
    }
    final assets = [
      for (final asset in file.assets)
        if (asset.platform == androidAssetPlatform) asset,
    ];
    // Exactly one APK, with a name and size this app accepts.
    if (assets.length != 1) continue;
    final asset = assets.single;
    if (!isApkName(asset.name) || asset.size <= 0 || asset.size > maxApkBytes) {
      continue;
    }
    return AppUpdate(offer: offer, asset: asset);
  }
  return null;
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

  /// The user is back from the system setting: goes on when it is allowed.
  Future<void> returned() async {
    final installer = ref.read(appInstallerProvider);
    final update = state.update;
    if (installer == null ||
        update == null ||
        state.phase != AppUpdatePhase.needsPermission) {
      return;
    }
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
