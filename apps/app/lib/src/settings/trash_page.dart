import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../chat/chat_data.dart';
import '../chat/chat_list_screen.dart' show PotAvatar;
import '../connection/connection.dart';
import '../connection/data.dart';
import '../connection/hints.dart';
import '../diagnostics/shown_error.dart';
import '../list_ui.dart';
import '../work/session_controller.dart';
import '../work/work_data.dart';
import 'settings_widgets.dart';

const trashLocation = '/settings/trash';

/// What the user deleted; read again when something is deleted, brought back
/// or removed, and when a host comes or goes.
final trashProvider = FutureProvider.autoDispose<Trash>((ref) {
  watchHint(ref, 'activity_changed');
  watchHint(ref, 'directory_changed');
  return TrashApi(requireApi(ref)).list();
});

/// The choice whether the folder of Work without a project goes with it, in a
/// confirmation; it stays unless the user switches it on.
class WorkFolderRow extends StatelessWidget {
  const WorkFolderRow(this.choice, {super.key});

  final ValueNotifier<bool> choice;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Material(
      color: PircColorTokens.of(context)['fill.hover'],
      borderRadius: BorderRadius.circular(PircRadius.lg),
      clipBehavior: Clip.antiAlias,
      child: ValueListenableBuilder(
        valueListenable: choice,
        builder: (context, value, _) => GroupedSwitchRow(
          key: const ValueKey('work-folder-too'),
          title: l10n.trashFolderToo,
          subtitle: l10n.trashFolderNote,
          wrapSubtitle: true,
          value: value,
          onChanged: (next) => choice.value = next,
        ),
      ),
    );
  }
}

/// Settings → Data → Trash (P86): what the user deleted in the last days, to
/// bring back or to remove for good.
class TrashPage extends ConsumerStatefulWidget {
  const TrashPage({super.key});

  @override
  ConsumerState<TrashPage> createState() => _TrashPageState();
}

class _TrashPageState extends ConsumerState<TrashPage> {
  bool _busy = false;
  ShownError? _error;
  bool _unknown = false;

