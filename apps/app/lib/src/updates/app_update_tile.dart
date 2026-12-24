import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_client/pirc_client.dart' show releasePageUrl;
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../format.dart';
import '../settings/settings_widgets.dart';
import 'app_update.dart';
import 'updates.dart';

/// This app's newer release in Settings → About and updates.
///
/// On Android it is **Update the app** (P70), shown while the Gateway's report
/// offers a release with an APK newer than this app: it downloads the APK from
/// the GitHub release, checks it against the release file and hands it to
/// Android's installer. On macOS it names the newer version and opens its
/// release page (P74). Nothing shows on Web or in the Tailscale build.
class AppUpdateTile extends ConsumerStatefulWidget {
  const AppUpdateTile({super.key});

  @override
  ConsumerState<AppUpdateTile> createState() => _AppUpdateTileState();
}

class _AppUpdateTileState extends ConsumerState<AppUpdateTile> {
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    // Back from the system's "Install unknown apps" setting.
    _lifecycle = AppLifecycleListener(
      onResume: () =>
          unawaited(ref.read(appUpdateControllerProvider.notifier).returned()),
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  /// "12.3 MB".
  static String _size(int bytes) =>
      '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';

  Future<void> _start(AppUpdate update) async {
    final l10n = AppLocalizations.of(context);
    final controller = ref.read(appUpdateControllerProvider.notifier);
    final now = ref.read(clockProvider)();
    if (!update.ready(now)) {
      // As for the Gateway's update (P54): inside the waiting period, after
      // an extra confirmation that shows the release's age.
      final hours = now.toUtc().difference(update.publishedAt).inHours;
      final sure = await showPircConfirmSheet(
        context,
        key: const Key('app-update-confirm'),
        title: l10n.appUpdateConfirmTitle,
        message: l10n.updateSheetConfirmBody(hours, update.waitHours),
        cancelLabel: l10n.cancel,
        confirmLabel: l10n.appUpdateAction,
        confirmKey: const Key('app-update-confirm-yes'),
      );
      if (!sure) return;
    }
    await controller.start(update);
  }

  String _problem(AppLocalizations l10n, AppUpdateProblem problem) =>
      switch (problem) {
        AppUpdateProblem.network => l10n.appUpdateProblemNetwork,
        AppUpdateProblem.http => l10n.appUpdateProblemHttp,
        AppUpdateProblem.tooLarge => l10n.appUpdateProblemTooLarge,
        AppUpdateProblem.mismatch => l10n.appUpdateProblemMismatch,
        AppUpdateProblem.foreignHost => l10n.appUpdateProblemForeignHost,
        AppUpdateProblem.storage => l10n.appUpdateProblemStorage,
        AppUpdateProblem.invalid => l10n.appUpdateProblemInvalid,
        AppUpdateProblem.signature => l10n.appUpdateProblemSignature,
        AppUpdateProblem.incompatible => l10n.appUpdateProblemIncompatible,
        AppUpdateProblem.failed => l10n.appUpdateProblemFailed,
      };

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final download = ref.watch(macosReleaseProvider);
    if (download != null) return _MacRelease(release: download);
    final offered = ref.watch(appUpdateProvider);
    // Without an offer there is nothing to show unless a run is going on.
    if (offered == null && !ref.watch(appUpdateControllerProvider.exists)) {
      return const SizedBox.shrink();
    }
    final run = ref.watch(appUpdateControllerProvider);
    // A run in progress stays on screen even if a new report no longer offers it.
    final update = run.update ?? offered;
    if (update == null) return const SizedBox.shrink();
    final controller = ref.read(appUpdateControllerProvider.notifier);
    final version = update.version.text;
    final installAllowed =
        ref.watch(updatesProvider).value?.check.installAllowed ?? false;
    switch (run.phase) {
      case AppUpdatePhase.downloading:
        return GroupedRow(
          key: const Key('app-update-downloading'),
          leading: const SettingsLeadingIcon(LucideIcons.download),
          title: l10n.appUpdateDownloading(version),
          subtitleWidget: Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Row(
              spacing: 12,
              children: [
                Expanded(
                  child: LinearProgressIndicator(
                    key: const Key('app-update-progress'),
                    value: run.received == 0 ? null : run.progress,
                  ),
                ),
                Text(l10n.appUpdatePercent((run.progress * 100).floor())),
              ],
            ),
          ),
          trailing: TextButton(
            key: const Key('app-update-cancel'),
            onPressed: controller.cancel,
            child: Text(l10n.cancel),
          ),
        );
      case AppUpdatePhase.needsPermission:
        return GroupedRow(
          key: const Key('app-update-allow'),
          leading: const SettingsLeadingIcon(LucideIcons.shield),
          title: l10n.appUpdateAllowTitle,
          subtitleWidget: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 8,
            children: [
              Text(l10n.appUpdateAllowBody),
              FilledButton(
                key: const Key('app-update-open-settings'),
                onPressed: () => unawaited(controller.openInstallSettings()),
                child: Text(l10n.appUpdateOpenSettings),
              ),
            ],
          ),
        );
      case AppUpdatePhase.installing:
        return GroupedRow(
          key: const Key('app-update-installing'),
          leading: const PircProgress(size: PircProgressSize.block),
          title: l10n.appUpdateInstalling,
          subtitle: l10n.appUpdateInstallingBody,
          wrapSubtitle: true,
        );
      case AppUpdatePhase.failed:
        return GroupedRow(
          key: const Key('app-update-failed'),
          leading: const SettingsLeadingIcon(LucideIcons.circleAlert),
          title: _problem(l10n, run.problem ?? AppUpdateProblem.failed),
          subtitleWidget: Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Wrap(
              spacing: 8,
              children: [
                if (run.problem != AppUpdateProblem.signature &&
                    run.problem != AppUpdateProblem.incompatible)
                  FilledButton(
                    key: const Key('app-update-retry'),
                    onPressed: () => unawaited(_start(update)),
                    child: Text(l10n.appUpdateTryAgain),
                  ),
                TextButton(
                  key: const Key('app-update-dismiss'),
                  onPressed: controller.dismiss,
                  child: Text(l10n.close),
                ),
              ],
            ),
          ),
        );
      case AppUpdatePhase.idle:
        return GroupedRow(
          key: const Key('app-update'),
          enabled: installAllowed,
          leading: const SettingsLeadingIcon(LucideIcons.download),
          title: l10n.appUpdateDetail(version, _size(update.asset.size)),
          subtitle: installAllowed ? null : l10n.appUpdateCheckFirst,
          wrapSubtitle: true,
          trailing: FilledButton(
            key: const Key('app-update-start'),
            onPressed: installAllowed ? () => unawaited(_start(update)) : null,
            child: Text(l10n.appUpdateAction),
          ),
        );
    }
  }
}

/// The macOS app does not install itself: the user downloads the newer release
/// and replaces the app.
class _MacRelease extends ConsumerWidget {
  const _MacRelease({required this.release});

  final AppUpdate release;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final now = ref.watch(clockProvider)();
    final detail = sentences(l10n, [
      l10n.appDownloadBody,
      // As for every release (P54): until when its waiting period lasts.
      if (!release.ready(now))
        l10n.updatesWaiting(
          clockTime(context, release.readyAt.millisecondsSinceEpoch, now: now),
        ),
    ]);
    // The button stands under the text, which a phone-narrow window needs
    // for itself.
    return GroupedRow(
      key: const Key('app-download'),
      leading: const SettingsLeadingIcon(LucideIcons.download),
      title: l10n.appDownloadTitle(release.version.text),
      subtitleWidget: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 8,
        children: [
          Text(detail),
          OutlinedButton.icon(
            key: const Key('app-download-release'),
            onPressed: () =>
                openRelease(context, ref, releasePageUrl(release.tag)),
            icon: const Icon(LucideIcons.externalLink),
            label: Text(l10n.updatesViewRelease),
          ),
        ],
      ),
    );
  }
}
