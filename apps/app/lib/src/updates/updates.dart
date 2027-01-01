import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../connection/connection.dart';
import '../connection/data.dart';
import '../connection/hints.dart';
import '../connection/storage.dart';
import '../platform/links.dart';
import '../platform/web_page.dart';
import '../settings/settings_widgets.dart';
import '../copy.dart';

/// The component advisories name this app by. A platform pirc does not
/// release an app for gets a name no advisory matches.
final appComponentProvider = Provider<ReleaseComponent>((ref) {
  if (ref.watch(isWebProvider)) return ReleaseComponent.appWeb;
  return switch (defaultTargetPlatform) {
    TargetPlatform.android => ReleaseComponent.appAndroid,
    TargetPlatform.macOS => ReleaseComponent.appMacos,
    final other => ReleaseComponent('app-${other.name}'),
  };
});

/// This app's version as advisories compare it.
final appReleaseVersion = ReleaseVersion.parse(appVersion);

/// What the Gateway's update checks found (plans/updates.md step 2): read on
/// start, on every (re)connect, on return to the foreground and on the
/// `updates_changed` hint. Null when the Gateway has no `/api/updates`.
/// While offline it keeps the last report (a read fails and keeps it as the
/// previous value), as the lists do; before the first connection it waits.
final updatesProvider = FutureProvider<UpdatesReport?>((ref) async {
  watchHint(ref, 'updates_changed');
  final api = requireApi(ref);
  final lifecycle = AppLifecycleListener(onResume: ref.invalidateSelf);
  ref.onDispose(lifecycle.dispose);
  try {
    return await UpdatesApi(api).read();
  } on ApiError catch (error) {
    if (error.status == 404) return null;
    rethrow;
  }
});

/// The advisories that apply to this app, the Gateway or a connected node.
final advisoryMatchesProvider = Provider<List<AdvisoryMatch>>((ref) {
  final report = ref.watch(updatesProvider).value;
  if (report == null) return const [];
  return report.matches(
    app: ref.watch(appComponentProvider),
    appVersion: appReleaseVersion,
  );
});

/// The advisory IDs whose banner was hidden on this device. A new advisory
/// has another ID, so its banner shows again.
final hiddenAdvisoriesProvider =
    NotifierProvider<HiddenAdvisories, Set<String>>(HiddenAdvisories.new);

class HiddenAdvisories extends Notifier<Set<String>> {
  @override
  Set<String> build() => {
    ...?ref
        .read(sharedPreferencesProvider)
        .getStringList(PrefKeys.hiddenAdvisories),
  };

  void hide(String id) {
    state = {...state, id};
    unawaited(
      ref
          .read(sharedPreferencesProvider)
          .setStringList(PrefKeys.hiddenAdvisories, state.toList()..sort()),
    );
  }
}

/// The advisory the Chat and Work tabs show a banner for: the first urgent
/// one (`update_now`, or severity high or critical) not hidden here.
final bannerAdvisoryProvider = Provider<AdvisoryMatch?>((ref) {
  final hidden = ref.watch(hiddenAdvisoriesProvider);
  for (final match in ref.watch(advisoryMatchesProvider)) {
    if (match.urgent && !hidden.contains(match.advisory.id)) return match;
  }
  return null;
});

/// The language key of release texts: the index writes `zh-TW`.
String releaseLanguage(BuildContext context) =>
    Localizations.localeOf(context).languageCode == 'zh' ? 'zh-TW' : 'en';

/// The release page of [version] when the index lists it as a release the
/// installation may be offered: not withdrawn, and a pre-release only while
/// **Also offer pre-releases** is on. [ownVersion] is for a version this
/// installation already runs (this app's, or the Gateway's own): a pre-release
/// it runs is linked even while the setting is off.
String? releaseUrl(
  UpdatesReport? report,
  ReleaseVersion? version, {
  bool ownVersion = false,
}) {
  if (report == null || version == null) return null;
  final entry = report.entryFor(version);
  if (entry == null ||
      (entry.status != ReleaseStatus.supported &&
          entry.status != ReleaseStatus.deprecated) ||
      (entry.prerelease &&
          !ownVersion &&
          !report.settings.alsoOfferPrereleases)) {
    return null;
  }
  return releasePageUrl(entry.tag);
}

