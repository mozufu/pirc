import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../connection/connection.dart';
import '../cache/snapshot_reads.dart';
import 'basic_pages.dart';
import 'pots_page.dart';
import 'settings_widgets.dart';
import '../files/files_banner.dart';
import 'trash_page.dart';

/// Settings (E22), opened from the drawer. A row is shown only when it does
/// something.
class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final account = ref.watch(
      connectionProvider.select((s) => s.connection?.account),
    );
    final keepsTrash = ref.watch(
      knownCapabilitiesProvider.select((c) => c?.keepsTrash ?? false),
    );
    final listsFiles = ref.watch(
      knownCapabilitiesProvider.select((c) => c?.listsFiles ?? false),
    );
    return SettingsPage(
      title: l10n.settings,
      children: [
        const SizedBox(height: PircSpacing.stackLg),
        GroupedList(
          children: [
            SettingsLink(
              icon: LucideIcons.monitorSmartphone,
              label: l10n.settingsThisDevice,
              path: '/settings/device',
            ),
            SettingsLink(
              icon: LucideIcons.circleUser,
              label: l10n.settingsAccount,
              subtitle: account,
              path: '/settings/account',
            ),
          ],
        ),
        GroupLabel(l10n.settingsAi),
        GroupedList(
          children: [
            SettingsLink(
              icon: LucideIcons.users,
              label: l10n.settingsPots,
              subtitle: potsSettingsSummary(l10n, ref),
              path: '/settings/pots',
            ),
            SettingsLink(
              icon: LucideIcons.cpu,
              label: l10n.settingsProviders,
              path: '/settings/providers',
            ),
            SettingsLink(
              icon: LucideIcons.brain,
              label: l10n.settingsMemory,
              path: '/settings/memory',
            ),
            SettingsLink(
              icon: LucideIcons.layers,
              label: l10n.settingsModes,
              path: '/settings/modes',
            ),
          ],
        ),
        GroupLabel(l10n.settingsNotificationsAndAccess),
        GroupedList(
          children: [
            SettingsLink(
              icon: LucideIcons.bell,
              label: l10n.settingsNotifications,
              path: '/settings/notifications',
            ),
            SettingsLink(
              icon: LucideIcons.calendarCog,
              label: l10n.settingsCalendar,
              path: '/settings/calendar',
            ),
            SettingsLink(
              icon: LucideIcons.smartphone,
              label: l10n.settingsDevices,
              path: '/settings/devices',
            ),
          ],
        ),
        if (keepsTrash || listsFiles) ...[
          GroupLabel(l10n.settingsData),
          GroupedList(
            children: [
              if (listsFiles)
                SettingsLink(
                  icon: LucideIcons.files,
                  label: l10n.filesPageTitle,
                  path: filesLocation,
                ),
              if (keepsTrash)
                SettingsLink(
                  icon: LucideIcons.trash2,
                  label: l10n.trashTitle,
                  path: trashLocation,
                ),
            ],
          ),
        ],
        const SizedBox(height: PircSpacing.stackLg),
        GroupedList(
          children: [
            SettingsLink(
              icon: LucideIcons.slidersHorizontal,
              label: l10n.settingsGeneral,
              path: '/settings/general',
            ),
            SettingsLink(
              icon: LucideIcons.info,
              label: l10n.settingsAbout,
              path: '/settings/about',
            ),
          ],
        ),
      ],
    );
  }
}
