import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../notifications/local_notifications.dart';
import '../platform/notifications.dart';
import 'settings_widgets.dart';

/// Settings → Notifications on macOS, which has no push: whether macOS lets
/// pirc show notifications, and which the app shows while it runs. Both are
/// this device's own; the Gateway's choices are per push target.
class LocalNotificationsGroup extends ConsumerWidget {
  const LocalNotificationsGroup({
    super.key,
    required this.permission,
    required this.onAsk,
    required this.onOpenSettings,
  });

  /// Null until the system has answered.
  final NotificationPermission? permission;
  final VoidCallback onAsk;
  final VoidCallback onOpenSettings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final on = ref.watch(localCategoriesProvider);
    final permission = this.permission;
    final denied =
        permission != null && !permission.granted && !permission.canAsk;
    Widget category(LocalCategory category, String title, String note) =>
        GroupedSwitchRow(
          key: Key('local-${category.name}'),
          title: title,
          subtitle: note,
          wrapSubtitle: true,
          value: on.contains(category),
          onChanged: (value) => ref
              .read(localCategoriesProvider.notifier)
              .select(category, on: value),
        );
    return Column(
      key: const ValueKey('local-notifications'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (permission != null) ...[
          GroupLabel(l10n.pushPermissionTitle),
          GroupedList(
            children: [
              SettingsControlRow(
                leading: SettingsLeadingIcon(
                  permission.granted
                      ? LucideIcons.bellRing
                      : LucideIcons.bellOff,
                ),
                title: permission.granted
                    ? l10n.pushPermissionGranted
                    : denied
                    ? l10n.localNotificationsDenied
                    : l10n.localNotificationsNotAsked,
                control: !permission.granted && permission.canAsk
                    ? TextButton(
                        key: const Key('ask-permission'),
                        onPressed: onAsk,
                        child: Text(l10n.pushPermissionAsk),
                      )
                    : null,
              ),
            ],
          ),
          if (denied) ...[
            SettingsNote(l10n.localNotificationsDeniedNote),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                PircSpacing.gutterGroupedText,
                PircSpacing.stackSm,
                PircSpacing.gutterGroupedText,
                0,
              ),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: OutlinedButton(
                  key: const Key('open-system-settings'),
                  onPressed: onOpenSettings,
                  child: Text(
                    l10n.pushOpenSystemSettings,
                    textAlign: TextAlign.center,
                  ),
                ),
              ),
            ),
          ],
        ],
        GroupLabel(l10n.pushCategories),
        GroupedList(
          children: [
            category(
              LocalCategory.needsYou,
              l10n.pushCategoryNeedsYou,
              l10n.localCategoryNeedsYouNote,
            ),
            category(
              LocalCategory.missedRuns,
              l10n.localCategoryMissedRuns,
              l10n.localCategoryMissedRunsNote,
            ),
          ],
        ),
        SettingsNote(l10n.localNotificationsNote),
      ],
    );
  }
}
