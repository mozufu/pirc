import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../connection/connection.dart';
import '../platform/web_page.dart';
import 'updates.dart';

/// The banner on the Chat and Work tabs for an advisory that asks to update
/// now or is high or critical (plans/updates.md step 2). It offers only
/// **View release** (and **Reload** for this Web page), never an update, and
/// can be hidden per advisory on this device.
class UpdateBanner extends ConsumerWidget {
  const UpdateBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final match = ref.watch(bannerAdvisoryProvider);
    if (match == null) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final text = Theme.of(context).textTheme;
    final language = releaseLanguage(context);
    final advisory = match.advisory;
    final url = fixUrl(ref.watch(updatesProvider).value, advisory);
    final action = advisoryAction(l10n, advisory, language);
    final reload =
        ref.watch(isWebProvider) &&
        match.subjects.contains(const Subject.app()) &&
        ref.watch(webPageProvider) != null;
    return Container(
      key: const Key('update-banner'),
      margin: const EdgeInsets.fromLTRB(
        PircSpacing.gutterPhone,
        PircSpacing.stackXs,
        PircSpacing.gutterPhone,
        PircSpacing.stackXs,
      ),
      padding: const EdgeInsets.fromLTRB(12, 10, 4, 6),
      decoration: BoxDecoration(
        color: colors['status.warningSoft'],
        borderRadius: BorderRadius.circular(PircRadius.md),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(
              Icons.warning_amber_rounded,
              size: 18,
              color: colors['status.warning'],
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 2,
              children: [
                Text(advisory.title[language], style: text.titleSmall),
                Text(
                  sentences(l10n, [affects(l10n, match.subjects), action]),
                  style: text.bodySmall,
                ),
                if (url != null || reload)
                  Wrap(
                    spacing: 4,
                    children: [
                      if (url != null)
                        TextButton(
                          key: const Key('update-banner-release'),
                          onPressed: () => openRelease(context, ref, url),
                          child: Text(l10n.updatesViewRelease),
                        ),
                      if (reload)
                        TextButton(
                          key: const Key('update-banner-reload'),
                          onPressed: () => ref.read(webPageProvider)!.reload(),
                          child: Text(l10n.updatesReload),
                        ),
                    ],
                  ),
              ],
            ),
          ),
          IconButton(
            key: const Key('update-banner-hide'),
            tooltip: l10n.advisoryHide,
            icon: const Icon(Icons.close, size: 18),
            onPressed: () =>
                ref.read(hiddenAdvisoriesProvider.notifier).hide(advisory.id),
          ),
        ],
      ),
    );
  }
}
