import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../connection/connection.dart';
import '../platform/web_page.dart';
import 'new_build.dart';
import 'security_tag.dart';
import 'updates.dart';
import 'web_reload.dart';

/// The banner on the Chat and Work tabs for an advisory that asks to update
/// now or is high or critical (plans/updates.md step 2). It offers only
/// **View release** (and **Reload** for this Web page), never an update, and
/// can be hidden per advisory on this device.
class UpdateBanner extends ConsumerWidget {
  const UpdateBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final match = ref.watch(bannerAdvisoryProvider);
    final newer = ref.watch(newBuildProvider);
    final l10n = AppLocalizations.of(context);
    if (match == null) {
      return PircStatusBannerSlot(
        child: newer ? const _NewBuildBanner() : null,
      );
    }
    final language = releaseLanguage(context);
    final advisory = match.advisory;
    final url = fixUrl(ref.watch(updatesProvider).value, advisory);
    final action = advisoryAction(l10n, advisory, language);
    final reload =
        ref.watch(isWebProvider) &&
        match.subjects.contains(const Subject.app()) &&
        ref.watch(webPageProvider) != null;
    final failure = reload ? ref.watch(webReloadProvider).failure : null;
    return PircStatusBannerSlot(
      child: PircStatusBanner(
        key: const Key('update-banner'),
        kind: PircStatusBannerKind.warning,
        icon: const Icon(Icons.warning_amber_rounded),
        title: advisory.title[language],
        titleTag: advisory.kind == AdvisoryKind.security
            ? const SecurityTag()
            : null,
        detail: sentences(l10n, [affects(l10n, match.subjects), action]),
        actions: [
          if (url != null)
            TextButton(
              key: const Key('update-banner-release'),
              onPressed: () => openRelease(context, ref, url),
              child: Text(l10n.updatesViewRelease),
            ),
          if (reload)
            ReloadButton(
              key: const Key('update-banner-reload'),
              builder: (onPressed, child) =>
                  TextButton(onPressed: onPressed, child: child),
            ),
        ],
        onDismiss: () =>
            ref.read(hiddenAdvisoriesProvider.notifier).hide(advisory.id),
        dismissTooltip: l10n.advisoryHide,
        dismissKey: const Key('update-banner-hide'),
        child: failure == null
            ? null
            : Text(
                reloadFailureText(l10n, failure),
                key: const Key('update-banner-reload-failed'),
              ),
      ),
    );
  }
}

/// Offers the newer build of the Web page that waits.
class _NewBuildBanner extends ConsumerWidget {
  const _NewBuildBanner();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final failure = ref.watch(webReloadProvider).failure;
    return PircStatusBanner(
      key: const Key('new-build-banner'),
      kind: PircStatusBannerKind.info,
      icon: const Icon(Icons.refresh),
      title: l10n.newVersionReady,
      actions: [
        ReloadButton(
          key: const Key('new-build-reload'),
          builder: (onPressed, child) =>
              TextButton(onPressed: onPressed, child: child),
        ),
      ],
      child: failure == null ? null : Text(reloadFailureText(l10n, failure)),
    );
  }
}