  /// Runs [change] once and reads the trash again; its failure shows above
  /// the list. [change] returns what to say when it is done.
  Future<void> _run(Future<String?> Function(TrashApi api) change) async {
    final api = ref.read(apiProvider);
    if (api == null || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final said = await change(TrashApi(api));
      if (!mounted) return;
      PircHaptics.light(context);
      if (said != null) showPircToast(context, said);
    } on PircException catch (error) {
      if (!mounted) return;
      if (ref.read(connectionProvider.notifier).report(error)) return;
      if (!mounted) return;
      final l10n = AppLocalizations.of(context);
      _unknown = error is TransportException;
      PircHaptics.light(context);
      setState(
        () => _error = ShownError.of(
          error,
          _unknown ? l10n.trashUnknown : l10n.actionFailed(error.message),
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        ref.invalidate(trashProvider);
      }
    }
  }

  Future<void> _restore(TrashItem item) => _run((api) async {
    final name = await api.restore(item);
    if (!mounted) return null;
    switch (item.kind) {
      case TrashKind.work:
        ref.invalidate(sessionsProvider);
        // A page of it that is still open says that it was deleted.
        ref.invalidate(sessionControllerProvider(item.id));
      case TrashKind.pot:
        ref.invalidate(potsProvider);
        ref.invalidate(threadsProvider);
      case TrashKind.group:
        ref.invalidate(threadsProvider);
    }
    final l10n = AppLocalizations.of(context);
    return item.kind == TrashKind.pot
        ? l10n.trashRestoredPot(name)
        : l10n.trashRestored(name);
  });

  Future<void> _delete(TrashItem item) async {
    if (_busy) return;
    final l10n = AppLocalizations.of(context);
    final folder = ValueNotifier(item.removeFolder);
    final sure = await showPircConfirmSheet(
      context,
      title: l10n.trashDeleteTitle(item.name),
      message: switch (item.kind) {
        TrashKind.work => l10n.trashDeleteWorkBody,
        TrashKind.pot => l10n.trashDeletePotBody,
        TrashKind.group => l10n.trashDeleteGroupBody,
      },
      cancelLabel: l10n.cancel,
      confirmLabel: l10n.trashDelete,
      confirmKey: const ValueKey('confirm-trash-delete'),
      danger: true,
      child: item.standalone ? WorkFolderRow(folder) : null,
    );
    if (!sure || !mounted) return;
    await _run((api) async {
      await api.remove(
        item,
        removeFolder: item.standalone ? folder.value : null,
      );
      return null;
    });
  }

  Future<void> _empty(List<TrashItem> items) async {
    if (_busy) return;
    final l10n = AppLocalizations.of(context);
    final folders = items.where((item) => item.removeFolder).length;
    final sure = await showPircConfirmSheet(
      context,
      title: l10n.trashEmptyTitle,
      message: [
        l10n.trashEmptyBody(items.length),
        if (folders > 0) l10n.trashEmptyFolders(folders),
      ].join('\n'),
      cancelLabel: l10n.cancel,
      confirmLabel: l10n.trashEmptyAction,
      confirmKey: const ValueKey('confirm-trash-empty'),
      danger: true,
    );
    if (!sure || !mounted) return;
    await _run((api) async {
      await api.empty();
      return null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final trash = ref.watch(trashProvider);
    final children = <Widget>[];
    if (_error case final error?) {
      children.add(
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: PircInlineNotice(
            key: const ValueKey('trash-error'),
            tone: _unknown
                ? PircInlineNoticeTone.warning
                : PircInlineNoticeTone.danger,
            text: [
              error.text,
              if (error.requestId case final id?) l10n.requestIdLabel(id),
            ].join('\n'),
          ),
        ),
      );
    }
    switch (trash) {
      case AsyncValue(:final value?) when value.items.isEmpty:
        children.add(
          PircListEmpty(
            key: const ValueKey('trash-empty'),
            '${l10n.trashNothing}\n${l10n.trashNothingNote(value.keepDays)}',
          ),
        );
      case AsyncValue(:final value?):
        // What is being removed already is not removed once more.
        final open = [
          for (final item in value.items)
            if (!item.removing) item,
        ];
        children
          ..add(
            GroupNote(
              l10n.trashNote(value.keepDays),
              padding: const EdgeInsets.fromLTRB(32, 12, 32, 12),
            ),
          )
          ..add(
            GroupedList(
              key: const ValueKey('trash-items'),
              children: [for (final item in value.items) _row(item)],
            ),
          );
        if (open.isNotEmpty) {
          children
            ..add(const SizedBox(height: PircSpacing.stackLg))
            ..add(
              GroupedList(
                children: [
                  GroupedRow(
                    key: const ValueKey('trash-empty-all'),
                    title: l10n.trashEmpty,
                    titleColor: PircColorTokens.of(context)['status.danger'],
                    enabled: !_busy,
                    onTap: _busy ? null : () => _empty(open),
                  ),
                ],
              ),
            );
        }
      case AsyncValue(:final error?):
        children.add(
          SettingsErrorState(
            message: l10n.listFailed,
            detail: '$error',
            requestId: shownRequestId(error),
            retryLabel: l10n.retry,
            onRetry: () => ref.invalidate(trashProvider),
          ),
        );
      default:
        children.add(const SettingsLoading());
    }
    return SettingsPage(title: l10n.trashTitle, children: children);
  }

  Widget _row(TrashItem item) {
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).toLanguageTag();
    final what = [
      switch (item.kind) {
        TrashKind.work => l10n.trashKindWork,
        TrashKind.pot => l10n.trashKindPot,
        TrashKind.group => l10n.trashKindGroup,
      },
      if (item.standalone) l10n.workStandalone else ?item.project,
    ].join(' · ');
    final kept = item.problem == TrashItem.folderKept;
    final state = !item.removing
        ? l10n.trashGoes(
            DateFormat.MMMd(
              locale,
            ).format(DateTime.fromMillisecondsSinceEpoch(item.removeAt)),
          )
        : item.waitingForHost
        ? item.nodeId == null
              ? l10n.trashWaitingHost
              : l10n.trashWaiting(item.nodeId!)
        : kept
        ? l10n.trashFolderKept
        : item.problem != null
        ? l10n.trashProblem
        : l10n.trashRemoving;
    return SettingsControlRow(
      key: ValueKey('trash-${item.kind.name}-${item.id}'),
      leading: switch (item.kind) {
        TrashKind.work => const _KindIcon(LucideIcons.briefcase),
        TrashKind.group => const _KindIcon(LucideIcons.users),
        TrashKind.pot => PotAvatar(
          pot: PotSummary(
            id: item.id,
            name: item.name,
            state: 'paused',
            avatarColor: item.appearance?.swatch ?? 1,
            appearance: item.appearance,
          ),
          size: AvatarSize.sm,
          excludeSemantics: true,
        ),
      },
      title: item.name,
      subtitle: '$what · $state',
      wrapSubtitle: true,
      control: item.removing
          ? kept
                ? TextButton(
                    key: ValueKey('trash-keep-folder-${item.id}'),
                    onPressed: _busy
                        ? null
                        : () => _run((api) async {
                            await api.remove(item, removeFolder: false);
                            return null;
                          }),
                    child: Text(l10n.trashKeepFolder),
                  )
                : null
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextButton(
                  key: ValueKey('trash-restore-${item.id}'),
                  onPressed: _busy ? null : () => _restore(item),
                  child: Text(
                    l10n.trashRestore,
                    semanticsLabel: l10n.trashRestoreNamed(item.name),
                  ),
                ),
                IconButton(
                  key: ValueKey('trash-delete-${item.id}'),
                  tooltip: l10n.trashDeleteNamed(item.name),
                  icon: const Icon(LucideIcons.trash2, size: PircSize.iconRow),
                  onPressed: _busy ? null : () => _delete(item),
                ),
              ],
            ),
    );
  }
}

/// An icon as wide as a pot's avatar, so that all names start in one line.
class _KindIcon extends StatelessWidget {
  const _KindIcon(this.icon);

  final IconData icon;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: AvatarSize.sm.diameter,
    child: Center(child: SettingsLeadingIcon(icon)),
  );
}
