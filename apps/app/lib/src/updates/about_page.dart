import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../cache/snapshot_reads.dart';
import '../connection/connection.dart';
import '../connection/data.dart';
import '../diagnostics/diagnostics_group.dart';
import '../diagnostics/shown_error.dart';
import '../diagnostics/startup_timings.dart';
import '../format.dart';
import '../platform/web_page.dart';
import '../route_transition.dart';
import '../settings/settings_widgets.dart';
import 'app_update_tile.dart';
import 'security_tag.dart';
import 'update_sheet.dart';
import 'updates.dart';
import 'web_reload.dart';

/// Settings → About and updates (plans/updates.md step 2): the versions this
/// installation runs, what the Gateway's checks found, the advisories that
/// apply, the Gateway's check settings and the licences.
class AboutPage extends ConsumerWidget {
  const AboutPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final updates = ref.watch(updatesProvider);
    final report = updates.value;
    final server = ref.watch(
      knownCapabilitiesProvider.select((c) => c?.serverVersion),
    );
    final matches = ref.watch(advisoryMatchesProvider);
    return SettingsPage(
      title: l10n.settingsAbout,
      children: [
        GroupLabel(l10n.aboutInstallation),
        GroupedList(
          children: [
            SettingsControlRow(
              title: l10n.aboutApp,
              control: const Text(appVersion),
              inlineTextValue: true,
            ),
            SettingsControlRow(
              title: l10n.aboutGateway,
              subtitle: report == null ? null : _host(report.gateway.host),
              wrapSubtitle: true,
              control: Text(
                report?.gateway.host.version?.text ?? server ?? '—',
              ),
              inlineTextValue: true,
            ),
            for (final node in report?.nodes ?? const <UpdatesNode>[])
              SettingsControlRow(
                key: ValueKey('about-node-${node.id}'),
                title: node.role == 'chat'
                    ? l10n.aboutChatNode(node.id)
                    : l10n.aboutNode(node.id),
                subtitle: _host(node.host),
                wrapSubtitle: true,
                control: Text(
                  node.host.version?.text ?? l10n.aboutVersionUnknown,
                ),
                inlineTextValue: true,
              ),
            for (final node in report?.nodes ?? const <UpdatesNode>[])
              ?_chromiumTile(context, l10n, node),
            for (final node in report?.nodes ?? const <UpdatesNode>[])
              if (node.manualUpdate)
                _ManualUpdate(node: node, url: _manualUpdateUrl(report)),
          ],
        ),
        GroupLabel(l10n.updatesTitle),
        GroupedList(
          children: [
            _CheckState(updates: updates),
            if (report != null && !sameVersions(report))
              GroupedRow(
                key: const Key('updates-mixed'),
                leading: const SettingsLeadingIcon(LucideIcons.info),
                titleWidget: Text(
                  l10n.updatesMixedVersions,
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ),
            if (report?.needsNewerVersion ?? false)
              GroupedRow(
                key: const Key('updates-needs-newer'),
                leading: const SettingsLeadingIcon(LucideIcons.info),
                titleWidget: Text(
                  l10n.updatesNeedsNewer,
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ),
            if (report != null && report.offers.isNotEmpty)
              _Newest(report: report, offer: report.offers.first),
            for (final version in report?.notInstallable ?? const <String>[])
              GroupedRow(
                key: Key('updates-not-installable-$version'),
                leading: const SettingsLeadingIcon(LucideIcons.info),
                titleWidget: Text(
                  l10n.updatesNoUpgradePath(version),
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ),
            const AppUpdateTile(),
          ],
        ),
        UpdatePlanSection(report: report),
        if (matches.isNotEmpty) ...[
          GroupLabel(l10n.advisoriesTitle),
          GroupedList(
            children: [
              for (final match in matches)
                _AdvisoryTile(match: match, report: report),
            ],
          ),
        ],
        if (report != null) _Settings(settings: report.settings),
        const _StartupTimingsGroup(),
        const DiagnosticsGroup(),
        const SizedBox(height: PircSpacing.stackLg),
        GroupedList(
          children: [
            GroupedRow(
              title: l10n.aboutLicences,
              trailing: const SettingsChevron(),
              onTap: () => pushPircPage<void>(
                context,
                'licences',
                LicensePage(
                  applicationName: l10n.appTitle,
                  applicationVersion: appVersion,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  /// The node's host Chromium against its release's minimum (P53); shown
  /// when the node reported one that is there, and in warning colours when
  /// the node's browser tools are off for it.
  static Widget? _chromiumTile(
    BuildContext context,
    AppLocalizations l10n,
    UpdatesNode node,
  ) {
    final chromium = node.chromium;
    if (chromium == null || chromium.status == ChromiumStatus.unavailable) {
      return null;
    }
    final minimum = chromium.minimum ?? '';
    return SettingsControlRow(
      key: ValueKey('about-chromium-${node.id}'),
      leading: chromium.blocked
          ? Icon(
              LucideIcons.triangleAlert,
              size: PircSize.iconRow,
              color: PircColorTokens.of(context)['status.warning'],
            )
          : null,
      title: l10n.aboutNodeChromium(node.id),
      subtitle: switch (chromium.status) {
        ChromiumStatus.tooOld => l10n.aboutChromiumTooOld(minimum),
        ChromiumStatus.unknown => l10n.aboutChromiumUnknown(minimum),
        _ => null,
      },
      wrapSubtitle: true,
      control: Text(chromium.version ?? l10n.aboutVersionUnknown),
      inlineTextValue: true,
    );
  }

  static String? _host(HostVersion host) {
    final parts = [?host.platform, ?host.installKind];
    return parts.isEmpty ? null : parts.join(' · ');
  }
}

/// A node whose host has no updater taking part (P48, P66): the Gateway's
/// plan does not update it, so it is updated by hand, from the release.
/// The release a node is updated to by hand: the newest one offered, else
/// the Gateway's own.
String? _manualUpdateUrl(UpdatesReport? report) {
  if (report == null) return null;
  final own = report.gateway.host.version;
  return report.offers.firstOrNull?.url ??
      (own == null ? null : releaseUrl(report, own));
}

class _ManualUpdate extends ConsumerWidget {
  const _ManualUpdate({required this.node, required this.url});

  final UpdatesNode node;

  /// The newest release's page, when the Gateway has one on offer.
  final String? url;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final url = this.url;
    return GroupedRow(
      key: ValueKey('about-node-manual-${node.id}'),
      leading: const SettingsLeadingIcon(LucideIcons.info),
      title: l10n.aboutNodeManualUpdate(node.id),
      subtitle: l10n.aboutNodeManualUpdateHint,
      wrapSubtitle: true,
      trailing: url == null
          ? null
          : IconButton(
              key: ValueKey('about-node-release-${node.id}'),
              tooltip: l10n.updatesViewRelease,
              icon: const Icon(LucideIcons.externalLink),
              onPressed: () => openRelease(context, ref, url),
            ),
    );
  }
}

/// Whether and when the Gateway checked. Never "up to date" unless the last
/// check worked and its data is current.
class _CheckState extends ConsumerWidget {
  const _CheckState({required this.updates});

  final AsyncValue<UpdatesReport?> updates;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final now = ref.watch(clockProvider)();
    String time(DateTime at) =>
        clockTime(context, at.millisecondsSinceEpoch, now: now);
    final report = updates.value;
    final String text;
    if (report == null) {
      text = updates.isLoading || updates.error is NotConnected
          ? l10n.updatesChecking
          : updates.hasError
          ? l10n.updatesReadFailed
          : l10n.updatesUnavailable;
    } else if (updates.error is NotConnected) {
      // Connecting again; what is shown is from an earlier read.
      text = l10n.updatesChecking;
    } else if (updates.hasError) {
      // The last read failed; what is shown is from an earlier one.
      text = l10n.updatesReadFailed;
    } else {
      final check = report.check;
      final lastGood = check.lastGoodAt;
      // Worked out here too: a report read while current turns stale
      // later. Stale by either clock counts as stale.
      final freshness = check.freshness == UpdateFreshness.stale
          ? UpdateFreshness.stale
          : staleness(lastGood, now).freshness;
      if (check.failed) {
        text = lastGood == null
            ? l10n.updatesCouldNotCheckNever
            : l10n.updatesCouldNotCheck(time(lastGood));
      } else if (!report.settings.checkForUpdates) {
        text = sentences(l10n, [
          l10n.updatesOff,
          if (lastGood != null) l10n.updatesLastGood(time(lastGood)),
        ]);
      } else if (lastGood == null || freshness == UpdateFreshness.noData) {
        text = l10n.updatesNotChecked;
      } else if (freshness == UpdateFreshness.stale) {
        text = l10n.updatesStale(time(lastGood));
      } else if (report.offers.isEmpty &&
          report.notInstallable.isEmpty &&
          sameVersions(report) &&
          report.index != null &&
          !report.needsNewerVersion) {
        text = l10n.updatesUpToDate(time(lastGood));
      } else {
        text = l10n.updatesChecked(time(lastGood));
      }
    }
    return GroupedRow(
      key: const Key('updates-state'),
      titleWidget: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(text, style: Theme.of(context).textTheme.bodyMedium),
          if (updates.hasError) RequestIdText(shownRequestId(updates.error)),
        ],
      ),
    );
  }
}

/// The newest version the Gateway offers, its summary and the manual steps.
class _Newest extends ConsumerWidget {
  const _Newest({required this.report, required this.offer});

  final UpdatesReport report;
  final UpdateOffer offer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    final colors = PircColorTokens.of(context);
    final now = ref.watch(clockProvider)();
    String time(DateTime at) =>
        clockTime(context, at.millisecondsSinceEpoch, now: now);
    final summary = report
        .entryFor(offer.version)
        ?.summary[releaseLanguage(context)];
    final file = report.releaseFiles[offer.tag];
    final muted = text.bodySmall?.copyWith(color: colors['text.muted']);
    return Padding(
      key: const Key('updates-newest'),
      padding: const EdgeInsets.all(PircSpacing.stackLg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: PircSpacing.stackSm,
        children: [
          Text(l10n.updatesNewest(offer.version.text), style: text.titleSmall),
          Text(
            [
              l10n.updatesPublished(time(offer.publishedAt)),
              // Only a security fix waits less than the usual (P28).
              if (offer.waitHours == securityWaitHours) l10n.updatesSecurityFix,
              if (!offer.ready) l10n.updatesWaiting(time(offer.readyAt)),
              if (offer.prerelease) l10n.updatesPrerelease,
            ].join(' · '),
            style: muted,
          ),
          if (summary != null && summary.isNotEmpty)
            Text(summary, style: text.bodyMedium),
          if (file != null && file.apiVersion != apiVersion)
            Text(l10n.updatesNeedsNewApp, style: text.bodyMedium),
          const SizedBox(height: PircSpacing.stackXs),
          Text(l10n.updatesHowTo, style: text.labelMedium),
          Text(howToUpdate(l10n, report.gateway.host), style: text.bodyMedium),
          const SizedBox(height: PircSpacing.stackXs),
          OutlinedButton.icon(
            key: const Key('updates-view-release'),
            onPressed: () => openRelease(context, ref, offer.url),
            icon: const Icon(LucideIcons.externalLink),
            label: Text(l10n.updatesViewRelease),
          ),
        ],
      ),
    );
  }
}

/// The height of one line of [style] at the user's text size.
double _lineHeight(BuildContext context, TextStyle style) =>
    MediaQuery.textScalerOf(context).scale(style.fontSize!) *
    (style.height ?? 1.2);

/// One advisory: what it is, what it affects and what to do.
class _AdvisoryTile extends ConsumerWidget {
  const _AdvisoryTile({required this.match, required this.report});

  final AdvisoryMatch match;
  final UpdatesReport? report;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    final colors = PircColorTokens.of(context);
    final language = releaseLanguage(context);
    final advisory = match.advisory;
    final url = fixUrl(report, advisory);
    final action = advisoryAction(l10n, advisory, language);
    final reload =
        ref.watch(isWebProvider) &&
        match.subjects.contains(const Subject.app()) &&
        ref.watch(webPageProvider) != null;
    final failure = reload ? ref.watch(webReloadProvider).failure : null;
    return Padding(
      key: ValueKey('advisory-${advisory.id}'),
      padding: const EdgeInsets.all(PircSpacing.stackLg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: PircSpacing.stackSm,
        children: [
          Row(
            // The mark stands beside the title's first line, also when the
            // title or its label wraps.
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: PircSpacing.stackSm,
            children: [
              SizedBox(
                height: _lineHeight(context, text.titleSmall!),
                child: Icon(
                  LucideIcons.triangleAlert,
                  size: PircSize.iconRow,
                  color: match.urgent
                      ? colors['status.danger']
                      : colors['status.warning'],
                ),
              ),
              Expanded(
                child: Wrap(
                  spacing: PircSpacing.stackSm,
                  runSpacing: PircSpacing.stackXs,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(advisory.title[language], style: text.titleSmall),
                    if (advisory.kind == AdvisoryKind.security)
                      const SecurityTag(),
                  ],
                ),
              ),
            ],
          ),
          Text(advisory.summary[language], style: text.bodyMedium),
          Text(
            sentences(l10n, [
              affects(l10n, match.subjects),
              if (advisory.fixedIn case final fixed?)
                l10n.advisoryFixedIn(fixed.text),
              action,
            ]),
            style: text.bodySmall?.copyWith(color: colors['text.muted']),
          ),
          Wrap(
            spacing: PircSpacing.stackSm,
            runSpacing: PircSpacing.stackSm,
            children: [
              if (url != null)
                OutlinedButton(
                  onPressed: () => openRelease(context, ref, url),
                  child: Text(l10n.updatesViewRelease),
                ),
              if (reload)
                ReloadButton(
                  key: ValueKey('advisory-reload-${advisory.id}'),
                  builder: (onPressed, child) =>
                      OutlinedButton(onPressed: onPressed, child: child),
                ),
            ],
          ),
          if (failure != null)
            PircInlineNotice(text: reloadFailureText(l10n, failure)),
        ],
      ),
    );
  }
}

/// The Gateway's check settings and **Check now**.
class _Settings extends ConsumerStatefulWidget {
  const _Settings({required this.settings});

  final UpdateSettings settings;

  @override
  ConsumerState<_Settings> createState() => _SettingsState();
}

class _SettingsState extends ConsumerState<_Settings> {
  var _busy = false;
  var _checking = false;

  /// The settings a change returned, until a newer report shows them.
  UpdateSettings? _changed;

  ShownError? _failure;
  bool _failureUnknown = false;
  VoidCallback? _failureRetry;

  UpdateSettings get _settings {
    final changed = _changed;
    return changed != null && changed.revision > widget.settings.revision
        ? changed
        : widget.settings;
  }

  Future<void> _change({bool? checkForUpdates, bool? alsoOfferPrereleases}) =>
      _run((api) async {
        final changed = await api.updateSettings(
          revision: _settings.revision,
          checkForUpdates: checkForUpdates,
          alsoOfferPrereleases: alsoOfferPrereleases,
        );
        if (mounted) setState(() => _changed = changed);
      }, hapticOnSuccess: true);

  Future<void> _run(
    Future<void> Function(UpdatesApi api) action, {
    bool hapticOnSuccess = false,
  }) async {
    final api = ref.read(connectionProvider).connection?.api;
    if (api == null || _busy || _checking || _failureUnknown) return;
    setState(() {
      _busy = true;
      _failure = null;
      _failureUnknown = false;
      _failureRetry = null;
    });
    final l10n = AppLocalizations.of(context);
    try {
      await action(UpdatesApi(api));
      if (hapticOnSuccess && mounted) PircHaptics.light(context);
    } on PircException catch (error) {
      if (!mounted) return;
      final routed = ref.read(connectionProvider.notifier).report(error);
      if (!mounted) return;
      if (routed) return;
      final unknown = error is TransportException;
      if (!unknown) PircHaptics.light(context);
      final text = unknown
          ? l10n.updatesOutcomeUnknown
          : error is ApiError && error.status == 429
          ? l10n.updatesTooSoon
          : error is ApiError && error.status == 409
          ? l10n.updatesSettingsChanged
          : l10n.updatesActionFailed;
      setState(() {
        _failure = ShownError.of(error, text);
        _failureUnknown = unknown;
        _failureRetry = unknown || (error is ApiError && error.status == 429)
            ? null
            : () => unawaited(_run(action, hapticOnSuccess: hapticOnSuccess));
      });
    } finally {
      // The Gateway also sends `updates_changed`; read at once anyway.
      if (mounted) {
        ref.invalidate(updatesProvider);
        setState(() => _busy = false);
      }
    }
  }

  /// Only reads the update state again; retains an unknown outcome until
  /// the read succeeds so the failed action cannot be sent again meanwhile.
  Future<void> _checkUpdates() async {
    if (!mounted || _checking || _busy) return;
    setState(() => _checking = true);
    ref.invalidate(updatesProvider);
    try {
      await ref.read(updatesProvider.future);
      if (!mounted) return;
      setState(() {
        _checking = false;
        _failure = null;
        _failureUnknown = false;
        _failureRetry = null;
      });
    } on Object {
      if (mounted) setState(() => _checking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final settings = _settings;
    final locked = _busy || _checking || _failureUnknown;
    final group = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: PircSpacing.stackLg),
        GroupedList(
          children: [
            GroupedSwitchRow(
              key: const Key('updates-check-setting'),
              title: l10n.updatesCheckSetting,
              subtitle: l10n.updatesCheckSettingNote,
              wrapSubtitle: true,
              value: settings.checkForUpdates,
              haptic: false,
              onChanged: locked
                  ? null
                  : (value) => unawaited(_change(checkForUpdates: value)),
            ),
            GroupedSwitchRow(
              key: const Key('updates-prerelease-setting'),
              title: l10n.updatesPrereleaseSetting,
              value: settings.alsoOfferPrereleases,
              haptic: false,
              onChanged: locked
                  ? null
                  : (value) => unawaited(_change(alsoOfferPrereleases: value)),
            ),
            GroupedRow(
              key: const Key('updates-check-now'),
              enabled: !locked,
              leading: const SettingsLeadingIcon(LucideIcons.refreshCw),
              title: l10n.updatesCheckNow,
              onTap: () => unawaited(_run((api) => api.checkNow())),
            ),
          ],
        ),
      ],
    );
    if (_failure == null) return group;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: PircInlineNotice(
            key: const ValueKey('updates-settings-error'),
            tone: _failureUnknown
                ? PircInlineNoticeTone.warning
                : PircInlineNoticeTone.danger,
            text: _failure!.text,
            reference: requestReference(context, _failure!.requestId),
            actionLabel: _failureUnknown
                ? l10n.checkStatus
                : _failureRetry != null
                ? l10n.retry
                : null,
            actionKey: const ValueKey('updates-settings-action'),
            onAction: _failureUnknown
                ? (_checking || _busy ? null : _checkUpdates)
                : (_busy || _checking ? null : _failureRetry),
          ),
        ),
        group,
      ],
    );
  }
}