/// This app, the Gateway and every node run the same version. A node that
/// reported none does not count as the same.
bool sameVersions(UpdatesReport report) {
  final gateway = report.gateway.host.version;
  return gateway != null &&
      gateway.compareTo(appReleaseVersion) == 0 &&
      report.nodes.every((node) => node.host.version?.compareTo(gateway) == 0);
}

/// Opens a release page: Android through the browser, Web in a new tab, and
/// elsewhere (or when no browser opens) shows the address to copy. [url] is
/// always one of [releasePageUrl].
Future<void> openRelease(
  BuildContext context,
  WidgetRef ref,
  String url,
) async {
  final address = Uri.parse(url);
  final page = ref.read(webPageProvider);
  if (ref.read(isWebProvider) && page != null) {
    page.open(address);
    return;
  }
  final links = ref.read(appLinksProvider);
  if (links != null) {
    try {
      await links.openBrowser(address);
      return;
    } on Exception {
      // No browser: show the address instead.
    }
  }
  if (!context.mounted) return;
  await showPircDialog<void>(
    context: context,
    builder: (context) {
      final l10n = AppLocalizations.of(context);
      return AlertDialog(
        title: Text(l10n.updatesViewRelease),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(l10n.updatesOpenAddress),
            const SizedBox(height: 8),
            PircSelectableText(url, key: const Key('release-address')),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => copyText(context, url),
            child: Text(l10n.copy),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(l10n.close),
          ),
        ],
      );
    },
  );
}

/// The manual steps for the Gateway's install kind (M10A has no install
/// action).
String howToUpdate(AppLocalizations l10n, HostVersion gateway) {
  final steps = switch (gateway.installKind) {
    'archive' => l10n.updatesHowArchive(gateway.platform ?? '—'),
    'nix' => l10n.updatesHowNix,
    'docker' => l10n.updatesHowDocker,
    _ => l10n.updatesHowSource,
  };
  return sentences(l10n, [steps, l10n.updatesHowTogether]);
}

/// "this app, the Gateway, node work".
String affects(AppLocalizations l10n, List<Subject> subjects) =>
    l10n.advisoryAffects(
      [
        for (final subject in subjects)
          switch (subject.kind) {
            SubjectKind.app => l10n.advisoryThisApp,
            SubjectKind.gateway => l10n.advisoryGateway,
            SubjectKind.webApp => l10n.advisoryWebApp,
            SubjectKind.node => l10n.advisoryNode(subject.nodeId!),
          },
      ].join(_chinese(l10n) ? '、' : ', '),
    );

bool _chinese(AppLocalizations l10n) => l10n.localeName.startsWith('zh');

/// Sentences of [parts] in one line: Chinese joins them without spaces.
String sentences(AppLocalizations l10n, List<String> parts) =>
    parts.where((part) => part.isNotEmpty).join(_chinese(l10n) ? '' : ' ');

/// What the advisory asks the user to do.
String advisoryAction(
  AppLocalizations l10n,
  Advisory advisory,
  String language,
) => switch (advisory.action) {
  AdvisoryAction.updateNow => l10n.advisoryUpdateNow,
  AdvisoryAction.workaround when advisory.workaround != null =>
    l10n.advisoryWorkaround(advisory.workaround![language]),
  AdvisoryAction.none || AdvisoryAction.workaround => '',
  AdvisoryAction.update => l10n.advisoryUpdate,
};

/// The release page an advisory's fix is in, when the index lists it.
String? fixUrl(UpdatesReport? report, Advisory advisory) =>
    releaseUrl(report, advisory.fixedIn);