/// How long the first chat list, conversation and work list took, split
/// into cold and warm start and into saved and fresh content. Read from
/// memory; opening this page asks the Gateway for nothing.
class _StartupTimingsGroup extends ConsumerWidget {
  const _StartupTimingsGroup();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final timings = ref.watch(startupTimingsProvider);
    return ListenableBuilder(
      listenable: timings,
      builder: (context, _) {
        String ms(Duration? value) => value == null
            ? l10n.aboutStartupNone
            : l10n.aboutStartupMs(value.inMilliseconds);
        Widget row(StartupMetric metric, String title) {
          String line(
            StartupPhase phase,
            String Function(String cached, String fresh) text,
          ) => text(
            ms(timings.of(phase, metric, StartupSource.cached)),
            ms(timings.of(phase, metric, StartupSource.fresh)),
          );
          return GroupedRow(
            key: ValueKey('about-startup-${metric.name}'),
            title: title,
            subtitle: [
              line(
                StartupPhase.cold,
                (cached, fresh) => l10n.aboutStartupCold(cached, fresh),
              ),
              line(
                StartupPhase.warm,
                (cached, fresh) => l10n.aboutStartupWarm(cached, fresh),
              ),
            ].join('\n'),
            wrapSubtitle: true,
          );
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            GroupLabel(l10n.aboutStartupTitle),
            GroupedList(
              children: [
                row(StartupMetric.chatList, l10n.aboutStartupChatList),
                row(StartupMetric.thread, l10n.aboutStartupThread),
                row(StartupMetric.workList, l10n.aboutStartupWorkList),
              ],
            ),
          ],
        );
      },
    );
  }
}
